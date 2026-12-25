use std::fs::{self, OpenOptions};
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

use crate::bili::{BiliClient, PlayResolved};
use crate::dash;
use crate::http_client;
use crate::util::{atomic_write_file, dir_size_bytes, free_disk_bytes, unix_now};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CacheTask {
    pub id: String,
    pub bvid: String,
    pub aid: u64,
    pub cid: u64,
    pub part: u32,
    pub part_title: String,
    pub title: String,
    pub owner: String,
    pub cover: String,
    pub duration: u64,
    pub requested_qn: u64,
    pub actual_qn: u64,
    pub actual_label: String,
    pub status: String, // queued | downloading | muxing | paused | done | failed
    pub downloaded_bytes: u64,
    pub total_bytes: u64,
    pub speed_bps: u64,
    pub error: String,
    pub created_at: u64,
    pub file_size: u64,
    pub has_danmaku: bool,
}

#[derive(Debug, Deserialize)]
pub struct EnqueueRequest {
    pub bvid: String,
    pub aid: u64,
    pub cid: u64,
    pub part: u32,
    pub part_title: String,
    pub title: String,
    pub owner: String,
    pub cover: String,
    pub duration: u64,
    pub qn: u64,
}

pub struct CacheManager {
    pub media_dir: PathBuf,
    pub covers_dir: PathBuf,
    index_path: PathBuf,
    pub tasks: Arc<Mutex<Vec<CacheTask>>>,
    worker_running: AtomicBool,
    cancel_flag: Arc<Mutex<Option<String>>>, // task id requested to pause/cancel
}

impl CacheManager {
    pub fn new(cache_root: &PathBuf) -> Self {
        let media_dir = cache_root.join("media");
        let covers_dir = cache_root.join("covers");
        let _ = fs::create_dir_all(&media_dir);
        let _ = fs::create_dir_all(&covers_dir);
        let index_path = cache_root.join("index.json");
        let mut tasks: Vec<CacheTask> = fs::read_to_string(&index_path)
            .ok()
            .and_then(|s| serde_json::from_str(&s).ok())
            .unwrap_or_default();
        // Reset interrupted downloads to paused so user can resume cleanly
        for t in &mut tasks {
            if t.status == "downloading" || t.status == "muxing" || t.status == "queued" {
                t.status = "paused".to_string();
                t.speed_bps = 0;
            }
        }
        Self {
            media_dir,
            covers_dir,
            index_path,
            tasks: Arc::new(Mutex::new(tasks)),
            worker_running: AtomicBool::new(false),
            cancel_flag: Arc::new(Mutex::new(None)),
        }
    }

    pub fn task_id_for(bvid: &str, cid: u64) -> String {
        format!("{}_{}", bvid, cid)
    }

    pub fn task_dir(&self, id: &str) -> PathBuf {
        self.media_dir.join(id)
    }

    pub fn video_path(&self, id: &str) -> PathBuf {
        self.task_dir(id).join("video.mp4")
    }

    pub fn danmaku_path(&self, id: &str) -> PathBuf {
        self.task_dir(id).join("danmaku.xml")
    }

    pub fn cover_path(&self, id: &str) -> PathBuf {
        self.task_dir(id).join("cover.jpg")
    }

    fn save(&self) {
        let data = {
            let g = self.tasks.lock().unwrap();
            serde_json::to_vec(&*g).ok()
        };
        if let Some(b) = data {
            let _ = atomic_write_file(&self.index_path, &b);
        }
    }

    pub fn list_json(&self) -> Value {
        let tasks = self.tasks.lock().unwrap().clone();
        let media_bytes = dir_size_bytes(&self.media_dir);
        let covers_bytes = dir_size_bytes(&self.covers_dir);
        let free_bytes = free_disk_bytes(&self.media_dir);
        json!({
            "ok": true,
            "tasks": tasks,
            "media_bytes": media_bytes,
            "covers_bytes": covers_bytes,
            "free_bytes": free_bytes,
            "low_space": free_bytes > 0 && free_bytes < 512 * 1024 * 1024,
        })
    }

    pub fn cached_cids_for(&self, bvid: &str) -> Vec<Value> {
        let g = self.tasks.lock().unwrap();
        g.iter()
            .filter(|t| t.bvid == bvid)
            .map(|t| json!({"cid": t.cid, "status": t.status, "id": t.id}))
            .collect()
    }

    pub fn enqueue_batch(self: &Arc<Self>, bili: Arc<BiliClient>, reqs: Vec<EnqueueRequest>) -> Value {
        let mut added = 0u32;
        {
            let mut g = self.tasks.lock().unwrap();
            for r in reqs {
                let id = Self::task_id_for(&r.bvid, r.cid);
                if let Some(existing) = g.iter_mut().find(|t| t.id == id) {
                    if existing.status == "paused" || existing.status == "failed" {
                        existing.status = "queued".to_string();
                        existing.error.clear();
                        added += 1;
                    }
                    continue;
                }
                g.insert(
                    0,
                    CacheTask {
                        id,
                        bvid: r.bvid,
                        aid: r.aid,
                        cid: r.cid,
                        part: r.part.max(1),
                        part_title: r.part_title,
                        title: r.title,
                        owner: r.owner,
                        cover: r.cover,
                        duration: r.duration,
                        requested_qn: if r.qn == 0 { 80 } else { r.qn },
                        actual_qn: 0,
                        actual_label: String::new(),
                        status: "queued".to_string(),
                        downloaded_bytes: 0,
                        total_bytes: 0,
                        speed_bps: 0,
                        error: String::new(),
                        created_at: unix_now(),
                        file_size: 0,
                        has_danmaku: false,
                    },
                );
                added += 1;
            }
        }
        self.save();
        self.spawn_worker(bili);
        json!({"ok": true, "added": added})
    }

    pub fn pause(&self, id: &str) -> Value {
        {
            let mut g = self.tasks.lock().unwrap();
            if let Some(t) = g.iter_mut().find(|t| t.id == id) {
                if t.status == "queued" || t.status == "downloading" {
                    t.status = "paused".to_string();
                    t.speed_bps = 0;
                    *self.cancel_flag.lock().unwrap() = Some(id.to_string());
                }
            }
        }
        self.save();
        json!({"ok": true})
    }

    pub fn resume(self: &Arc<Self>, bili: Arc<BiliClient>, id: &str) -> Value {
        {
            let mut g = self.tasks.lock().unwrap();
            if let Some(t) = g.iter_mut().find(|t| t.id == id) {
                if t.status == "paused" || t.status == "failed" {
                    t.status = "queued".to_string();
                    t.error.clear();
                }
            }
        }
        self.save();
        self.spawn_worker(bili);
        json!({"ok": true})
    }

    pub fn delete(&self, id: &str) -> Value {
        {
            let mut g = self.tasks.lock().unwrap();
            if let Some(t) = g.iter().find(|t| t.id == id) {
                if t.status == "downloading" {
                    *self.cancel_flag.lock().unwrap() = Some(id.to_string());
                }
            }
            g.retain(|t| t.id != id);
        }
        let _ = fs::remove_dir_all(self.task_dir(id));
        self.save();
        json!({"ok": true})
    }

    pub fn delete_by_bvid(&self, bvid: &str) -> Value {
        let ids: Vec<String> = {
            let mut g = self.tasks.lock().unwrap();
            let list: Vec<String> = g.iter().filter(|t| t.bvid == bvid).map(|t| t.id.clone()).collect();
            for id in &list {
                if g.iter().any(|t| &t.id == id && t.status == "downloading") {
                    *self.cancel_flag.lock().unwrap() = Some(id.clone());
                }
            }
            g.retain(|t| t.bvid != bvid);
            list
        };
        for id in ids {
            let _ = fs::remove_dir_all(self.task_dir(&id));
        }
        self.save();
        json!({"ok": true})
    }

    pub fn clear_covers(&self) -> Value {
        if let Ok(rd) = fs::read_dir(&self.covers_dir) {
            for e in rd.flatten() {
                let _ = fs::remove_file(e.path());
            }
        }
        json!({"ok": true, "covers_bytes": dir_size_bytes(&self.covers_dir)})
    }

    fn is_cancelled(&self, id: &str) -> bool {
        let g = self.cancel_flag.lock().unwrap();
        g.as_deref() == Some(id)
    }

    fn clear_cancelled(&self, id: &str) {
        let mut g = self.cancel_flag.lock().unwrap();
        if g.as_deref() == Some(id) {
            *g = None;
        }
    }

    fn spawn_worker(self: &Arc<Self>, bili: Arc<BiliClient>) {
        if self.worker_running.swap(true, Ordering::SeqCst) {
            return;
        }
        let mgr = Arc::clone(self);
        let _ = thread::Builder::new()
            .stack_size(512 * 1024)
            .spawn(move || {
                loop {
                    let next_task = {
                        let mut g = mgr.tasks.lock().unwrap();
                        if let Some(t) = g.iter_mut().find(|x| x.status == "queued") {
                            t.status = "downloading".to_string();
                            t.error.clear();
                            Some(t.clone())
                        } else {
                            None
                        }
                    };
                    let Some(task) = next_task else {
                        mgr.worker_running.store(false, Ordering::SeqCst);
                        // Double-check race
                        let has_more = mgr.tasks.lock().unwrap().iter().any(|x| x.status == "queued");
                        if has_more && !mgr.worker_running.swap(true, Ordering::SeqCst) {
                            continue;
                        }
                        break;
                    };
                    mgr.save();
                    let res = mgr.run_single_task(&bili, &task);
                    mgr.clear_cancelled(&task.id);
                    {
                        let mut g = mgr.tasks.lock().unwrap();
                        if let Some(t) = g.iter_mut().find(|x| x.id == task.id) {
                            t.speed_bps = 0;
                            match res {
                                Ok(()) => {
                                    t.status = "done".to_string();
                                    let sz = mgr.video_path(&task.id).metadata().map(|m| m.len()).unwrap_or(0);
                                    t.file_size = sz;
                                    t.downloaded_bytes = sz;
                                    t.total_bytes = sz;
                                    t.has_danmaku = mgr.danmaku_path(&task.id).exists();
                                }
                                Err(e) if e == "__PAUSED__" => {
                                    t.status = "paused".to_string();
                                }
                                Err(e) => {
                                    t.status = "failed".to_string();
                                    t.error = e;
                                }
                            }
                        }
                    }
                    mgr.save();
                }
            });
    }

    fn download_resumable(
        &self,
        task_id: &str,
        url: &str,
        referer: &str,
        dest_part: &Path,
        base_offset: u64,
        total_hint: u64,
    ) -> Result<u64, String> {
        let existing = dest_part.metadata().map(|m| m.len()).unwrap_or(0);
        let range_hdr = format!("bytes={}-", existing);
        let headers = [
            ("Referer", referer),
            ("Range", range_hdr.as_str()),
            ("Accept-Encoding", "identity"),
        ];
        let mut hs = http_client::open_stream("GET", url, &headers, None, 25)?;
        if hs.status == 416 {
            return Ok(existing);
        }
        if hs.status != 206 && hs.status != 200 {
            return Err(format!("下载 HTTP {}", hs.status));
        }

        let (start_pos, total_len) = if hs.status == 206 {
            let content_range = hs.header("content-range").unwrap_or("");
            let parsed_total = content_range
                .rsplit('/')
                .next()
                .and_then(|s| s.parse::<u64>().ok())
                .unwrap_or(existing + hs.content_length().unwrap_or(0));
            (existing, parsed_total)
        } else {
            (0, hs.content_length().unwrap_or(0))
        };

        let mut file = if start_pos > 0 {
            OpenOptions::new().create(true).append(true).open(dest_part)
        } else {
            OpenOptions::new().create(true).write(true).truncate(true).open(dest_part)
        }
        .map_err(|e| format!("open part: {}", e))?;

        let mut written = start_pos;
        let mut buf = [0u8; 32 * 1024];
        let mut last_tick = Instant::now();
        let mut bytes_since = 0u64;

        loop {
            if self.is_cancelled(task_id) {
                return Err("__PAUSED__".to_string());
            }
            let n = hs.reader.read(&mut buf).map_err(|e| format!("read stream: {}", e))?;
            if n == 0 {
                break;
            }
            file.write_all(&buf[..n]).map_err(|e| format!("write part: {}", e))?;
            written += n as u64;
            bytes_since += n as u64;

            let elapsed = last_tick.elapsed();
            if elapsed >= Duration::from_millis(500) {
                let speed = ((bytes_since as f64) / elapsed.as_secs_f64()) as u64;
                bytes_since = 0;
                last_tick = Instant::now();
                let mut g = self.tasks.lock().unwrap();
                if let Some(t) = g.iter_mut().find(|x| x.id == task_id) {
                    t.downloaded_bytes = base_offset + written;
                    if total_hint > 0 {
                        t.total_bytes = total_hint.max(base_offset + total_len);
                    } else if total_len > 0 {
                        t.total_bytes = base_offset + total_len;
                    }
                    t.speed_bps = speed;
                }
            }
        }
        let _ = file.flush();
        Ok(written)
    }

    fn run_single_task(&self, bili: &BiliClient, task: &CacheTask) -> Result<(), String> {
        let dir = self.task_dir(&task.id);
        fs::create_dir_all(&dir).map_err(|e| e.to_string())?;

        // Check low disk space (< 128 MB free -> warn/fail safely)
        let free = free_disk_bytes(&dir);
        if free > 0 && free < 128 * 1024 * 1024 {
            return Err("设备剩余空间不足（低于 128MB）".to_string());
        }

        // Save cover + XML danmaku for offline viewing
        if !task.cover.is_empty() && !self.cover_path(&task.id).exists() {
            if let Ok(resp) = http_client::request("GET", &task.cover, &[("Referer", "https://www.bilibili.com/")], None, 4 * 1024 * 1024) {
                if resp.status == 200 && !resp.body.is_empty() {
                    let _ = atomic_write_file(&self.cover_path(&task.id), &resp.body);
                }
            }
        }
        if !self.danmaku_path(&task.id).exists() {
            if let Ok(xml) = bili.fetch_danmaku_xml(task.cid) {
                if !xml.is_empty() {
                    let _ = atomic_write_file(&self.danmaku_path(&task.id), xml.as_bytes());
                }
            }
        }

        let resolved = bili.resolve_play_sources(&task.bvid, task.cid, task.requested_qn, "auto")?;
        match resolved {
            PlayResolved::Mp4 {
                url,
                referer,
                actual_qn,
                ..
            } => {
                {
                    let mut g = self.tasks.lock().unwrap();
                    if let Some(t) = g.iter_mut().find(|x| x.id == task.id) {
                        t.actual_qn = actual_qn;
                        t.actual_label = BiliClient::quality_label(actual_qn).to_string();
                    }
                }
                let part_path = dir.join("video.mp4.part");
                self.download_resumable(&task.id, &url, &referer, &part_path, 0, 0)?;
                fs::rename(&part_path, self.video_path(&task.id)).map_err(|e| e.to_string())?;
                Ok(())
            }
            PlayResolved::Dash {
                video_url,
                audio_url,
                referer,
                actual_qn,
                ..
            } => {
                {
                    let mut g = self.tasks.lock().unwrap();
                    if let Some(t) = g.iter_mut().find(|x| x.id == task.id) {
                        t.actual_qn = actual_qn;
                        t.actual_label = BiliClient::quality_label(actual_qn).to_string();
                    }
                }
                let v_part = dir.join("video.m4s.part");
                let a_part = dir.join("audio.m4s.part");
                let v_sz = self.download_resumable(&task.id, &video_url, &referer, &v_part, 0, 0)?;
                let _a_sz = self.download_resumable(&task.id, &audio_url, &referer, &a_part, v_sz, 0)?;

                {
                    let mut g = self.tasks.lock().unwrap();
                    if let Some(t) = g.iter_mut().find(|x| x.id == task.id) {
                        t.status = "muxing".to_string();
                        t.speed_bps = 0;
                    }
                }
                self.save();

                let out_tmp = dir.join("video.mp4.tmp");
                dash::remux_dash_to_mp4(&v_part, &a_part, &out_tmp)?;
                fs::rename(&out_tmp, self.video_path(&task.id)).map_err(|e| e.to_string())?;
                let _ = fs::remove_file(&v_part);
                let _ = fs::remove_file(&a_part);
                Ok(())
            }
        }
    }
}
