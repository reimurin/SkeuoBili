use std::io::{self, BufRead, BufReader, Read, Write};
use std::net::{TcpStream, ToSocketAddrs};
use std::sync::{Arc, OnceLock};
use std::time::Duration;

use rustls::pki_types::ServerName;
use rustls::{ClientConfig, ClientConnection, RootCertStore, StreamOwned};

fn tls_config() -> Arc<ClientConfig> {
    static CFG: OnceLock<Arc<ClientConfig>> = OnceLock::new();
    CFG.get_or_init(|| {
        let mut root_store = RootCertStore::empty();
        root_store.extend(webpki_roots::TLS_SERVER_ROOTS.iter().cloned());
        let provider = Arc::new(rustls_rustcrypto::provider());
        let cfg = ClientConfig::builder_with_provider(provider)
            .with_safe_default_protocol_versions()
            .expect("rustls protocol versions")
            .with_root_certificates(root_store)
            .with_no_client_auth();
        Arc::new(cfg)
    })
    .clone()
}

pub enum RawStream {
    Plain(TcpStream),
    Tls(Box<StreamOwned<ClientConnection, TcpStream>>),
}

impl Read for RawStream {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        match self {
            RawStream::Plain(s) => s.read(buf),
            RawStream::Tls(s) => s.read(buf),
        }
    }
}

impl Write for RawStream {
    fn write(&mut self, buf: &[u8]) -> io::Result<usize> {
        match self {
            RawStream::Plain(s) => s.write(buf),
            RawStream::Tls(s) => s.write(buf),
        }
    }
    fn flush(&mut self) -> io::Result<()> {
        match self {
            RawStream::Plain(s) => s.flush(),
            RawStream::Tls(s) => s.flush(),
        }
    }
}

pub struct ParsedUrl {
    pub https: bool,
    pub host: String,
    pub port: u16,
    pub path_query: String,
}

pub fn parse_url(url: &str) -> Result<ParsedUrl, String> {
    let (https, rest) = if let Some(r) = url.strip_prefix("https://") {
        (true, r)
    } else if let Some(r) = url.strip_prefix("http://") {
        (false, r)
    } else {
        return Err(format!("unsupported url scheme: {}", url));
    };
    let (authority, path_query) = match rest.find('/') {
        Some(pos) => (&rest[..pos], rest[pos..].to_string()),
        None => (rest, "/".to_string()),
    };
    let (host, port) = if let Some(pos) = authority.rfind(':') {
        let p = authority[pos + 1..].parse::<u16>().unwrap_or(if https { 443 } else { 80 });
        (authority[..pos].to_string(), p)
    } else {
        (authority.to_string(), if https { 443 } else { 80 })
    };
    Ok(ParsedUrl {
        https,
        host,
        port,
        path_query,
    })
}

pub struct HttpResponse {
    pub status: u16,
    pub headers: Vec<(String, String)>,
    pub body: Vec<u8>,
}

impl HttpResponse {
    pub fn header(&self, name: &str) -> Option<&str> {
        let low = name.to_ascii_lowercase();
        self.headers
            .iter()
            .find(|(k, _)| k.eq_ignore_ascii_case(&low))
            .map(|(_, v)| v.as_str())
    }

    pub fn set_cookies(&self) -> Vec<String> {
        self.headers
            .iter()
            .filter(|(k, _)| k.eq_ignore_ascii_case("set-cookie"))
            .map(|(_, v)| v.clone())
            .collect()
    }
}

pub struct HttpStream {
    pub status: u16,
    pub headers: Vec<(String, String)>,
    pub reader: Box<dyn Read + Send>,
}

impl HttpStream {
    pub fn header(&self, name: &str) -> Option<&str> {
        self.headers
            .iter()
            .find(|(k, _)| k.eq_ignore_ascii_case(name))
            .map(|(_, v)| v.as_str())
    }

    pub fn content_length(&self) -> Option<u64> {
        self.header("content-length").and_then(|s| s.trim().parse::<u64>().ok())
    }
}

struct ChunkedReader<R: BufRead> {
    inner: R,
    remaining: usize,
    done: bool,
}

impl<R: BufRead> Read for ChunkedReader<R> {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        if self.done {
            return Ok(0);
        }
        if self.remaining == 0 {
            let mut line = String::new();
            let n = self.inner.read_line(&mut line)?;
            if n == 0 {
                self.done = true;
                return Ok(0);
            }
            let hex = line.trim().split(';').next().unwrap_or("").trim();
            if hex.is_empty() {
                return self.read(buf);
            }
            let sz = usize::from_str_radix(hex, 16)
                .map_err(|_| io::Error::new(io::ErrorKind::InvalidData, "bad chunk size"))?;
            if sz == 0 {
                self.done = true;
                let _ = self.inner.read_line(&mut line);
                return Ok(0);
            }
            self.remaining = sz;
        }
        let want = buf.len().min(self.remaining);
        let n = self.inner.read(&mut buf[..want])?;
        self.remaining -= n;
        if self.remaining == 0 {
            let mut crlf = [0u8; 2];
            let _ = self.inner.read_exact(&mut crlf);
        }
        Ok(n)
    }
}

struct LimitedReader<R: Read> {
    inner: R,
    remaining: u64,
}

impl<R: Read> Read for LimitedReader<R> {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        if self.remaining == 0 {
            return Ok(0);
        }
        let want = (buf.len() as u64).min(self.remaining) as usize;
        let n = self.inner.read(&mut buf[..want])?;
        self.remaining -= n as u64;
        Ok(n)
    }
}

fn connect_stream(u: &ParsedUrl, connect_timeout: Duration, read_timeout: Duration) -> Result<RawStream, String> {
    let addr_str = format!("{}:{}", u.host, u.port);
    let addrs: Vec<_> = addr_str
        .to_socket_addrs()
        .map_err(|e| format!("dns {}: {}", u.host, e))?
        .collect();
    if addrs.is_empty() {
        return Err(format!("dns empty for {}", u.host));
    }
    let mut last_err = String::new();
    let mut tcp = None;
    for addr in addrs {
        match TcpStream::connect_timeout(&addr, connect_timeout) {
            Ok(s) => {
                tcp = Some(s);
                break;
            }
            Err(e) => last_err = e.to_string(),
        }
    }
    let tcp = tcp.ok_or_else(|| format!("connect {}: {}", u.host, last_err))?;
    let _ = tcp.set_read_timeout(Some(read_timeout));
    let _ = tcp.set_write_timeout(Some(read_timeout));
    let _ = tcp.set_nodelay(true);

    if u.https {
        let server_name = ServerName::try_from(u.host.clone())
            .map_err(|_| format!("invalid tls host: {}", u.host))?;
        let conn = ClientConnection::new(tls_config(), server_name)
            .map_err(|e| format!("tls init {}: {}", u.host, e))?;
        Ok(RawStream::Tls(Box::new(StreamOwned::new(conn, tcp))))
    } else {
        Ok(RawStream::Plain(tcp))
    }
}

fn open_once(
    method: &str,
    url: &str,
    headers: &[(&str, &str)],
    body: Option<&[u8]>,
    connect_timeout: Duration,
    read_timeout: Duration,
) -> Result<HttpStream, String> {
    let u = parse_url(url)?;
    let mut stream = connect_stream(&u, connect_timeout, read_timeout)?;

    let mut req = String::with_capacity(512);
    req.push_str(&format!("{} {} HTTP/1.1\r\n", method, u.path_query));
    let host_hdr = if (u.https && u.port == 443) || (!u.https && u.port == 80) {
        u.host.clone()
    } else {
        format!("{}:{}", u.host, u.port)
    };
    req.push_str(&format!("Host: {}\r\n", host_hdr));
    let mut has_conn = false;
    let mut has_ua = false;
    for (k, v) in headers {
        if k.eq_ignore_ascii_case("connection") {
            has_conn = true;
        }
        if k.eq_ignore_ascii_case("user-agent") {
            has_ua = true;
        }
        req.push_str(&format!("{}: {}\r\n", k, v));
    }
    if !has_ua {
        req.push_str("User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36\r\n");
    }
    if !has_conn {
        req.push_str("Connection: close\r\n");
    }
    if let Some(b) = body {
        req.push_str(&format!("Content-Length: {}\r\n", b.len()));
    }
    req.push_str("\r\n");

    stream.write_all(req.as_bytes()).map_err(|e| format!("write req: {}", e))?;
    if let Some(b) = body {
        stream.write_all(b).map_err(|e| format!("write body: {}", e))?;
    }
    stream.flush().map_err(|e| format!("flush: {}", e))?;

    let mut br = BufReader::with_capacity(16 * 1024, stream);
    let mut status_line = String::new();
    br.read_line(&mut status_line).map_err(|e| format!("read status: {}", e))?;
    let status = status_line
        .split_whitespace()
        .nth(1)
        .and_then(|s| s.parse::<u16>().ok())
        .ok_or_else(|| format!("bad status line: {:?}", status_line))?;

    let mut resp_headers = Vec::new();
    loop {
        let mut line = String::new();
        let n = br.read_line(&mut line).map_err(|e| format!("read hdr: {}", e))?;
        if n == 0 || line == "\r\n" || line == "\n" {
            break;
        }
        if let Some(pos) = line.find(':') {
            let k = line[..pos].trim().to_string();
            let v = line[pos + 1..].trim().to_string();
            resp_headers.push((k, v));
        }
    }

    let is_chunked = resp_headers
        .iter()
        .any(|(k, v)| k.eq_ignore_ascii_case("transfer-encoding") && v.to_ascii_lowercase().contains("chunked"));
    let content_len = resp_headers
        .iter()
        .find(|(k, _)| k.eq_ignore_ascii_case("content-length"))
        .and_then(|(_, v)| v.trim().parse::<u64>().ok());

    let reader: Box<dyn Read + Send> = if is_chunked {
        Box::new(ChunkedReader {
            inner: br,
            remaining: 0,
            done: false,
        })
    } else if let Some(len) = content_len {
        Box::new(LimitedReader {
            inner: br,
            remaining: len,
        })
    } else {
        Box::new(br)
    };

    Ok(HttpStream {
        status,
        headers: resp_headers,
        reader,
    })
}

pub fn open_stream(
    method: &str,
    url: &str,
    headers: &[(&str, &str)],
    body: Option<&[u8]>,
    read_timeout_secs: u64,
) -> Result<HttpStream, String> {
    let mut cur_url = url.to_string();
    let mut cur_method = method.to_string();
    let mut cur_body = body;
    for _ in 0..6 {
        let hs = open_once(
            &cur_method,
            &cur_url,
            headers,
            cur_body,
            Duration::from_secs(12),
            Duration::from_secs(read_timeout_secs),
        )?;
        if matches!(hs.status, 301 | 302 | 303 | 307 | 308) {
            if let Some(loc) = hs.header("location") {
                let next = if loc.starts_with("http://") || loc.starts_with("https://") {
                    loc.to_string()
                } else if loc.starts_with("//") {
                    format!("https:{}", loc)
                } else {
                    let p = parse_url(&cur_url)?;
                    let scheme = if p.https { "https" } else { "http" };
                    format!("{}://{}{}", scheme, p.host, loc)
                };
                if hs.status == 303 {
                    cur_method = "GET".to_string();
                    cur_body = None;
                }
                cur_url = next;
                continue;
            }
        }
        return Ok(hs);
    }
    Err("too many redirects".to_string())
}

pub fn request(
    method: &str,
    url: &str,
    headers: &[(&str, &str)],
    body: Option<&[u8]>,
    max_body_bytes: usize,
) -> Result<HttpResponse, String> {
    let mut hs = open_stream(method, url, headers, body, 20)?;
    let mut raw = Vec::new();
    let mut buf = [0u8; 16 * 1024];
    loop {
        let n = hs.reader.read(&mut buf).map_err(|e| {
            // Some servers close TLS without close_notify after sending full body
            if e.kind() == io::ErrorKind::UnexpectedEof {
                return "__EOF__".to_string();
            }
            format!("read body: {}", e)
        });
        match n {
            Ok(0) => break,
            Ok(len) => {
                if raw.len() + len > max_body_bytes {
                    return Err("response too large".to_string());
                }
                raw.extend_from_slice(&buf[..len]);
            }
            Err(s) if s == "__EOF__" => break,
            Err(e) => return Err(e),
        }
    }

    let enc = hs.header("content-encoding").unwrap_or("").to_ascii_lowercase();
    let decoded = if enc.contains("gzip") {
        decompress_gzip(&raw).unwrap_or(raw)
    } else if enc.contains("deflate") {
        miniz_oxide::inflate::decompress_to_vec_zlib(&raw)
            .or_else(|_| miniz_oxide::inflate::decompress_to_vec(&raw))
            .unwrap_or(raw)
    } else {
        raw
    };

    Ok(HttpResponse {
        status: hs.status,
        headers: hs.headers,
        body: decoded,
    })
}

pub fn decompress_gzip(data: &[u8]) -> Result<Vec<u8>, String> {
    if data.len() < 18 || data[0] != 0x1f || data[1] != 0x8b {
        return Err("not gzip".to_string());
    }
    let flg = data[3];
    let mut pos = 10usize;
    if flg & 0x04 != 0 {
        if pos + 2 > data.len() {
            return Err("bad gzip fextra".to_string());
        }
        let xlen = u16::from_le_bytes([data[pos], data[pos + 1]]) as usize;
        pos += 2 + xlen;
    }
    if flg & 0x08 != 0 {
        while pos < data.len() && data[pos] != 0 {
            pos += 1;
        }
        pos += 1;
    }
    if flg & 0x10 != 0 {
        while pos < data.len() && data[pos] != 0 {
            pos += 1;
        }
        pos += 1;
    }
    if flg & 0x02 != 0 {
        pos += 2;
    }
    if pos >= data.len().saturating_sub(8) {
        return Err("truncated gzip".to_string());
    }
    let payload = &data[pos..data.len() - 8];
    miniz_oxide::inflate::decompress_to_vec(payload).map_err(|e| format!("gzip inflate: {:?}", e))
}

pub fn fetch_range(url: &str, start: u64, end: u64, referer: &str) -> Result<Vec<u8>, String> {
    let range_hdr = format!("bytes={}-{}", start, end);
    let headers = [
        ("Referer", referer),
        ("Range", range_hdr.as_str()),
        ("Accept-Encoding", "identity"),
    ];
    let resp = request("GET", url, &headers, None, 32 * 1024 * 1024)?;
    if resp.status != 206 && resp.status != 200 {
        return Err(format!("cdn range http {}", resp.status));
    }
    Ok(resp.body)
}
