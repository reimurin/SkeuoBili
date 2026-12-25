mod bili;
mod cache;
mod dash;
mod history;
mod http_client;
mod server;
mod util;

use std::fs;
use std::path::PathBuf;
use std::sync::Arc;
use std::thread;
use std::time::Duration;

use bili::BiliClient;
use cache::CacheManager;
use history::HistoryStore;
use server::AppState;

fn parse_arg(args: &[String], flag: &str) -> Option<String> {
    args.windows(2).find(|w| w[0] == flag).map(|w| w[1].clone())
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let port: u16 = parse_arg(&args, "--port")
        .and_then(|s| s.parse().ok())
        .unwrap_or(19190);
    let data_dir = PathBuf::from(
        parse_arg(&args, "--data-dir")
            .unwrap_or_else(|| "/var/mobile/Library/Preferences/SkeuoBili".to_string()),
    );
    let cache_dir = PathBuf::from(
        parse_arg(&args, "--cache-dir")
            .unwrap_or_else(|| "/var/mobile/Library/Caches/SkeuoBili".to_string()),
    );
    let watch_parent = args.iter().any(|a| a == "--watch-parent");

    let _ = fs::create_dir_all(&data_dir);
    let _ = fs::create_dir_all(&cache_dir);

    // Optional parent-pid watchdog so skeuobili-core exits cleanly when the App is killed
    #[cfg(unix)]
    if watch_parent {
        extern "C" {
            fn getppid() -> i32;
        }
        let init_ppid = unsafe { getppid() };
        let _ = thread::Builder::new().stack_size(128 * 1024).spawn(move || loop {
            thread::sleep(Duration::from_secs(2));
            let cur = unsafe { getppid() };
            if cur == 1 || cur != init_ppid {
                std::process::exit(0);
            }
        });
    }

    let bili = Arc::new(BiliClient::new(&data_dir));
    let cache = Arc::new(CacheManager::new(&cache_dir));
    let history = Arc::new(HistoryStore::load(&data_dir));

    let state = Arc::new(AppState {
        port,
        bili,
        cache,
        history,
    });

    eprintln!("[skeuobili-core] listening on 127.0.0.1:{}", port);
    if let Err(e) = server::serve(state) {
        eprintln!("[skeuobili-core] fatal: {}", e);
        std::process::exit(1);
    }
}
