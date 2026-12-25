use std::fs::{self, File};
use std::io::{BufRead, BufReader, Read, Seek, SeekFrom, Write};
use std::net::{TcpListener, TcpStream};
use std::sync::Arc;
use std::thread;

use serde_json::{json, Value};

use crate::bili::BiliClient;
use crate::cache::{CacheManager, EnqueueRequest};
use crate::dash;
use crate::history::{HistoryItem, HistoryStore};
use crate::http_client;
use crate::util::{atomic_write_file, fnv1a_hex, parse_query, unix_now};

pub struct AppState {
    pub port: u16,
    pub bili: Arc<BiliClient>,
    pub cache: Arc<CacheManager>,
    pub history: Arc<HistoryStore>,
}

pub fn serve(state: Arc<AppState>) -> Result<(), String> {
    let addr = format!("127.0.0.1:{}", state.port);
    let listener = TcpListener::bind(&addr).map_err(|e| format!("bind {}: {}", addr, e))?;
    for incoming in listener.incoming() {
        let Ok(stream) = incoming else { continue };
        let st = Arc::clone(&state);
        let _ = thread::Builder::new()
            .stack_size(512 * 1024)
            .spawn(move || {
                let _ = handle_conn(stream, &st);
            });
    }
    Ok(())
}

fn send_bytes(stream: &mut TcpStream, status: &str, content_type: &str, body: &[u8]) {
    let hdr = format!(
        "HTTP/1.1 {}\r\nContent-Type: {}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
        status,
        content_type,
        body.len()
    );
    let _ = stream.write_all(hdr.as_bytes());
    let _ = stream.write_all(body);
    let _ = stream.flush();
}

fn send_json(stream: &mut TcpStream, status: &str, v: &Value) {
    let body = serde_json::to_vec(v).unwrap_or_else(|_| b"{}".to_vec());
    send_bytes(stream, status, "application/json; charset=utf-8", &body);
}

fn send_err(stream: &mut TcpStream, msg: &str) {
    send_json(stream, "400 Bad Request", &json!({"ok": false, "error": msg}));
}

fn handle_conn(mut stream: TcpStream, st: &AppState) -> std::io::Result<()> {
    let _ = stream.set_read_timeout(Some(std::time::Duration::from_secs(15)));
    let _ = stream.set_write_timeout(Some(std::time::Duration::from_secs(60)));
    let _ = stream.set_nodelay(true);

    let mut reader = BufReader::with_capacity(8192, stream.try_clone()?);
    let mut req_line = String::new();
    if reader.read_line(&mut req_line)? == 0 {
        return Ok(());
    }
    let parts: Vec<&str> = req_line.trim().split_whitespace().collect();
    if parts.len() < 2 {
        return Ok(());
    }
    let method = parts[0].to_string();
    let target = parts[1].to_string();

    let mut content_len = 0usize;
    let mut range_hdr: Option<String> = None;
    loop {
        let mut line = String::new();
        if reader.read_line(&mut line)? == 0 || line == "\r\n" || line == "\n" {
            break;
        }
        if let Some(pos) = line.find(':') {
            let k = line[..pos].trim().to_ascii_lowercase();
            let v = line[pos + 1..].trim();
            if k == "content-length" {
                content_len = v.parse::<usize>().unwrap_or(0);
            } else if k == "range" {
                range_hdr = Some(v.to_string());
            }
        }
    }

    let mut body = Vec::new();
    if content_len > 0 && content_len <= 8 * 1024 * 1024 {
        body.resize(content_len, 0);
        reader.read_exact(&mut body)?;
    }

    let (path, query_str) = match target.find('?') {
        Some(pos) => (&target[..pos], &target[pos + 1..]),
        None => (target.as_str(), ""),
    };
    let q = parse_query(query_str);
    let q_str = |k: &str| q.get(k).map(|s| s.as_str()).unwrap_or("");
    let q_u64 = |k: &str| q.get(k).and_then(|s| s.parse::<u64>().ok()).unwrap_or(0);
    let q_u32 = |k: &str| q.get(k).and_then(|s| s.parse::<u32>().ok()).unwrap_or(0);

    // ---- Health ----
    if path == "/health" {
        send_json(&mut stream, "200 OK", &json!({"ok": true, "ts": unix_now()}));
        return Ok(());
    }

    // ---- Streaming MP4 proxy (adds Referer/UA/TLS/Range for AVPlayer) ----
    if path == "/proxy/stream" {
        let tok = q_str("token");
        let entry = {
            let map = st.bili.proxy_map.lock().unwrap();
            map.get(tok).map(|e| (e.url.clone(), e.referer.clone()))
        };
        let Some((url, referer)) = entry else {
            send_bytes(&mut stream, "404 Not Found", "text/plain", b"stream expired");
            return Ok(());
        };
        let mut hdrs: Vec<(&str, &str)> = vec![
            ("Referer", referer.as_str()),
            ("Accept-Encoding", "identity"),
        ];
        if let Some(ref r) = range_hdr {
            hdrs.push(("Range", r.as_str()));
        }
        match http_client::open_stream(&method, &url, &hdrs, None, 30) {
            Ok(mut hs) => {
                let status_line = match hs.status {
                    206 => "HTTP/1.1 206 Partial Content",
                    200 => "HTTP/1.1 200 OK",
                    _ => "HTTP/1.1 502 Bad Gateway",
                };
                let mut resp_hdr = format!("{}\r\nContent-Type: video/mp4\r\nAccept-Ranges: bytes\r\nConnection: close\r\n", status_line);
                if let Some(cl) = hs.header("content-length") {
                    resp_hdr.push_str(&format!("Content-Length: {}\r\n", cl));
                }
                if let Some(cr) = hs.header("content-range") {
                    resp_hdr.push_str(&format!("Content-Range: {}\r\n", cr));
                }
                resp_hdr.push_str("\r\n");
                let _ = stream.write_all(resp_hdr.as_bytes());
                if method != "HEAD" {
                    let mut buf = [0u8; 32 * 1024];
                    loop {
                        match hs.reader.read(&mut buf) {
                            Ok(0) => break,
                            Ok(n) => {
                                if stream.write_all(&buf[..n]).is_err() {
                                    break;
                                }
                            }
                            Err(_) => break,
                        }
                    }
                }
                let _ = stream.flush();
            }
            Err(e) => {
                send_bytes(&mut stream, "502 Bad Gateway", "text/plain", e.as_bytes());
            }
        }
        return Ok(());
    }

    // ---- On-the-fly 1080P DASH -> MPEG-TS HLS ----
    if let Some(rest) = path.strip_prefix("/hls/") {
        if let Some((tok, file)) = rest.split_once('/') {
            if file == "index.m3u8" {
                let m3u8 = {
                    let map = st.bili.hls_map.lock().unwrap();
                    let Some(s) = map.get(tok) else {
                        send_bytes(&mut stream, "404 Not Found", "text/plain", b"hls session expired");
                        return Ok(());
                    };
                    let vts = s.v_ts.max(1) as f64;
                    let max_dur = s
                        .v_sidx
                        .iter()
                        .map(|e| (e.duration as f64) / vts)
                        .fold(1.0f64, f64::max)
                        .ceil() as u64;
                    let mut out = format!(
                        "#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:{}\n#EXT-X-MEDIA-SEQUENCE:0\n#EXT-X-PLAYLIST-TYPE:VOD\n",
                        max_dur.max(1)
                    );
                    for (i, e) in s.v_sidx.iter().enumerate() {
                        let dur = (e.duration as f64) / vts;
                        out.push_str(&format!("#EXTINF:{:.3},\n/hls/{}/seg_{}.ts\n", dur, tok, i));
                    }
                    out.push_str("#EXT-X-ENDLIST\n");
                    out
                };
                send_bytes(&mut stream, "200 OK", "application/vnd.apple.mpegurl", m3u8.as_bytes());
                return Ok(());
            }
            if let Some(seg_str) = file.strip_prefix("seg_").and_then(|x| x.strip_suffix(".ts")) {
                let seg_idx = seg_str.parse::<usize>().unwrap_or(0);
                let job = {
                    let map = st.bili.hls_map.lock().unwrap();
                    let Some(s) = map.get(tok) else {
                        send_bytes(&mut stream, "404 Not Found", "text/plain", b"hls expired");
                        return Ok(());
                    };
                    let Some(ve) = s.v_sidx.get(seg_idx) else {
                        send_bytes(&mut stream, "404 Not Found", "text/plain", b"seg out of range");
                        return Ok(());
                    };
                    // Strict overlap (no +-50ms padding!) + exact 90kHz clipping in build_mpegts_segment
                    let v_ts_u = s.v_ts.max(1) as u128;
                    let v_start_90 = ((ve.pts as u128 * 90000) / v_ts_u) as u64;
                    let v_end_90 = (((ve.pts + ve.duration) as u128 * 90000) / v_ts_u) as u64;
                    let v_start_sec = (ve.pts as f64) / (s.v_ts.max(1) as f64);
                    let v_end_sec = ((ve.pts + ve.duration) as f64) / (s.v_ts.max(1) as f64);
                    let ats = s.a_ts.max(1) as f64;
                    let a_matches: Vec<_> = s
                        .a_sidx
                        .iter()
                        .filter(|ae| {
                            let a0 = (ae.pts as f64) / ats;
                            let a1 = ((ae.pts + ae.duration) as f64) / ats;
                            a1 > v_start_sec + 0.0005 && a0 < v_end_sec - 0.0005
                        })
                        .cloned()
                        .collect();
                    let a_range = if !a_matches.is_empty() {
                        Some((
                            a_matches.first().unwrap().start,
                            a_matches.last().unwrap().end,
                            a_matches.first().unwrap().pts,
                        ))
                    } else {
                        None
                    };
                    (
                        s.video_url.clone(),
                        s.audio_url.clone(),
                        s.referer.clone(),
                        s.vinit.clone(),
                        s.ainit.clone(),
                        ve.clone(),
                        a_range,
                        v_start_90,
                        v_end_90,
                    )
                };
                let (v_url, a_url, referer, vinit, ainit, ve, a_range, v_start_90, v_end_90) = job;
                let vfrag = match http_client::fetch_range(&v_url, ve.start, ve.end, &referer) {
                    Ok(b) => b,
                    Err(e) => {
                        send_bytes(&mut stream, "502 Bad Gateway", "text/plain", e.as_bytes());
                        return Ok(());
                    }
                };
                let (afrag, a_base_pts) = if let Some((a0, a1, apts)) = a_range {
                    let b = http_client::fetch_range(&a_url, a0, a1, &referer).unwrap_or_default();
                    (b, apts)
                } else {
                    (Vec::new(), 0)
                };
                let ts_bytes = dash::build_mpegts_segment(&vinit, &ainit, &vfrag, &afrag, ve.pts, a_base_pts, v_start_90, v_end_90);
                send_bytes(&mut stream, "200 OK", "video/mp2t", &ts_bytes);
                return Ok(());
            }
        }
    }

    // ---- Cover image disk-cached proxy ----
    if path == "/api/cover" {
        let img_url = q_str("url");
        if img_url.is_empty() {
            send_bytes(&mut stream, "400 Bad Request", "text/plain", b"missing url");
            return Ok(());
        }
        let hash = fnv1a_hex(img_url);
        let disk_path = st.cache.covers_dir.join(format!("{}.jpg", hash));
        if let Ok(bytes) = fs::read(&disk_path) {
            send_bytes(&mut stream, "200 OK", "image/jpeg", &bytes);
            return Ok(());
        }
        match http_client::request("GET", img_url, &[("Referer", "https://www.bilibili.com/")], None, 4 * 1024 * 1024) {
            Ok(resp) if resp.status == 200 && !resp.body.is_empty() => {
                let _ = atomic_write_file(&disk_path, &resp.body);
                let ct = resp.header("content-type").unwrap_or("image/jpeg");
                send_bytes(&mut stream, "200 OK", ct, &resp.body);
            }
            _ => {
                send_bytes(&mut stream, "404 Not Found", "text/plain", b"cover error");
            }
        }
        return Ok(());
    }

    // ---- Offline cached video serving (Range-capable) ----
    if let Some(id) = path.strip_prefix("/cache/video/") {
        let vp = st.cache.video_path(id);
        let Ok(mut f) = File::open(&vp) else {
            send_bytes(&mut stream, "404 Not Found", "text/plain", b"cache missing");
            return Ok(());
        };
        let total = f.metadata().map(|m| m.len()).unwrap_or(0);
        let (start, end, is_partial) = if let Some(ref rh) = range_hdr {
            if let Some(spec) = rh.strip_prefix("bytes=") {
                let mut p = spec.split('-');
                let s = p.next().and_then(|x| x.parse::<u64>().ok()).unwrap_or(0);
                let e = p.next().and_then(|x| x.parse::<u64>().ok()).unwrap_or(total.saturating_sub(1)).min(total.saturating_sub(1));
                (s.min(e), e, true)
            } else {
                (0, total.saturating_sub(1), false)
            }
        } else {
            (0, total.saturating_sub(1), false)
        };
        let len = if total == 0 { 0 } else { end - start + 1 };
        let hdr = if is_partial {
            format!(
                "HTTP/1.1 206 Partial Content\r\nContent-Type: video/mp4\r\nAccept-Ranges: bytes\r\nContent-Range: bytes {}-{}/{}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                start, end, total, len
            )
        } else {
            format!(
                "HTTP/1.1 200 OK\r\nContent-Type: video/mp4\r\nAccept-Ranges: bytes\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                len
            )
        };
        let _ = stream.write_all(hdr.as_bytes());
        if method != "HEAD" && len > 0 {
            let _ = f.seek(SeekFrom::Start(start));
            let mut rem = len;
            let mut buf = [0u8; 32 * 1024];
            while rem > 0 {
                let want = (buf.len() as u64).min(rem) as usize;
                match f.read(&mut buf[..want]) {
                    Ok(0) => break,
                    Ok(n) => {
                        if stream.write_all(&buf[..n]).is_err() {
                            break;
                        }
                        rem -= n as u64;
                    }
                    Err(_) => break,
                }
            }
        }
        let _ = stream.flush();
        return Ok(());
    }

    // ---- JSON API routes ----
    let result: Result<Value, String> = (|| -> Result<Value, String> {
        match path {
        "/api/config/api_base" => {
            if method == "POST" {
                let raw = String::from_utf8_lossy(&body);
                st.bili.set_api_base(&raw)
            } else {
                Ok(st.bili.get_api_base())
            }
        }
        "/api/account" => Ok(st.bili.account_info()),
        "/api/account/refresh" => Ok(st.bili.refresh_account()),
        "/api/login/qr" => st.bili.qr_generate(),
        "/api/login/poll" => st.bili.qr_poll(q_str("key")),
        "/api/login/cookie" => {
            let cookie = String::from_utf8_lossy(&body);
            st.bili.set_cookie_string(&cookie)
        }
        "/api/logout" => {
            st.history.clear();
            Ok(st.bili.logout())
        }
        "/api/feed/recommend" => st.bili.recommend(q_u32("pn").max(1), q_u32("ps").max(16)),
        "/api/feed/popular" => st.bili.popular(q_u32("pn").max(1), q_u32("ps").max(20)),
        "/api/feed/region" => st.bili.region(q_u32("rid"), q_u32("pn").max(1), q_u32("ps").max(20)),
        "/api/search" => st.bili.search(q_str("kw"), q_u32("pn").max(1), q_str("order")),
        "/api/video/view" => {
            let mut v = st.bili.video_view(q_str("bvid"), q_u64("aid"))?;
            let bvid = v["bvid"].as_str().unwrap_or("").to_string();
            let cid = v["cid"].as_u64().unwrap_or(0);
            if let Some(obj) = v.as_object_mut() {
                obj.insert("resume_sec".to_string(), json!(st.history.progress_for(&bvid, cid).unwrap_or(0)));
                obj.insert("cached".to_string(), json!(st.cache.cached_cids_for(&bvid)));
            }
            Ok(v)
        }
        "/api/video/related" => st.bili.video_related(q_str("bvid")),
        "/api/video/playurl" => {
            let bvid = q_str("bvid");
            let cid = q_u64("cid");
            let qn = q_u64("qn");
            let mode = q_str("mode");
            // If offline cache exists and is done, prefer it when requested or offline!
            let tid = CacheManager::task_id_for(bvid, cid);
            if q_str("prefer_cache") == "1" && st.cache.video_path(&tid).exists() {
                Ok(json!({
                    "ok": true,
                    "format": "local",
                    "play_url": format!("http://127.0.0.1:{}/cache/video/{}", st.port, tid),
                    "requested_qn": qn,
                    "actual_qn": qn,
                    "actual_label": "已缓存",
                    "degraded": false,
                    "qualities": [{"qn": qn, "label": "已缓存"}],
                }))
            } else {
                st.bili.prepare_play_url(bvid, cid, qn, mode, st.port)
            }
        }
        "/api/danmaku" => {
            let cid = q_u64("cid");
            let bvid = q_str("bvid");
            let max = q_u32("max").clamp(200, 3000) as usize;
            let tid = CacheManager::task_id_for(bvid, cid);
            if let Ok(local_xml) = fs::read_to_string(st.cache.danmaku_path(&tid)) {
                Ok(BiliClient::parse_danmaku_xml(&local_xml, max))
            } else {
                let xml = st.bili.fetch_danmaku_xml(cid)?;
                Ok(BiliClient::parse_danmaku_xml(&xml, max))
            }
        }
        "/api/danmaku/send" => {
            let v: Value = serde_json::from_slice(&body).map_err(|e| e.to_string())?;
            st.bili.send_danmaku(
                v["aid"].as_u64().unwrap_or(0),
                v["cid"].as_u64().unwrap_or(0),
                v["msg"].as_str().unwrap_or(""),
                v["progress_ms"].as_u64().unwrap_or(0),
                v["color"].as_u64().unwrap_or(0xffffff) as u32,
                v["mode"].as_u64().unwrap_or(1) as u32,
            )
        }
        "/api/replies" => st.bili.replies(q_u64("aid"), q_u32("pn").max(1), q_u32("ps").max(20), q_u32("sort")),
        "/api/replies/sub" => st.bili.reply_sub(q_u64("aid"), q_u64("root"), q_u32("pn").max(1)),
        "/api/replies/add" => {
            let v: Value = serde_json::from_slice(&body).map_err(|e| e.to_string())?;
            st.bili.reply_add(
                v["aid"].as_u64().unwrap_or(0),
                v["msg"].as_str().unwrap_or(""),
                v["root"].as_u64().unwrap_or(0),
                v["parent"].as_u64().unwrap_or(0),
            )
        }
        "/api/video/like" => {
            let v: Value = serde_json::from_slice(&body).map_err(|e| e.to_string())?;
            st.bili.video_like(v["aid"].as_u64().unwrap_or(0), v["like"].as_bool().unwrap_or(true))
        }
        "/api/video/coin" => {
            let v: Value = serde_json::from_slice(&body).map_err(|e| e.to_string())?;
            st.bili.video_coin(v["aid"].as_u64().unwrap_or(0), v["num"].as_u64().unwrap_or(1) as u32)
        }
        "/api/fav/folders" => st.bili.fav_folders(),
        "/api/fav/list" => st.bili.fav_list(q_u64("media_id"), q_u32("pn").max(1)),
        "/api/fav/add" => {
            let v: Value = serde_json::from_slice(&body).map_err(|e| e.to_string())?;
            st.bili.fav_add(v["aid"].as_u64().unwrap_or(0), v["media_id"].as_u64().unwrap_or(0))
        }
        "/api/user/videos" => st.bili.user_videos(q_u64("mid"), q_u32("pn").max(1)),
        "/api/history/local" => Ok(json!({"ok": true, "items": st.history.list()})),
        "/api/history/cloud" => st.bili.history_cloud(q_u64("max"), q_u64("view_at")),
        "/api/history/progress" => {
            let p = st.history.progress_for(q_str("bvid"), q_u64("cid")).unwrap_or(0);
            Ok(json!({"ok": true, "progress_sec": p}))
        }
        "/api/history/report" => {
            let v: Value = serde_json::from_slice(&body).map_err(|e| e.to_string())?;
            let incognito = v["incognito"].as_bool().unwrap_or(false);
            if incognito {
                return Ok(json!({"ok": true, "incognito": true}));
            }
            let item = HistoryItem {
                bvid: v["bvid"].as_str().unwrap_or("").to_string(),
                aid: v["aid"].as_u64().unwrap_or(0),
                cid: v["cid"].as_u64().unwrap_or(0),
                part: v["part"].as_u64().unwrap_or(1) as u32,
                part_title: v["part_title"].as_str().unwrap_or("").to_string(),
                title: v["title"].as_str().unwrap_or("").to_string(),
                cover: v["cover"].as_str().unwrap_or("").to_string(),
                owner: v["owner"].as_str().unwrap_or("").to_string(),
                duration: v["duration"].as_u64().unwrap_or(0),
                progress_sec: v["progress_sec"].as_u64().unwrap_or(0),
                updated_at: unix_now(),
            };
            let aid = item.aid;
            let cid = item.cid;
            let prog = item.progress_sec;
            if !item.bvid.is_empty() {
                st.history.record(item);
            }
            let cloud = if v["sync_cloud"].as_bool().unwrap_or(true) {
                st.bili.history_report(aid, cid, prog).ok()
            } else {
                None
            };
            Ok(json!({"ok": true, "cloud": cloud}))
        }
        "/api/history/delete" => {
            st.history.remove(q_str("bvid"));
            Ok(json!({"ok": true}))
        }
        "/api/history/clear" => {
            st.history.clear();
            Ok(json!({"ok": true}))
        }
        "/api/cache/list" => Ok(st.cache.list_json()),
        "/api/cache/add" => {
            let reqs: Vec<EnqueueRequest> = serde_json::from_slice(&body).map_err(|e| format!("bad cache add json: {}", e))?;
            Ok(st.cache.enqueue_batch(Arc::clone(&st.bili), reqs))
        }
        "/api/cache/pause" => Ok(st.cache.pause(q_str("id"))),
        "/api/cache/resume" => Ok(st.cache.resume(Arc::clone(&st.bili), q_str("id"))),
        "/api/cache/delete" => Ok(st.cache.delete(q_str("id"))),
        "/api/cache/delete_video" => Ok(st.cache.delete_by_bvid(q_str("bvid"))),
        "/api/cache/clear_covers" => Ok(st.cache.clear_covers()),
        _ => Err("__NOT_FOUND__".to_string()),
        }
    })();

    match result {
        Ok(v) => send_json(&mut stream, "200 OK", &v),
        Err(e) if e == "__NOT_FOUND__" => send_json(&mut stream, "404 Not Found", &json!({"ok": false, "error": "not found"})),
        Err(e) => send_err(&mut stream, &e),
    }
    Ok(())
}
