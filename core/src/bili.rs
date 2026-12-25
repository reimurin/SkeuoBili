use std::collections::HashMap;
use std::fs;
use std::path::PathBuf;
use std::sync::Mutex;

use qrcode::{Color, QrCode};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

use crate::dash::{self, AudioInit, SidxEntry, VideoInit};
use crate::http_client::{self, HttpResponse};
use crate::util::{atomic_write_file, md5_hex, normalize_https_url, strip_html_tags, unix_now, url_encode, xml_unescape};

const MIXIN_KEY_ENC_TAB: [usize; 64] = [
    46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35,
    27, 43, 5, 49, 33, 9, 42, 19, 29, 28, 14, 39, 12, 38, 41, 13,
    37, 48, 7, 16, 24, 55, 40, 61, 26, 17, 0, 1, 60, 51, 30, 4,
    22, 25, 54, 21, 56, 59, 6, 63, 57, 62, 11, 36, 20, 34, 44, 52,
];

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct Session {
    pub buvid3: String,
    pub buvid4: String,
    pub sessdata: String,
    pub bili_jct: String,
    pub dedeuserid: String,
    pub uname: String,
    pub face: String,
    pub mid: u64,
    pub vip_type: u32,
    pub vip_status: u32,
    pub img_key: String,
    pub sub_key: String,
    pub wbi_ts: u64,
    #[serde(default)]
    pub custom_api_base: String,
}

impl Session {
    pub fn is_logged_in(&self) -> bool {
        !self.sessdata.is_empty()
    }

    pub fn cookie_header(&self) -> String {
        let mut parts = Vec::new();
        if !self.buvid3.is_empty() {
            parts.push(format!("buvid3={}", self.buvid3));
        }
        if !self.buvid4.is_empty() {
            parts.push(format!("buvid4={}", self.buvid4));
        }
        if !self.sessdata.is_empty() {
            parts.push(format!("SESSDATA={}", self.sessdata));
        }
        if !self.bili_jct.is_empty() {
            parts.push(format!("bili_jct={}", self.bili_jct));
        }
        if !self.dedeuserid.is_empty() {
            parts.push(format!("DedeUserID={}", self.dedeuserid));
        }
        parts.join("; ")
    }
}

pub struct StreamProxyEntry {
    pub url: String,
    pub referer: String,
    pub created_at: u64,
}

pub struct HlsSession {
    pub video_url: String,
    pub audio_url: String,
    pub referer: String,
    pub vinit: VideoInit,
    pub ainit: AudioInit,
    pub v_ts: u32,
    pub a_ts: u32,
    pub v_sidx: Vec<SidxEntry>,
    pub a_sidx: Vec<SidxEntry>,
    pub duration: f64,
    pub created_at: u64,
}

pub struct BiliClient {
    session_path: PathBuf,
    pub session: Mutex<Session>,
    pub proxy_map: Mutex<HashMap<String, StreamProxyEntry>>,
    pub hls_map: Mutex<HashMap<String, HlsSession>>,
    token_seq: Mutex<u64>,
}

impl BiliClient {
    pub fn new(data_dir: &PathBuf) -> Self {
        let session_path = data_dir.join("session.json");
        let session = fs::read_to_string(&session_path)
            .ok()
            .and_then(|s| serde_json::from_str::<Session>(&s).ok())
            .unwrap_or_default();
        Self {
            session_path,
            session: Mutex::new(session),
            proxy_map: Mutex::new(HashMap::new()),
            hls_map: Mutex::new(HashMap::new()),
            token_seq: Mutex::new(1),
        }
    }

    fn save_session(&self, s: &Session) {
        if let Ok(b) = serde_json::to_vec(s) {
            let _ = atomic_write_file(&self.session_path, &b);
        }
    }

    fn next_token(&self, prefix: &str) -> String {
        let mut g = self.token_seq.lock().unwrap();
        let n = *g;
        *g += 1;
        format!("{}_{}_{}", prefix, unix_now(), n)
    }

    pub fn api_url(&self, path: &str) -> String {
        let base = self.session.lock().unwrap().custom_api_base.clone();
        let clean = base.trim().trim_end_matches('/');
        if clean.starts_with("https://") || clean.starts_with("http://") {
            format!("{}{}", clean, path)
        } else {
            format!("https://api.bilibili.com{}", path)
        }
    }

    pub fn get_api_base(&self) -> Value {
        let b = self.session.lock().unwrap().custom_api_base.clone();
        json!({"ok": true, "api_base": b})
    }

    pub fn set_api_base(&self, raw: &str) -> Result<Value, String> {
        let trimmed = raw.trim().trim_end_matches('/');
        if !trimmed.is_empty() && !trimmed.starts_with("https://") && !trimmed.starts_with("http://") {
            return Err("根地址须以 https:// 或 http:// 开头（或留空恢复默认）".to_string());
        }
        let mut s = self.session.lock().unwrap();
        s.custom_api_base = trimmed.to_string();
        self.save_session(&s);
        Ok(json!({"ok": true, "api_base": s.custom_api_base}))
    }

    pub fn ensure_buvid(&self) {
        let need = {
            let s = self.session.lock().unwrap();
            s.buvid3.is_empty()
        };
        if !need {
            return;
        }
        let spi_url = self.api_url("/x/frontend/finger/spi");
        if let Ok(resp) = http_client::request(
            "GET",
            &spi_url,
            &[("Referer", "https://www.bilibili.com/")],
            None,
            256 * 1024,
        ) {
            if let Ok(v) = serde_json::from_slice::<Value>(&resp.body) {
                if v["code"].as_i64() == Some(0) {
                    let b3 = v["data"]["b_3"].as_str().unwrap_or("").to_string();
                    let b4 = v["data"]["b_4"].as_str().unwrap_or("").to_string();
                    if !b3.is_empty() {
                        let mut s = self.session.lock().unwrap();
                        s.buvid3 = b3;
                        s.buvid4 = b4;
                        self.save_session(&s);
                    }
                }
            }
        }
    }

    pub fn get_json(&self, url: &str, referer: &str) -> Result<Value, String> {
        self.ensure_buvid();
        let cookie = self.session.lock().unwrap().cookie_header();
        let mut hdrs = vec![
            ("Referer", referer),
            ("Accept", "application/json, text/plain, */*"),
            ("Accept-Encoding", "gzip, deflate"),
        ];
        if !cookie.is_empty() {
            hdrs.push(("Cookie", cookie.as_str()));
        }
        let resp = http_client::request("GET", url, &hdrs, None, 8 * 1024 * 1024)?;
        if resp.status >= 400 {
            return Err(format!("HTTP {}", resp.status));
        }
        serde_json::from_slice::<Value>(&resp.body)
            .map_err(|e| format!("bad json ({} bytes): {}", resp.body.len(), e))
    }

    pub fn post_form(&self, url: &str, form: &str, referer: &str) -> Result<Value, String> {
        self.ensure_buvid();
        let cookie = self.session.lock().unwrap().cookie_header();
        let mut hdrs = vec![
            ("Referer", referer),
            ("Origin", "https://www.bilibili.com"),
            ("Content-Type", "application/x-www-form-urlencoded"),
            ("Accept-Encoding", "gzip, deflate"),
        ];
        if !cookie.is_empty() {
            hdrs.push(("Cookie", cookie.as_str()));
        }
        let resp = http_client::request("POST", url, &hdrs, Some(form.as_bytes()), 4 * 1024 * 1024)?;
        serde_json::from_slice::<Value>(&resp.body)
            .map_err(|e| format!("bad post json: {}", e))
    }

    pub fn ensure_wbi(&self) -> Result<(String, String), String> {
        {
            let s = self.session.lock().unwrap();
            if !s.img_key.is_empty() && !s.sub_key.is_empty() && unix_now().saturating_sub(s.wbi_ts) < 3600 {
                return Ok((s.img_key.clone(), s.sub_key.clone()));
            }
        }
        let nav_url = self.api_url("/x/web-interface/nav");
        let v = self.get_json(&nav_url, "https://www.bilibili.com/")?;
        let img_url = v["data"]["wbi_img"]["img_url"].as_str().unwrap_or("");
        let sub_url = v["data"]["wbi_img"]["sub_url"].as_str().unwrap_or("");
        let extract = |u: &str| -> String {
            u.rsplit('/')
                .next()
                .unwrap_or("")
                .split('.')
                .next()
                .unwrap_or("")
                .to_string()
        };
        let ik = extract(img_url);
        let sk = extract(sub_url);
        if ik.is_empty() || sk.is_empty() {
            return Err("failed to fetch wbi keys".to_string());
        }
        let mut s = self.session.lock().unwrap();
        s.img_key = ik.clone();
        s.sub_key = sk.clone();
        s.wbi_ts = unix_now();
        if v["code"].as_i64() == Some(0) {
            s.uname = v["data"]["uname"].as_str().unwrap_or("").to_string();
            s.face = normalize_https_url(v["data"]["face"].as_str().unwrap_or(""));
            s.mid = v["data"]["mid"].as_u64().unwrap_or(0);
            s.vip_type = v["data"]["vipType"].as_u64().unwrap_or(0) as u32;
            s.vip_status = v["data"]["vipStatus"].as_u64().unwrap_or(0) as u32;
        }
        self.save_session(&s);
        Ok((ik, sk))
    }

    pub fn wbi_sign(&self, mut params: Vec<(&str, String)>) -> Result<String, String> {
        let (img_key, sub_key) = self.ensure_wbi()?;
        let orig = format!("{}{}", img_key, sub_key);
        let orig_bytes = orig.as_bytes();
        let mut mixin = String::with_capacity(32);
        for &idx in &MIXIN_KEY_ENC_TAB {
            if idx < orig_bytes.len() {
                mixin.push(orig_bytes[idx] as char);
            }
            if mixin.len() == 32 {
                break;
            }
        }
        let wts = unix_now().to_string();
        params.push(("wts", wts));
        params.sort_by(|a, b| a.0.cmp(b.0));

        let query = params
            .iter()
            .map(|(k, v)| {
                let filtered: String = v
                    .chars()
                    .filter(|c| !matches!(c, '!' | '\'' | '(' | ')' | '*'))
                    .collect();
                format!("{}={}", url_encode(k), url_encode(&filtered))
            })
            .collect::<Vec<_>>()
            .join("&");

        let w_rid = md5_hex(&format!("{}{}", query, mixin));
        Ok(format!("{}&w_rid={}", query, w_rid))
    }

    pub fn account_info(&self) -> Value {
        let s = self.session.lock().unwrap().clone();
        json!({
            "ok": true,
            "logged_in": s.is_logged_in(),
            "mid": s.mid,
            "uname": s.uname,
            "face": s.face,
            "vip_type": s.vip_type,
            "vip_status": s.vip_status,
        })
    }

    pub fn refresh_account(&self) -> Value {
        let nav_url = self.api_url("/x/web-interface/nav");
        if let Ok(v) = self.get_json(&nav_url, "https://www.bilibili.com/") {
            let mut s = self.session.lock().unwrap();
            if v["code"].as_i64() == Some(0) {
                s.uname = v["data"]["uname"].as_str().unwrap_or("").to_string();
                s.face = normalize_https_url(v["data"]["face"].as_str().unwrap_or(""));
                s.mid = v["data"]["mid"].as_u64().unwrap_or(0);
                s.vip_type = v["data"]["vipType"].as_u64().unwrap_or(0) as u32;
                s.vip_status = v["data"]["vipStatus"].as_u64().unwrap_or(0) as u32;
                self.save_session(&s);
            } else if v["code"].as_i64() == Some(-101) && s.is_logged_in() {
                s.sessdata.clear();
                s.bili_jct.clear();
                s.dedeuserid.clear();
                s.uname.clear();
                s.face.clear();
                s.mid = 0;
                s.vip_type = 0;
                s.vip_status = 0;
                self.save_session(&s);
            }
        }
        self.account_info()
    }

    pub fn set_cookie_string(&self, cookie_str: &str) -> Result<Value, String> {
        let mut sess = self.session.lock().unwrap().clone();
        for part in cookie_str.split(';') {
            let p = part.trim();
            if let Some(pos) = p.find('=') {
                let k = p[..pos].trim();
                let v = p[pos + 1..].trim();
                match k {
                    "SESSDATA" => sess.sessdata = v.to_string(),
                    "bili_jct" => sess.bili_jct = v.to_string(),
                    "DedeUserID" => sess.dedeuserid = v.to_string(),
                    "buvid3" => sess.buvid3 = v.to_string(),
                    "buvid4" => sess.buvid4 = v.to_string(),
                    _ => {}
                }
            }
        }
        if sess.sessdata.is_empty() {
            return Err("Cookie 中未找到 SESSDATA".to_string());
        }
        {
            let mut g = self.session.lock().unwrap();
            *g = sess;
            self.save_session(&g);
        }
        Ok(self.refresh_account())
    }

    pub fn logout(&self) -> Value {
        let mut s = self.session.lock().unwrap();
        s.sessdata.clear();
        s.bili_jct.clear();
        s.dedeuserid.clear();
        s.uname.clear();
        s.face.clear();
        s.mid = 0;
        s.vip_type = 0;
        s.vip_status = 0;
        self.save_session(&s);
        json!({"ok": true})
    }

    pub fn qr_generate(&self) -> Result<Value, String> {
        self.ensure_buvid();
        let v = self.get_json(
            "https://passport.bilibili.com/x/passport-login/web/qrcode/generate",
            "https://passport.bilibili.com/",
        )?;
        if v["code"].as_i64() != Some(0) {
            return Err(v["message"].as_str().unwrap_or("qr generate failed").to_string());
        }
        let url = v["data"]["url"].as_str().unwrap_or("").to_string();
        let key = v["data"]["qrcode_key"].as_str().unwrap_or("").to_string();
        let code = QrCode::new(url.as_bytes()).map_err(|e| format!("qr encode: {}", e))?;
        let width = code.width();
        let colors = code.into_colors();
        let mut rows = Vec::with_capacity(width);
        for y in 0..width {
            let mut row = String::with_capacity(width);
            for x in 0..width {
                row.push(if colors[y * width + x] == Color::Dark { '1' } else { '0' });
            }
            rows.push(row);
        }
        Ok(json!({
            "ok": true,
            "url": url,
            "qrcode_key": key,
            "size": width,
            "matrix": rows
        }))
    }

    fn apply_set_cookies(&self, resp: &HttpResponse) {
        let mut s = self.session.lock().unwrap();
        for hdr in resp.set_cookies() {
            if let Some(kv) = hdr.split(';').next() {
                if let Some(pos) = kv.find('=') {
                    let k = kv[..pos].trim();
                    let v = kv[pos + 1..].trim();
                    match k {
                        "SESSDATA" => s.sessdata = v.to_string(),
                        "bili_jct" => s.bili_jct = v.to_string(),
                        "DedeUserID" => s.dedeuserid = v.to_string(),
                        "buvid3" => s.buvid3 = v.to_string(),
                        "buvid4" => s.buvid4 = v.to_string(),
                        _ => {}
                    }
                }
            }
        }
        self.save_session(&s);
    }

    pub fn qr_poll(&self, key: &str) -> Result<Value, String> {
        let url = format!(
            "https://passport.bilibili.com/x/passport-login/web/qrcode/poll?qrcode_key={}",
            url_encode(key)
        );
        let resp = http_client::request("GET", &url, &[("Referer", "https://passport.bilibili.com/")], None, 512 * 1024)?;
        let v: Value = serde_json::from_slice(&resp.body).map_err(|e| e.to_string())?;
        let dcode = v["data"]["code"].as_i64().unwrap_or(-1);
        let msg = v["data"]["message"].as_str().unwrap_or("").to_string();
        if dcode == 0 {
            self.apply_set_cookies(&resp);
            // Also extract fallback query params from data.url
            if let Some(cb_url) = v["data"]["url"].as_str() {
                if let Some(qpos) = cb_url.find('?') {
                    let qmap = crate::util::parse_query(&cb_url[qpos + 1..]);
                    let mut s = self.session.lock().unwrap();
                    if s.sessdata.is_empty() {
                        if let Some(x) = qmap.get("SESSDATA") {
                            s.sessdata = x.clone();
                        }
                    }
                    if s.bili_jct.is_empty() {
                        if let Some(x) = qmap.get("bili_jct") {
                            s.bili_jct = x.clone();
                        }
                    }
                    if s.dedeuserid.is_empty() {
                        if let Some(x) = qmap.get("DedeUserID") {
                            s.dedeuserid = x.clone();
                        }
                    }
                    self.save_session(&s);
                }
            }
            let acc = self.refresh_account();
            return Ok(json!({"ok": true, "status": 0, "message": "登录成功", "account": acc}));
        }
        Ok(json!({"ok": true, "status": dcode, "message": msg}))
    }

    fn normalize_video_card(it: &Value) -> Value {
        let dur_sec = if let Some(d) = it["duration"].as_u64() {
            d
        } else if let Some(ds) = it["duration"].as_str() {
            // "MM:SS" or "HH:MM:SS"
            let mut acc = 0u64;
            for part in ds.split(':') {
                acc = acc * 60 + part.parse::<u64>().unwrap_or(0);
            }
            acc
        } else {
            0
        };
        let title_raw = it["title"].as_str().unwrap_or("");
        let owner = it["owner"]["name"]
            .as_str()
            .or_else(|| it["author"].as_str())
            .unwrap_or("");
        let cover = it["pic"].as_str().or_else(|| it["cover"].as_str()).unwrap_or("");
        let view = it["stat"]["view"]
            .as_u64()
            .or_else(|| it["play"].as_u64())
            .unwrap_or(0);
        let danmaku = it["stat"]["danmaku"]
            .as_u64()
            .or_else(|| it["video_review"].as_u64())
            .unwrap_or(0);
        json!({
            "bvid": it["bvid"].as_str().unwrap_or(""),
            "aid": it["aid"].as_u64().or_else(|| it["id"].as_u64()).unwrap_or(0),
            "cid": it["cid"].as_u64().unwrap_or(0),
            "title": strip_html_tags(title_raw),
            "cover": normalize_https_url(cover),
            "owner": owner,
            "mid": it["owner"]["mid"].as_u64().or_else(|| it["mid"].as_u64()).unwrap_or(0),
            "duration": dur_sec,
            "view": view,
            "danmaku": danmaku,
        })
    }

    pub fn popular(&self, pn: u32, ps: u32) -> Result<Value, String> {
        let url = self.api_url(&format!("/x/web-interface/popular?pn={}&ps={}", pn.max(1), ps.clamp(1, 30)));
        let v = self.get_json(&url, "https://www.bilibili.com/")?;
        if v["code"].as_i64() != Some(0) {
            return Err(v["message"].as_str().unwrap_or("popular failed").to_string());
        }
        let items: Vec<Value> = v["data"]["list"]
            .as_array()
            .map(|a| a.iter().map(Self::normalize_video_card).collect())
            .unwrap_or_default();
        Ok(json!({"ok": true, "items": items, "no_more": v["data"]["no_more"].as_bool().unwrap_or(false)}))
    }

    pub fn recommend(&self, fresh_idx: u32, ps: u32) -> Result<Value, String> {
        let params = vec![
            ("ps", ps.clamp(1, 20).to_string()),
            ("fresh_idx", fresh_idx.max(1).to_string()),
            ("feed_version", "V8".to_string()),
            ("homepage_ver", "1".to_string()),
        ];
        if let Ok(signed) = self.wbi_sign(params) {
            let url = self.api_url(&format!("/x/web-interface/wbi/index/top/feed/rcmd?{}", signed));
            if let Ok(v) = self.get_json(&url, "https://www.bilibili.com/") {
                if v["code"].as_i64() == Some(0) {
                    let items: Vec<Value> = v["data"]["item"]
                        .as_array()
                        .map(|a| {
                            a.iter()
                                .filter(|x| x["bvid"].as_str().map(|s| !s.is_empty()).unwrap_or(false))
                                .map(Self::normalize_video_card)
                                .collect()
                        })
                        .unwrap_or_default();
                    if !items.is_empty() {
                        return Ok(json!({"ok": true, "items": items, "source": "rcmd"}));
                    }
                }
            }
        }
        // Clean fallback to popular
        self.popular(fresh_idx, ps)
    }

    pub fn region(&self, rid: u32, pn: u32, ps: u32) -> Result<Value, String> {
        let url = self.api_url(&format!(
            "/x/web-interface/dynamic/region?rid={}&pn={}&ps={}",
            rid,
            pn.max(1),
            ps.clamp(1, 20)
        ));
        let v = self.get_json(&url, "https://www.bilibili.com/")?;
        if v["code"].as_i64() != Some(0) {
            return Err(v["message"].as_str().unwrap_or("region failed").to_string());
        }
        let items: Vec<Value> = v["data"]["archives"]
            .as_array()
            .map(|a| a.iter().map(Self::normalize_video_card).collect())
            .unwrap_or_default();
        Ok(json!({"ok": true, "items": items}))
    }

    pub fn search(&self, keyword: &str, page: u32, order: &str) -> Result<Value, String> {
        let kw = keyword.trim();
        // Direct BV / AV jump
        if (kw.starts_with("BV1") || kw.starts_with("bv1")) && kw.len() >= 10 {
            if let Ok(detail) = self.video_view(kw, 0) {
                let card = json!({
                    "bvid": detail["bvid"],
                    "aid": detail["aid"],
                    "cid": detail["cid"],
                    "title": detail["title"],
                    "cover": detail["cover"],
                    "owner": detail["owner"]["name"],
                    "mid": detail["owner"]["mid"],
                    "duration": detail["duration"],
                    "view": detail["stat"]["view"],
                    "danmaku": detail["stat"]["danmaku"],
                });
                return Ok(json!({"ok": true, "direct": true, "items": [card], "num_pages": 1}));
            }
        }
        let lower = kw.to_ascii_lowercase();
        if let Some(num) = lower.strip_prefix("av") {
            if let Ok(aid) = num.parse::<u64>() {
                if let Ok(detail) = self.video_view("", aid) {
                    let card = json!({
                        "bvid": detail["bvid"],
                        "aid": detail["aid"],
                        "cid": detail["cid"],
                        "title": detail["title"],
                        "cover": detail["cover"],
                        "owner": detail["owner"]["name"],
                        "mid": detail["owner"]["mid"],
                        "duration": detail["duration"],
                        "view": detail["stat"]["view"],
                        "danmaku": detail["stat"]["danmaku"],
                    });
                    return Ok(json!({"ok": true, "direct": true, "items": [card], "num_pages": 1}));
                }
            }
        }
        let ord = if order.is_empty() { "totalrank" } else { order };
        let url = self.api_url(&format!(
            "/x/web-interface/search/type?search_type=video&keyword={}&page={}&order={}",
            url_encode(kw),
            page.max(1),
            url_encode(ord)
        ));
        let v = self.get_json(&url, "https://search.bilibili.com/")?;
        if v["code"].as_i64() != Some(0) {
            return Err(v["message"].as_str().unwrap_or("search failed").to_string());
        }
        let items: Vec<Value> = v["data"]["result"]
            .as_array()
            .map(|a| a.iter().map(Self::normalize_video_card).collect())
            .unwrap_or_default();
        Ok(json!({
            "ok": true,
            "items": items,
            "num_pages": v["data"]["numPages"].as_u64().unwrap_or(1)
        }))
    }

    pub fn video_view(&self, bvid: &str, aid: u64) -> Result<Value, String> {
        let url = if !bvid.is_empty() {
            self.api_url(&format!("/x/web-interface/view?bvid={}", url_encode(bvid)))
        } else {
            self.api_url(&format!("/x/web-interface/view?aid={}", aid))
        };
        let v = self.get_json(&url, "https://www.bilibili.com/")?;
        if v["code"].as_i64() != Some(0) {
            return Err(v["message"].as_str().unwrap_or("video view failed").to_string());
        }
        let d = &v["data"];
        let pages: Vec<Value> = d["pages"]
            .as_array()
            .map(|a| {
                a.iter()
                    .map(|p| {
                        json!({
                            "cid": p["cid"].as_u64().unwrap_or(0),
                            "page": p["page"].as_u64().unwrap_or(1),
                            "part": p["part"].as_str().unwrap_or(""),
                            "duration": p["duration"].as_u64().unwrap_or(0),
                        })
                    })
                    .collect()
            })
            .unwrap_or_default();
        Ok(json!({
            "ok": true,
            "bvid": d["bvid"].as_str().unwrap_or(""),
            "aid": d["aid"].as_u64().unwrap_or(0),
            "cid": d["cid"].as_u64().unwrap_or(0),
            "title": d["title"].as_str().unwrap_or(""),
            "desc": d["desc"].as_str().unwrap_or(""),
            "cover": normalize_https_url(d["pic"].as_str().unwrap_or("")),
            "duration": d["duration"].as_u64().unwrap_or(0),
            "pubdate": d["pubdate"].as_u64().unwrap_or(0),
            "owner": {
                "mid": d["owner"]["mid"].as_u64().unwrap_or(0),
                "name": d["owner"]["name"].as_str().unwrap_or(""),
                "face": normalize_https_url(d["owner"]["face"].as_str().unwrap_or("")),
            },
            "stat": {
                "view": d["stat"]["view"].as_u64().unwrap_or(0),
                "danmaku": d["stat"]["danmaku"].as_u64().unwrap_or(0),
                "reply": d["stat"]["reply"].as_u64().unwrap_or(0),
                "favorite": d["stat"]["favorite"].as_u64().unwrap_or(0),
                "coin": d["stat"]["coin"].as_u64().unwrap_or(0),
                "like": d["stat"]["like"].as_u64().unwrap_or(0),
            },
            "pages": pages,
        }))
    }

    pub fn video_related(&self, bvid: &str) -> Result<Value, String> {
        let url = self.api_url(&format!("/x/web-interface/archive/related?bvid={}", url_encode(bvid)));
        let v = self.get_json(&url, "https://www.bilibili.com/")?;
        let items: Vec<Value> = v["data"]
            .as_array()
            .map(|a| a.iter().take(15).map(Self::normalize_video_card).collect())
            .unwrap_or_default();
        Ok(json!({"ok": true, "items": items}))
    }

    pub fn quality_label(qn: u64) -> &'static str {
        match qn {
            116 => "1080P60",
            112 => "1080P+",
            80 => "1080P",
            74 => "720P60",
            64 => "720P",
            32 => "480P",
            16 => "360P",
            _ => "默认",
        }
    }

    /// Raw playurl fetch helper returning DASH H.264/AAC or MP4 single-stream details.
    pub fn resolve_play_sources(
        &self,
        bvid: &str,
        cid: u64,
        want_qn: u64,
        prefer_mode: &str,
    ) -> Result<PlayResolved, String> {
        let referer = format!("https://www.bilibili.com/video/{}", bvid);
        let qn = if want_qn == 0 { 80 } else { want_qn.min(80) };

        // 1. Try DASH H.264 (codecid=7) + AAC (best path for 1080P!) unless user forced mp4
        if prefer_mode != "mp4" {
            let dash_url = self.api_url(&format!(
                "/x/player/playurl?bvid={}&cid={}&qn={}&fnval=16&fnver=0&fourk=0&try_look=1",
                url_encode(bvid), cid, qn
            ));
            if let Ok(v) = self.get_json(&dash_url, &referer) {
                if v["code"].as_i64() == Some(0) {
                    let dash = &v["data"]["dash"];
                    let mut avc_videos: Vec<&Value> = dash["video"]
                        .as_array()
                        .map(|a| {
                            a.iter()
                                .filter(|x| x["codecid"].as_u64() == Some(7) && x["id"].as_u64().unwrap_or(0) <= 80)
                                .collect()
                        })
                        .unwrap_or_default();
                    avc_videos.sort_by(|a, b| b["id"].as_u64().cmp(&a["id"].as_u64()));

                    let mut avail: Vec<u64> = avc_videos
                        .iter()
                        .filter_map(|x| x["id"].as_u64())
                        .collect();
                    avail.sort_by(|a, b| b.cmp(a));
                    avail.dedup();

                    let picked_v = avc_videos
                        .iter()
                        .find(|x| x["id"].as_u64().unwrap_or(0) <= qn)
                        .or_else(|| avc_videos.last())
                        .copied();

                    let mut audios: Vec<&Value> = dash["audio"]
                        .as_array()
                        .map(|a| a.iter().collect())
                        .unwrap_or_default();
                    audios.sort_by(|a, b| a["id"].as_u64().cmp(&b["id"].as_u64()));
                    let picked_a = audios.iter().find(|x| x["id"].as_u64() == Some(30232))
                        .or_else(|| audios.first())
                        .copied();

                    if let (Some(pv), Some(pa)) = (picked_v, picked_a) {
                        let actual_q = pv["id"].as_u64().unwrap_or(64);
                        let v_url = pv["baseUrl"].as_str().or_else(|| pv["base_url"].as_str()).unwrap_or("").to_string();
                        let a_url = pa["baseUrl"].as_str().or_else(|| pa["base_url"].as_str()).unwrap_or("").to_string();
                        let v_init_r = pv["SegmentBase"]["Initialization"].as_str().unwrap_or("0-1023").to_string();
                        let v_idx_r = pv["SegmentBase"]["indexRange"].as_str().unwrap_or("1024-2047").to_string();
                        let a_init_r = pa["SegmentBase"]["Initialization"].as_str().unwrap_or("0-1023").to_string();
                        let a_idx_r = pa["SegmentBase"]["indexRange"].as_str().unwrap_or("1024-2047").to_string();
                        let duration = dash["duration"].as_f64().unwrap_or(0.0);
                        if !v_url.is_empty() && !a_url.is_empty() {
                            return Ok(PlayResolved::Dash {
                                video_url: v_url,
                                audio_url: a_url,
                                v_init_range: v_init_r,
                                v_index_range: v_idx_r,
                                a_init_range: a_init_r,
                                a_index_range: a_idx_r,
                                referer,
                                duration,
                                requested_qn: qn,
                                actual_qn: actual_q,
                                avail_qns: avail,
                            });
                        }
                    }
                }
            }
        }

        // 2. Fallback / explicit MP4 single-stream (fnval=0)
        let mp4_url = self.api_url(&format!(
            "/x/player/playurl?bvid={}&cid={}&qn={}&fnval=0&fnver=0&fourk=0&platform=html5&high_quality=1&try_look=1",
            url_encode(bvid), cid, qn
        ));
        let v = self.get_json(&mp4_url, &referer)?;
        if v["code"].as_i64() != Some(0) {
            return Err(v["message"].as_str().unwrap_or("playurl failed").to_string());
        }
        let durl = v["data"]["durl"]
            .as_array()
            .and_then(|a| a.first())
            .ok_or("no playable mp4 stream")?;
        let url = durl["url"].as_str().unwrap_or("").to_string();
        if url.is_empty() {
            return Err("empty mp4 url".to_string());
        }
        let actual_q = v["data"]["quality"].as_u64().unwrap_or(64);
        let avail: Vec<u64> = v["data"]["accept_quality"]
            .as_array()
            .map(|a| a.iter().filter_map(|x| x.as_u64()).filter(|&q| q <= 80).collect())
            .unwrap_or_else(|| vec![actual_q]);
        let dur_ms = durl["length"].as_u64().unwrap_or(0);
        Ok(PlayResolved::Mp4 {
            url,
            referer,
            duration: (dur_ms as f64) / 1000.0,
            requested_qn: qn,
            actual_qn: actual_q,
            avail_qns: avail,
        })
    }

    pub fn prepare_play_url(&self, bvid: &str, cid: u64, want_qn: u64, mode: &str, port: u16) -> Result<Value, String> {
        let resolved = self.resolve_play_sources(bvid, cid, want_qn, mode)?;
        match resolved {
            PlayResolved::Mp4 {
                url,
                referer,
                duration,
                requested_qn,
                actual_qn,
                avail_qns,
            } => {
                let tok = self.next_token("mp4");
                self.proxy_map.lock().unwrap().insert(
                    tok.clone(),
                    StreamProxyEntry {
                        url,
                        referer,
                        created_at: unix_now(),
                    },
                );
                let qualities: Vec<Value> = avail_qns
                    .iter()
                    .map(|&q| json!({"qn": q, "label": Self::quality_label(q)}))
                    .collect();
                Ok(json!({
                    "ok": true,
                    "format": "mp4",
                    "play_url": format!("http://127.0.0.1:{}/proxy/stream?token={}", port, tok),
                    "requested_qn": requested_qn,
                    "actual_qn": actual_qn,
                    "actual_label": Self::quality_label(actual_qn),
                    "degraded": actual_qn < requested_qn,
                    "duration": duration,
                    "qualities": qualities,
                }))
            }
            PlayResolved::Dash {
                video_url,
                audio_url,
                v_init_range,
                v_index_range,
                a_init_range,
                a_index_range,
                referer,
                duration,
                requested_qn,
                actual_qn,
                avail_qns,
            } => {
                let (vi0, vi1) = parse_byte_range(&v_init_range)?;
                let (vx0, vx1) = parse_byte_range(&v_index_range)?;
                let (ai0, ai1) = parse_byte_range(&a_init_range)?;
                let (ax0, ax1) = parse_byte_range(&a_index_range)?;

                // Fetch init + sidx for both tracks (only ~2KB each!)
                let v_head = http_client::fetch_range(&video_url, vi0, vx1, &referer)?;
                let a_head = http_client::fetch_range(&audio_url, ai0, ax1, &referer)?;
                let vinit_bytes = &v_head[..(vi1 - vi0 + 1) as usize];
                let vsidx_start = (vx0 - vi0) as usize;
                let vsidx_bytes = &v_head[vsidx_start..];
                let ainit_bytes = &a_head[..(ai1 - ai0 + 1) as usize];
                let asidx_start = (ax0 - ai0) as usize;
                let asidx_bytes = &a_head[asidx_start..];

                let vinit = dash::parse_video_init(vinit_bytes)?;
                let ainit = dash::parse_audio_init(ainit_bytes)?;
                let (v_ts, v_sidx) = dash::parse_sidx(vsidx_bytes, vx0)?;
                let (a_ts, a_sidx) = dash::parse_sidx(asidx_bytes, ax0)?;

                let tok = self.next_token("hls");
                {
                    let mut map = self.hls_map.lock().unwrap();
                    // Keep at most 4 live HLS sessions to stay tiny in 512MB RAM
                    if map.len() >= 4 {
                        if let Some(oldest) = map.iter().min_by_key(|(_, s)| s.created_at).map(|(k, _)| k.clone()) {
                            map.remove(&oldest);
                        }
                    }
                    map.insert(
                        tok.clone(),
                        HlsSession {
                            video_url,
                            audio_url,
                            referer,
                            vinit,
                            ainit,
                            v_ts,
                            a_ts,
                            v_sidx,
                            a_sidx,
                            duration,
                            created_at: unix_now(),
                        },
                    );
                }

                let qualities: Vec<Value> = avail_qns
                    .iter()
                    .map(|&q| json!({"qn": q, "label": Self::quality_label(q)}))
                    .collect();
                Ok(json!({
                    "ok": true,
                    "format": "hls",
                    "play_url": format!("http://127.0.0.1:{}/hls/{}/index.m3u8", port, tok),
                    "requested_qn": requested_qn,
                    "actual_qn": actual_qn,
                    "actual_label": Self::quality_label(actual_qn),
                    "degraded": actual_qn < requested_qn,
                    "duration": duration,
                    "qualities": qualities,
                }))
            }
        }
    }

    pub fn fetch_danmaku_xml(&self, cid: u64) -> Result<String, String> {
        let url = self.api_url(&format!("/x/v1/dm/list.so?oid={}", cid));
        let resp = http_client::request(
            "GET",
            &url,
            &[("Referer", "https://www.bilibili.com/"), ("Accept-Encoding", "deflate, gzip")],
            None,
            4 * 1024 * 1024,
        )?;
        Ok(String::from_utf8_lossy(&resp.body).into_owned())
    }

    pub fn parse_danmaku_xml(xml: &str, max_items: usize) -> Value {
        let mut items: Vec<(f64, u32, u32, u32, String)> = Vec::new();
        let mut rest = xml;
        while let Some(pos) = rest.find("<d p=\"") {
            let after_p = &rest[pos + 6..];
            let Some(quote_end) = after_p.find('"') else { break };
            let attr = &after_p[..quote_end];
            let Some(gt) = after_p[quote_end..].find('>') else { break };
            let text_start = &after_p[quote_end + gt + 1..];
            let Some(close) = text_start.find("</d>") else { break };
            let text = xml_unescape(&text_start[..close]);
            let parts: Vec<&str> = attr.split(',').collect();
            if parts.len() >= 4 {
                let t = parts[0].parse::<f64>().unwrap_or(0.0);
                let mode = parts[1].parse::<u32>().unwrap_or(1);
                let size = parts[2].parse::<u32>().unwrap_or(25);
                let color = parts[3].parse::<u32>().unwrap_or(0xffffff);
                if !text.trim().is_empty() {
                    items.push((t, mode, size, color, text));
                }
            }
            rest = &text_start[close + 4..];
        }
        items.sort_by(|a, b| a.0.partial_cmp(&b.0).unwrap_or(std::cmp::Ordering::Equal));
        if items.len() > max_items {
            // Evenly subsample across video timeline instead of truncating the end!
            let step = (items.len() as f64) / (max_items as f64);
            let mut sampled = Vec::with_capacity(max_items);
            for i in 0..max_items {
                let idx = ((i as f64) * step) as usize;
                if let Some(it) = items.get(idx) {
                    sampled.push(it.clone());
                }
            }
            items = sampled;
        }
        let arr: Vec<Value> = items
            .into_iter()
            .map(|(t, m, s, c, txt)| json!({"t": (t * 100.0).round() / 100.0, "m": m, "s": s, "c": c, "x": txt}))
            .collect();
        json!({"ok": true, "count": arr.len(), "items": arr})
    }

    pub fn send_danmaku(&self, aid: u64, cid: u64, msg: &str, progress_ms: u64, color: u32, mode: u32) -> Result<Value, String> {
        let csrf = self.session.lock().unwrap().bili_jct.clone();
        if csrf.is_empty() {
            return Err("请先登录账号".to_string());
        }
        let form = format!(
            "type=1&oid={}&msg={}&aid={}&progress={}&color={}&fontsize=25&pool=0&mode={}&csrf={}",
            cid,
            url_encode(msg),
            aid,
            progress_ms,
            color,
            mode,
            url_encode(&csrf)
        );
        let v = self.post_form(&self.api_url("/x/v2/dm/post"), &form, "https://www.bilibili.com/")?;
        if v["code"].as_i64() != Some(0) {
            return Err(v["message"].as_str().unwrap_or("发送失败").to_string());
        }
        Ok(json!({"ok": true}))
    }

    pub fn replies(&self, aid: u64, pn: u32, ps: u32, sort: u32) -> Result<Value, String> {
        let url = self.api_url(&format!(
            "/x/v2/reply?type=1&oid={}&pn={}&ps={}&sort={}",
            aid,
            pn.max(1),
            ps.clamp(1, 20),
            sort
        ));
        let v = self.get_json(&url, "https://www.bilibili.com/")?;
        if v["code"].as_i64() != Some(0) {
            return Err(v["message"].as_str().unwrap_or("reply failed").to_string());
        }
        let map_reply = |r: &Value| -> Value {
            json!({
                "rpid": r["rpid"].as_u64().unwrap_or(0),
                "uname": r["member"]["uname"].as_str().unwrap_or(""),
                "avatar": normalize_https_url(r["member"]["avatar"].as_str().unwrap_or("")),
                "message": r["content"]["message"].as_str().unwrap_or(""),
                "like": r["like"].as_u64().unwrap_or(0),
                "rcount": r["rcount"].as_u64().unwrap_or(0),
                "ctime": r["ctime"].as_u64().unwrap_or(0),
                "action": r["action"].as_u64().unwrap_or(0),
            })
        };
        let list: Vec<Value> = v["data"]["replies"]
            .as_array()
            .map(|a| a.iter().map(map_reply).collect())
            .unwrap_or_default();
        Ok(json!({
            "ok": true,
            "count": v["data"]["page"]["count"].as_u64().unwrap_or(0),
            "items": list
        }))
    }

    pub fn reply_sub(&self, aid: u64, root: u64, pn: u32) -> Result<Value, String> {
        let url = self.api_url(&format!(
            "/x/v2/reply/reply?type=1&oid={}&root={}&pn={}&ps=20",
            aid, root, pn.max(1)
        ));
        let v = self.get_json(&url, "https://www.bilibili.com/")?;
        let list: Vec<Value> = v["data"]["replies"]
            .as_array()
            .map(|a| {
                a.iter()
                    .map(|r| {
                        json!({
                            "rpid": r["rpid"].as_u64().unwrap_or(0),
                            "uname": r["member"]["uname"].as_str().unwrap_or(""),
                            "message": r["content"]["message"].as_str().unwrap_or(""),
                            "like": r["like"].as_u64().unwrap_or(0),
                            "ctime": r["ctime"].as_u64().unwrap_or(0),
                        })
                    })
                    .collect()
            })
            .unwrap_or_default();
        Ok(json!({"ok": true, "items": list}))
    }

    pub fn reply_add(&self, aid: u64, msg: &str, root: u64, parent: u64) -> Result<Value, String> {
        let csrf = self.session.lock().unwrap().bili_jct.clone();
        if csrf.is_empty() {
            return Err("请先登录账号".to_string());
        }
        let mut form = format!("type=1&oid={}&message={}&csrf={}", aid, url_encode(msg), url_encode(&csrf));
        if root > 0 {
            form.push_str(&format!("&root={}&parent={}", root, if parent > 0 { parent } else { root }));
        }
        let v = self.post_form(&self.api_url("/x/v2/reply/add"), &form, "https://www.bilibili.com/")?;
        if v["code"].as_i64() != Some(0) {
            return Err(v["message"].as_str().unwrap_or("评论失败").to_string());
        }
        Ok(json!({"ok": true}))
    }

    pub fn video_like(&self, aid: u64, like: bool) -> Result<Value, String> {
        let csrf = self.session.lock().unwrap().bili_jct.clone();
        if csrf.is_empty() {
            return Err("请先登录账号".to_string());
        }
        let form = format!("aid={}&like={}&csrf={}", aid, if like { 1 } else { 2 }, url_encode(&csrf));
        let v = self.post_form(&self.api_url("/x/web-interface/archive/like"), &form, "https://www.bilibili.com/")?;
        if v["code"].as_i64() != Some(0) {
            return Err(v["message"].as_str().unwrap_or("操作失败").to_string());
        }
        Ok(json!({"ok": true}))
    }

    pub fn video_coin(&self, aid: u64, num: u32) -> Result<Value, String> {
        let csrf = self.session.lock().unwrap().bili_jct.clone();
        if csrf.is_empty() {
            return Err("请先登录账号".to_string());
        }
        let form = format!("aid={}&multiply={}&select_like=1&csrf={}", aid, num.clamp(1, 2), url_encode(&csrf));
        let v = self.post_form(&self.api_url("/x/web-interface/coin/add"), &form, "https://www.bilibili.com/")?;
        if v["code"].as_i64() != Some(0) {
            return Err(v["message"].as_str().unwrap_or("投币失败").to_string());
        }
        Ok(json!({"ok": true}))
    }

    pub fn fav_folders(&self) -> Result<Value, String> {
        let mid = self.session.lock().unwrap().mid;
        if mid == 0 {
            return Err("请先登录账号".to_string());
        }
        let url = self.api_url(&format!("/x/v3/fav/folder/created/list-all?up_mid={}", mid));
        let v = self.get_json(&url, "https://www.bilibili.com/")?;
        if v["code"].as_i64() != Some(0) {
            return Err(v["message"].as_str().unwrap_or("获取收藏夹失败").to_string());
        }
        let items: Vec<Value> = v["data"]["list"]
            .as_array()
            .map(|a| {
                a.iter()
                    .map(|f| {
                        json!({
                            "id": f["id"].as_u64().unwrap_or(0),
                            "title": f["title"].as_str().unwrap_or(""),
                            "count": f["media_count"].as_u64().unwrap_or(0),
                        })
                    })
                    .collect()
            })
            .unwrap_or_default();
        Ok(json!({"ok": true, "items": items}))
    }

    pub fn fav_list(&self, media_id: u64, pn: u32) -> Result<Value, String> {
        let url = self.api_url(&format!(
            "/x/v3/fav/resource/list?media_id={}&pn={}&ps=20&platform=web",
            media_id, pn.max(1)
        ));
        let v = self.get_json(&url, "https://www.bilibili.com/")?;
        let items: Vec<Value> = v["data"]["medias"]
            .as_array()
            .map(|a| {
                a.iter()
                    .map(|m| {
                        json!({
                            "bvid": m["bvid"].as_str().unwrap_or(""),
                            "aid": m["id"].as_u64().unwrap_or(0),
                            "title": m["title"].as_str().unwrap_or(""),
                            "cover": normalize_https_url(m["cover"].as_str().unwrap_or("")),
                            "owner": m["upper"]["name"].as_str().unwrap_or(""),
                            "duration": m["duration"].as_u64().unwrap_or(0),
                            "view": m["cnt_info"]["play"].as_u64().unwrap_or(0),
                            "danmaku": m["cnt_info"]["danmaku"].as_u64().unwrap_or(0),
                        })
                    })
                    .collect()
            })
            .unwrap_or_default();
        Ok(json!({"ok": true, "items": items, "has_more": v["data"]["has_more"].as_bool().unwrap_or(false)}))
    }

    pub fn fav_add(&self, aid: u64, media_id: u64) -> Result<Value, String> {
        let csrf = self.session.lock().unwrap().bili_jct.clone();
        if csrf.is_empty() {
            return Err("请先登录账号".to_string());
        }
        let form = format!(
            "rid={}&type=2&add_media_ids={}&csrf={}",
            aid, media_id, url_encode(&csrf)
        );
        let v = self.post_form(&self.api_url("/x/v3/fav/resource/deal"), &form, "https://www.bilibili.com/")?;
        if v["code"].as_i64() != Some(0) {
            return Err(v["message"].as_str().unwrap_or("收藏失败").to_string());
        }
        Ok(json!({"ok": true}))
    }

    pub fn history_cloud(&self, max: u64, view_at: u64) -> Result<Value, String> {
        if !self.session.lock().unwrap().is_logged_in() {
            return Err("未登录".to_string());
        }
        let url = self.api_url(&format!(
            "/x/web-interface/history/cursor?max={}&view_at={}&business=archive&ps=20",
            max, view_at
        ));
        let v = self.get_json(&url, "https://www.bilibili.com/")?;
        if v["code"].as_i64() != Some(0) {
            return Err(v["message"].as_str().unwrap_or("获取历史失败").to_string());
        }
        let items: Vec<Value> = v["data"]["list"]
            .as_array()
            .map(|a| {
                a.iter()
                    .filter(|x| x["history"]["business"].as_str() == Some("archive"))
                    .map(|x| {
                        json!({
                            "bvid": x["history"]["bvid"].as_str().unwrap_or(""),
                            "aid": x["history"]["oid"].as_u64().unwrap_or(0),
                            "cid": x["history"]["cid"].as_u64().unwrap_or(0),
                            "part": x["history"]["page"].as_u64().unwrap_or(1),
                            "part_title": x["history"]["part"].as_str().unwrap_or(""),
                            "title": x["title"].as_str().unwrap_or(""),
                            "cover": normalize_https_url(x["cover"].as_str().unwrap_or("")),
                            "owner": x["author_name"].as_str().unwrap_or(""),
                            "duration": x["duration"].as_u64().unwrap_or(0),
                            "progress_sec": x["progress"].as_i64().unwrap_or(0).max(0) as u64,
                            "updated_at": x["view_at"].as_u64().unwrap_or(0),
                        })
                    })
                    .collect()
            })
            .unwrap_or_default();
        Ok(json!({
            "ok": true,
            "items": items,
            "cursor": v["data"]["cursor"],
        }))
    }

    pub fn history_report(&self, aid: u64, cid: u64, progress_sec: u64) -> Result<Value, String> {
        let csrf = self.session.lock().unwrap().bili_jct.clone();
        if csrf.is_empty() || aid == 0 || cid == 0 {
            return Ok(json!({"ok": false, "skipped": true}));
        }
        let form = format!(
            "aid={}&cid={}&progress={}&platform=ios&csrf={}",
            aid, cid, progress_sec, url_encode(&csrf)
        );
        let v = self.post_form(&self.api_url("/x/v2/history/report"), &form, "https://www.bilibili.com/")?;
        Ok(json!({"ok": v["code"].as_i64() == Some(0), "code": v["code"]}))
    }

    pub fn user_videos(&self, mid: u64, pn: u32) -> Result<Value, String> {
        let params = vec![
            ("mid", mid.to_string()),
            ("ps", "20".to_string()),
            ("pn", pn.max(1).to_string()),
            ("order", "pubdate".to_string()),
        ];
        let signed = self.wbi_sign(params)?;
        let url = self.api_url(&format!("/x/space/wbi/arc/search?{}", signed));
        let v = self.get_json(&url, &format!("https://space.bilibili.com/{}", mid))?;
        if v["code"].as_i64() != Some(0) {
            return Err(v["message"].as_str().unwrap_or("获取UP投稿失败").to_string());
        }
        let items: Vec<Value> = v["data"]["list"]["vlist"]
            .as_array()
            .map(|a| a.iter().map(Self::normalize_video_card).collect())
            .unwrap_or_default();
        Ok(json!({"ok": true, "items": items}))
    }
}

pub enum PlayResolved {
    Mp4 {
        url: String,
        referer: String,
        duration: f64,
        requested_qn: u64,
        actual_qn: u64,
        avail_qns: Vec<u64>,
    },
    Dash {
        video_url: String,
        audio_url: String,
        v_init_range: String,
        v_index_range: String,
        a_init_range: String,
        a_index_range: String,
        referer: String,
        duration: f64,
        requested_qn: u64,
        actual_qn: u64,
        avail_qns: Vec<u64>,
    },
}

fn parse_byte_range(s: &str) -> Result<(u64, u64), String> {
    let mut parts = s.split('-');
    let a = parts.next().and_then(|x| x.parse::<u64>().ok()).ok_or("bad range start")?;
    let b = parts.next().and_then(|x| x.parse::<u64>().ok()).ok_or("bad range end")?;
    Ok((a, b))
}
