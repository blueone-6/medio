<div align="center">

# Medio

**跨平台自托管 Emby / Jellyfin 影院级客户端**

Windows Desktop · Android Phone · Android TV

[![CI](https://github.com/blueone-6/medio/actions/workflows/ci.yml/badge.svg)](https://github.com/blueone-6/medio/actions/workflows/ci.yml)
[![Release](https://github.com/blueone-6/medio/actions/workflows/release.yml/badge.svg)](https://github.com/blueone-6/medio/actions/workflows/release.yml)
[![Latest Release](https://img.shields.io/github/v/release/blueone-6/medio?label=release)](https://github.com/blueone-6/medio/releases)
[![Telegram](https://img.shields.io/badge/Telegram-@medio__player-26A5E4?logo=telegram&logoColor=white)](https://t.me/medio_player)
[![License](https://img.shields.io/github/license/blueone-6/medio)](LICENSE)

[核心特性](#核心特性) · [平台支持](#平台支持) · [下载安装](#下载与安装) · [操作指南](#快捷操作) · [安全与隐私](#安全与隐私) · [更新与反馈](#更新与反馈) · [本地构建](#从源码构建)

</div>

---

**Medio Community** 是一款面向自托管媒体库爱好者的开源客户端，支持连接你自己的 Emby / Jellyfin 服务器。它在统一的视觉体系下，针对 **Windows 桌面鼠标**、**Android 手机触控** 与 **Android TV 客厅遥控器** 分别重构了导航与播放交互，致力于提供纯净、安静、可靠的私人影院观影体验。

## 核心特性

### 沉浸式界面与多主题系统
- **三端原生交互**：桌面端采用侧边导航与五列宽屏网格；手机端适配单手操作与底部导航；Android TV 针对 10 英尺客厅视距放大字号，提供完整 D-Pad 焦点系统与焦点驱动的氛围背景墙。
- **8 套策展主题**：内置 4 套浅色（暖阳米白、晴空浅白、青岚松绿、浅樱奶白）与 4 套深色（黑曜影院金、纯黑 OLED、午夜石板、复古意式浓缩），支持跟随系统日/夜自动切换，全主题通过 WCAG 2.1 AA 对比度校验。
- **播放暗场锁定**：无论界面处于浅色还是深色主题，视频播放页与控制浮层均保持暗场影院基底，避免界面反光干扰画面色彩。
- **完整片库浏览**：支持继续观看、最近更新、统一影视分类筛选、合集（BoxSet）、演职员人物作品集，以及收藏与已看状态同步。

### 影院级播放体验
- **分平台最佳播放引擎**：Windows 桌面端基于 `libmpv` 支持杜比视界色调映射与多声道音频源码直通（Atmos / DTS:X）；Android 手机与 TV 端基于 AndroidX Media3 ExoPlayer，并内置 arm64 FFmpeg 音频扩展本地软解 AC3 / EAC3 / DTS / TrueHD。
- **章节与跳过记忆**：进度条展示章节刻度与片头/片尾高亮区间，支持悬停或拖动预览章节；支持读取服务端片头/片尾标记并按剧集记忆跳过配置，片尾自动浮现下一集衔接卡。
- **弹幕与字幕精调**：集成弹弹play 弹幕自动匹配与手动检索，支持透明度、速度、字号与显示区域调节；提供所见即所得字幕样式编辑器，以及收纳在音轨/字幕面板内的 ±0.1s / ±0.5s 偏移步进器（音画同步按片源独立记忆）。
- **多任务播放**：Windows 支持置顶无边框迷你小窗；Android 手机支持原生画中画（PiP）与后台自动进入。

### 多端联动与网络韧性
- **手机投屏与远程遥控**：通过 Emby Session 将影片一键投送至正在运行的电视/桌面端，并在手机端直接控制播放、拖动进度与调节音量。
- **局域网 / 公网自动选路**：同时配置内网直连地址与公网访问地址后，应用在启动及切回前台时自动探测并优先走局域网直连，离家后无感回退公网。
- **直链播放与本地缓存**：针对 302 重定向与网盘直链场景内置本地传输中继、分段预取、可配置磁盘块缓存，以及断流检测与自动续播恢复机制。

## 平台支持

| 平台 | 系统要求 | 播放引擎 | 特性亮点 | 状态 |
| :--- | :--- | :--- | :--- | :---: |
| **Windows Desktop** | Windows 10 / 11 (x64) | `media_kit` (`libmpv`) | 杜比视界 · 音频源码直通 · 置顶迷你小窗 · 键盘快捷键 | ✅ |
| **Android Phone** | Android 6.0+ (API 23+) | Media3 ExoPlayer | 本地 AC3/EAC3/DTS/TrueHD 软解 · 画中画 · 分区手势 · 投屏遥控 | ✅ |
| **Android TV** | Android TV 6.0+ | Media3 ExoPlayer | Leanback 主屏入口 · 全程 D-Pad 导航 · 10ft OSD · 氛围背景墙 | ✅ |

## 下载与安装

前往 [Releases](https://github.com/blueone-6/medio/releases) 页面获取最新预编译安装包：

| 平台 | 安装包文件 | 安装方式 |
| :--- | :--- | :--- |
| **Windows (x64)** | `medio-community-<version>-windows-x64.zip` | 免安装绿色版，解压后直接运行 `medio.exe` |
| **Android 手机** | `medio-community-<version>-android.apk` | 直接安装 APK；覆盖升级可保留服务器与偏好配置 |
| **Android TV** | `medio-community-<version>-android.apk` | 通过 U 盘或 `adb install -r` 安装，自动出现在 Leanback 应用列表 |

> **升级提示**：Android 端升级时请直接覆盖安装（或使用 `adb install -r`），切勿先卸载旧版，以免清除已登录的服务器会话与本地设置。

## 快捷操作

<details>
<summary><strong>查看桌面快捷键、手机手势与 TV 遥控器操作</strong></summary>

#### Windows 桌面端
- **全局导航**：`Ctrl+F` 打开搜索 · `Ctrl+,` 打开设置 · `F5` 刷新首页
- **播放控制**：`Space` 播放/暂停 · `←` / `→` 快退/快进 · `↑` / `↓` 音量调节 · `F` 全屏切换 · `Esc` 退出全屏

#### Android 手机端
- **三分区双击**：双击左侧快退 10 秒 · 双击中部播放/暂停 · 双击右侧快进 10 秒
- **长按手势**：长按右半屏 2 倍速播放（松手恢复原速）· 长按左半屏加速快退
- **滑动调节**：上下滑动调节亮度与音量 · 横向拖动进度条精准定位

#### Android TV 端
- **方向键**：短按 `←` / `→` 快退/快进 · 长按 `←` / `→` 变速预览跳转（松手提交）
- **确定 / 返回**：`OK` 唤出控制栏或确认操作 · `Back` 逐级收起面板与退出播放

</details>

## 安全与隐私

- **系统级凭据加密**：Emby 访问令牌、API Key、自签证书指纹与弹幕密钥通过 **Android KeyStore（AES-256-GCM）** 与 **Windows DPAPI** 原生加密存储，旧版明文配置会在升级后自动无感迁移。
- **自签 HTTPS 证书指纹固定（TOFU）**：支持连接纯 IP 或内网自签 HTTPS 的 Emby 服务器；首次连接弹窗核对 SHA-256 证书指纹后加密固定，仅放行匹配主机与指纹，证书变更时主动拦截告警。
- **日志脱敏保护**：应用内诊断日志与崩溃报告自动脱敏 URL Token、认证请求头、Cookie，导出分享时自动屏蔽公网 IPv4 地址。
- **本地会话防护**：Android 端默认关闭系统自动云备份（`allowBackup="false"`），避免会话与配置意外同步至第三方云端。
- **零遥测与纯直连**：不内置广告、不收集使用统计、不经由任何第三方中转服务器；客户端仅与你配置的自托管媒体服务及可选弹幕接口通信。

## 从源码构建

### 环境要求
- Flutter SDK（项目通过 [FVM](https://fvm.app) 锁定版本，参见 `.fvmrc`）
- Windows 构建：Visual Studio（含「使用 C++ 的桌面开发」工作负载）
- Android 构建：JDK 17 与 Android SDK

### 快速开始

```bash
# 1. 克隆仓库
git clone https://github.com/blueone-6/medio.git
cd medio

# 2. 获取依赖（若使用 FVM，在 flutter 前加上 fvm）
flutter pub get

# 3. 本地运行
flutter run -d windows
flutter run -d android

# 4. 构建发行包
flutter build windows --release
flutter build apk --release

# 5. 运行静态分析与单元测试
flutter analyze --fatal-infos
flutter test --exclude-tags integration
```

<details>
<summary><strong>进阶构建选项（本机代理 / Windows libmpv 离线拉取 / FFmpeg 音频扩展重建）</strong></summary>

- **Android 本机代理**：如需通过代理访问 Gradle / pub 官方源，复制 `android/gradle-proxy.properties.example` 为 `android/gradle-proxy.properties`（已被 `.gitignore` 忽略），或运行 `.\tool\setup_android_dev.ps1`。
- **Windows `libmpv` 预下载**：正常环境下 CMake 会自动下载 `libmpv`；若使用 CMake 4.x (VS 2026+) 遇到 `.7z` 解压异常，可运行 `.\tool\download_media_kit_windows_libs.ps1`。
- **重建 Android FFmpeg 音频解码库**：Android 端仅内置最小化 LGPL 音频解码扩展 `libffmpegJNI.so`（`arm64-v8a`），如需从源码自行编译，请参见 `tool/build_ffmpeg_decoder.ps1` 与 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

</details>

## 技术栈

Flutter · Riverpod · go_router · Dio · media_kit (`libmpv`) · AndroidX Media3 (ExoPlayer) · Material 3

## 更新与反馈

- **Telegram 频道**：[@medio_player](https://t.me/medio_player)（新版本发布与更新动态）
- **问题反馈与建议**：[GitHub Issues](https://github.com/blueone-6/medio/issues)

## 文档与合规

- **更新日志**：[CHANGELOG.md](CHANGELOG.md)
- **贡献指南**：[CONTRIBUTING.md](CONTRIBUTING.md) · [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md)
- **安全策略**：[SECURITY.md](SECURITY.md)
- **免责声明**：Medio Community 为独立开发的客户端软件，不提供任何媒体内容、服务器、账号或第三方服务，详见 [DISCLAIMER.md](DISCLAIMER.md)。
- **第三方许可**：内置第三方组件及开源许可证详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

## License

本项目采用 [GPL-3.0-or-later](LICENSE) 开源协议发布。
