**中文** · [English](README_EN.md)

# SkeuoBili（哔哩经典）

面向越狱 **iOS 6（ARMv7 / A5，512MB RAM）** 的原生拟物风哔哩哔哩第三方客户端，支持 **iPhone 与 iPad Universal 自动排版**。

> 采用 **Obj-C UIKit 原生拟物前台 + 纯 Rust 核心（零 C TLS 依赖）**，完全运行于 iOS 6 本机，无需任何外部中转服务器。已在 **iPad mini 1（A1432，`iPad2,5`，iOS `6.1.3`）** 真机实测通过。

---

## 核心特性

- **纯 Rust TLS 1.2/1.3 & 零中转直连**
  - 基于 `rustls` + `rustls-rustcrypto` + `webpki-roots`（零 OpenSSL / `ring` / `aws-lc-rs` 依赖），彻底绕开 iOS 6 老旧根证书与 TLS 限制。
  - 核心二进制仅 **~1.3 MB**，随 App 按需启停（`--watch-parent`），退出不占后台内存。
- **最高 1080P 视频播放（硬解）**
  - **DASH H.264 + AAC → 本机实时 MPEG-TS HLS**（严格 90kHz 音频窗口裁剪，解决 B 站 DASH 音视频分片漂移导致的音频回环/闪回/不同步）。
  - 兼容 MP4 单流模式；默认点进视频页**顶部直接内嵌 16:9 自动播放**，切分 P 原地无缝切换，横屏旋转/点击全屏复用同一个 `AVPlayer`。
- **60fps GPU 硬件合成弹幕**
  - 基于 `CABasicAnimation` + `CAMediaTiming` 精确锚定公式，A5 GPU 原生 60Hz 线性插值渲染。
  - 暂停、恢复、0.75x–2.0x 及长按临时/锁定 2.0x 倍速下均流畅同步加速不冻屏。
  - 内置半透明拟物「弹幕设置」实时面板：开关、**字号（14–32 pt）**、不透明度（30%–100%）、同屏行数（2–10 行）；支持发送弹幕。
- **手势与快捷控制**
  - 左右两侧长按 **临时 2.0x**，按住**上滑到顶松手锁定 2.0x**（再次同样操作解除锁定恢复原倍速）。
  - 左侧上下滑调**亮度**、右侧上下滑调**音量**、横向拖动调**进度**（带拟物进度条胶囊提示），双击暂停/播放。
- **离线缓存（分 P 多选 + 断点续传）**
  - 支持单 P 与分 P 批量多选（全选 / 反选 / 仅未缓存 / 选择清晰度）。
  - HTTP `Range` 断点续传，DASH 音视频下载完自动**流式封装为标准 MP4**（峰值内存 < 1MB），同时缓存封面与 XML 弹幕，断网也可带弹幕观看。
  - 展示已占空间、剩余空间及低空间预警；支持单集/整部删除与清空封面缓存。
- **登录、收藏、评论与历史双向同步**
  - Rust 端直接生成二维码矩阵，**扫码登录** + **手动导入 Cookie** 兜底。
  - 本地精确记录观看进度（重开自动续播），登录后自动与 B 站云端历史双向同步；提供无痕播放模式，退出登录同步清除本地历史。
  - 推荐（WBI 签名）/ 热门 / 分区、关键词搜索与 BV/AV 直达（20 条历史）、收藏夹、点赞/投币/收藏、评论与楼中楼回复。
- **iOS 6 拟物风 & 低内存/流畅度优化**
  - 使用清晰耐看的 `STHeitiSC-Medium` / `STHeitiSC-Light`，支持 **界面字体大小实时调节（90%–140%，iPad 默认 115%）**，行高自动适配。
  - 移除卡片离屏 `shouldRasterize + shadowOpacity`，旋转屏幕丝滑不掉帧。
  - **隐藏高级选项**：在「设置」中连续点击版本号行 **5 次**，可显隐「自定义 API 根地址」（默认隐藏、默认留空）。

---

## 安装方式（越狱 iOS 6）

1. 从 [Releases](https://github.com/reimurin/SkeuoBili/releases) 下载最新 `.deb` 安装包（如 `com.skeuobili.app_0.2.6_iphoneos-arm.deb`）。
2. 通过 SSH 或 Filza / iFile 传入设备并安装：
   ```sh
   dpkg -i com.skeuobili.app_0.2.6_iphoneos-arm.deb
   su mobile -c uicache
   ```
3. 桌面出现「哔哩经典」图标后即可打开使用（无需配置任何后台守护进程）。

> **兼容提示**：部分 B 站 1080P 视频采用 `H.264 High@L5.1`，A5（iPad mini 1 / iPhone 4S）硬件解码标称最高 `L4.1`。如遇个别 1080P 视频黑屏或卡顿，可在播放器右下角切至 `720P` 或在设置中切换为 `MP4 单流`。

---

## 从源码构建（Ubuntu 22.04 + Theos + `iPhoneOS9.3.sdk`）

核心与前端沿用纯 Rust + Linux `clang` 交叉编译方案：

- **Rust 核心**：`core/targets/armv7-apple-ios6.json`（禁用 `armv7s` 专属指令、`has-thread-local: false`）+ `core/shim/ios6_compat.c` 补齐 `clock_gettime` / `getentropy` / `CCRandomGenerateBytes`，链接后将 Mach-O `cpusubtype` 改回 `9` (`armv7`) 并 `ldid -S` 签名。
- **Obj-C UIKit**：`app/Makefile`（`-fobjc-arc` 仅置于 `CFLAGS`，禁用 `NSLayoutConstraint` / `NSMutableURLRequest` / `CGContextResetClip` 等 iOS 7+ 符号）。
- **打包**：`dpkg-deb -b -Zgzip stage out.deb`。

---

## 目录结构

```text
SkeuoBili/
├── core/                      # 纯 Rust 核心（TLS 1.2/1.3、B 站 API、DASH→HLS/MP4、缓存、历史、本地 HTTP）
│   ├── shim/ios6_compat.c
│   ├── targets/armv7-apple-ios6.json
│   └── src/
├── app/                       # Obj-C UIKit 拟物风 Universal 前台（iPhone + iPad）
│   ├── Theme/                 # 拟物视觉与可缩放字体
│   ├── Services/              # POSIX Socket 本地客户端、低内存图片缓存、设置
│   ├── Views/                 # 卡片 Cell、60fps GPU 弹幕引擎、QR 绘制视图
│   ├── Controllers/           # 首页、搜索、内嵌播放详情、分 P 缓存选择、缓存管理、历史、登录、我的、设置
│   └── Resources/             # @1x/@2x 图标、导航栏与启动图
├── package/DEBIAN/            # .deb 控制与安装脚本
└── scripts/                   # 图标与资源生成脚本
```

---

## 免责声明

- 本项目为非官方第三方客户端，与哔哩哔哩（上海宽娱数码科技有限公司）无任何隶属关系。
- 仅调用公开 Web API，不内置任何个人账号凭证或中转服务。请遵守平台条款与当地法律法规，勿用于商业用途或绕过付费限制。

---

## 许可证

本项目采用 **MIT + NO CLAUDE License (`MITNC-1.0`)**，全文见 [LICENSE](LICENSE)。

- `SPDX-License-Identifier: LicenseRef-MITNC-1.0`
- 本协议为 **Source-Available**（非 OSI 定义的严格开源）：除第 2 条明确排除的 Anthropic/Claude 相关主体与用途外，其余个人与组织可按 MIT 条款自由使用、修改与分发。
