[中文](README.md) · **English**

# SkeuoBili

A native skeuomorphic third-party Bilibili client for jailbroken **iOS 6 (ARMv7 / A5, 512MB RAM)** with **Universal iPhone & iPad adaptive layout**.

> Built with **Objective-C UIKit (authentic iOS 6 skeuomorphism) + pure-Rust core (zero C TLS dependencies)**. Runs 100% standalone on-device with no external relay server. Verified on real **iPad mini 1 (A1432, `iPad2,5`, iOS `6.1.3`)**.

---

## Features

- **Pure-Rust TLS 1.2/1.3 & Standalone On-Device Core**
  - Powered by `rustls` + `rustls-rustcrypto` + `webpki-roots` (no OpenSSL / `ring` / `aws-lc-rs`), bypassing iOS 6's expired root CAs and TLS limits.
  - Core binary is **~1.3 MB**, spawned on demand with `--watch-parent` so zero RAM is wasted in the background.
- **Up to 1080P Hardware-Decoded Playback**
  - On-the-fly **DASH H.264 + AAC → MPEG-TS HLS** muxer with strict 90kHz audio window clipping (eliminates audio looping/echo/desync caused by drifting DASH `sidx` boundaries).
  - MP4 single-stream fallback mode included.
  - True Bilibili-style **inline 16:9 auto-play player** at the top of the video detail page; switch multi-P episodes in place and expand to fullscreen or rotate seamlessly using the same `AVPlayer`.
- **60fps GPU-Accelerated Danmaku**
  - Driven by `CABasicAnimation` + exact `CAMediaTiming` anchoring so A5 GPU composites at silky 60Hz even during pause/resume and speed changes (`0.75x–2.0x` + hold-side 2.0x).
  - Live translucent skeuomorphic settings panel: toggle, **font size (14–32 pt)**, opacity (30%–100%), max lines (2–10); supports sending danmaku.
- **Tactile Playback Gestures**
  - Hold left/right edge for **temporary 2.0x**, slide up to the top and release to **lock/unlock 2.0x**.
  - Left vertical pan: **brightness**; right vertical pan: **volume**; horizontal pan: **seek** — all with tactile progress pill HUD. Double-tap to play/pause.
- **Offline Multi-P Cache (Resumable)**
  - Batch multi-select episodes (Select All / Invert / Uncached Only / Quality picker).
  - HTTP `Range` resumable downloads with streaming **DASH → progressive MP4** remuxing (< 1MB peak RAM), bundling cover art and XML danmaku for full offline viewing with danmaku.
  - Storage breakdown, low-space warning, delete single episode or whole video, clear cover cache.
- **QR Login, Favorites, Comments & Cloud History Sync**
  - Pure-Rust QR matrix generation + manual Cookie import fallback.
  - Exact local playback resume + bidirectional Bilibili cloud history sync; incognito mode; local history cleared on logout.
  - WBI-signed Recommend / Popular / Categories, search with BV/AV direct jump (20 history items), favorites, like/coin/fav, comments & sub-replies.
- **iOS 6 Typography, Smooth Rotation & Low-Memory Safety**
  - Crisp `STHeitiSC-Medium` / `STHeitiSC-Light` typography with live **UI font scale (`90%–140%`, default `115%` on iPad)**.
  - No offscreen `shouldRasterize + shadowOpacity` on list cards, keeping scrolling and rotation silky smooth on A5.
  - **Hidden Advanced Setting**: tap the version row in Settings **5 times** to show/hide **Custom API Base URL** (hidden and empty by default).

---

## Installation (Jailbroken iOS 6)

1. Download the latest `.deb` from [Releases](https://github.com/reimurin/SkeuoBili/releases) (e.g. `com.skeuobili.app_0.2.6_iphoneos-arm.deb`).
2. Copy to your device and install:
   ```sh
   dpkg -i com.skeuobili.app_0.2.6_iphoneos-arm.deb
   su mobile -c uicache
   ```
3. Launch **哔哩经典** (`SkeuoBili`) from the home screen.

> **Hardware note**: Some Bilibili 1080P streams use `H.264 High@L5.1`, while A5 hardware decoding is rated for `L4.1`. If an individual 1080P video stutters or shows black video, switch to `720P` or enable `MP4` single-stream mode in Settings.

---

## Disclaimer

- Unofficial third-party client, not affiliated with Bilibili.
- Uses public web APIs only and bundles no personal credentials or relay servers. Please respect platform terms and local laws.

---

## License

Licensed under the **MIT + NO CLAUDE License (`MITNC-1.0`)**. See [LICENSE](LICENSE) for full terms.

- `SPDX-License-Identifier: LicenseRef-MITNC-1.0`
- **Source-Available** (not strictly OSI-approved open source): grants standard MIT permissions to all parties except Excluded Parties (Anthropic/Claude and its affiliates) as defined in Section 2.
