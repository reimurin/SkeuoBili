use std::fs;
use std::path::PathBuf;
use std::sync::Mutex;

use serde::{Deserialize, Serialize};

use crate::util::{atomic_write_file, unix_now};

const MAX_HISTORY_ITEMS: usize = 200;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct HistoryItem {
    pub bvid: String,
    pub aid: u64,
    pub cid: u64,
    pub part: u32,
    pub part_title: String,
    pub title: String,
    pub cover: String,
    pub owner: String,
    pub duration: u64,
    pub progress_sec: u64,
    pub updated_at: u64,
}

pub struct HistoryStore {
    path: PathBuf,
    items: Mutex<Vec<HistoryItem>>,
}

impl HistoryStore {
    pub fn load(data_dir: &PathBuf) -> Self {
        let path = data_dir.join("history.json");
        let items = fs::read_to_string(&path)
            .ok()
            .and_then(|s| serde_json::from_str::<Vec<HistoryItem>>(&s).ok())
            .unwrap_or_default();
        Self {
            path,
            items: Mutex::new(items),
        }
    }

    pub fn record(&self, mut item: HistoryItem) {
        item.updated_at = unix_now();
        let mut guard = self.items.lock().unwrap();
        guard.retain(|x| !(x.bvid == item.bvid && x.cid == item.cid));
        guard.insert(0, item);
        if guard.len() > MAX_HISTORY_ITEMS {
            guard.truncate(MAX_HISTORY_ITEMS);
        }
        let _ = self.save_locked(&guard);
    }

    pub fn list(&self) -> Vec<HistoryItem> {
        self.items.lock().unwrap().clone()
    }

    pub fn progress_for(&self, bvid: &str, cid: u64) -> Option<u64> {
        let guard = self.items.lock().unwrap();
        if cid > 0 {
            if let Some(it) = guard.iter().find(|x| x.bvid == bvid && x.cid == cid) {
                return Some(it.progress_sec);
            }
        }
        guard.iter().find(|x| x.bvid == bvid).map(|x| x.progress_sec)
    }

    pub fn remove(&self, bvid: &str) {
        let mut guard = self.items.lock().unwrap();
        guard.retain(|x| x.bvid != bvid);
        let _ = self.save_locked(&guard);
    }

    pub fn clear(&self) {
        let mut guard = self.items.lock().unwrap();
        guard.clear();
        let _ = self.save_locked(&guard);
    }

    fn save_locked(&self, items: &[HistoryItem]) -> Result<(), String> {
        let data = serde_json::to_vec(items).map_err(|e| e.to_string())?;
        atomic_write_file(&self.path, &data)
    }
}
