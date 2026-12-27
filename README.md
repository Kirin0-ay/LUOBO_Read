# LUOBO Read

专为高画质阅读打造的开源 **AI 实时超分漫画阅读器**，支持 **Windows** 与 **Android**。  
内置漫画专用 2x 超分引擎，边看边超分——将低清压缩网漫实时还原为接近单行本印刷级锐度的阅读体验，同时支持局域网 / Tailscale 手机远程调用电脑显卡超分。

---

## AI 实时超分效果

阅读器会根据每一页的色彩特征自动匹配专用模型，无需手动切换或提前离线转码。

### 黑白漫画 · MangaJaNai 2x 实时超分
针对黑白日漫的网点摩尔纹、JPEG 压缩糊块与发虚墨线进行专项重建，还原干净利落的网点与线条：

![黑白漫画 2x AI 实时超分效果对比](docs/assets/upscale_bw.jpg)

### 彩色漫画 / 彩页 · IllustrationJaNai 2x 实时超分
针对全彩条漫与彩色插页优化线条锐度、色彩过渡与画面细节，消除低清缩放带来的模糊感：

![彩色漫画 2x AI 实时超分效果对比](docs/assets/upscale_color.jpg)

---

## 核心特性

### 1. 实时 2x AI 超分漫画阅读
- **黑白 / 彩页自动分流**：内置 [the-database/MangaJaNai](https://github.com/the-database/MangaJaNai) 与 IllustrationJaNai 2x 模型，阅读器自动判断页面类型并调用对应模型。
- **全显卡硬件加速**：提供 **DirectML 通用版**（支持 AMD / Intel / NVIDIA 全系显卡）与 **NVIDIA 专版**（CUDA / TensorRT 加速），内置「超分管理器」一键检测显卡、安装依赖与启停服务。
- **即开即看，零预处理**：无需把整部漫画提前离线放大，翻页预取与实时超分无缝衔接。

### 2. 电脑显卡赋能手机 · 远程超分与电脑书库
- **Android 远程超分**：Windows 端保持超分服务运行（默认端口 `8765`），Android 端即可直接享受桌面级独显的实时 2x 超分画质。
- **电脑书库直连**：Windows 端自动提供本地书库服务（默认端口 `8766`），手机无需拷入文件即可直接阅读电脑中的本地漫画。
- **局域网 / Tailscale 自动切换**：同时配置局域网与 Tailscale 地址后，在家优先走高速局域网，外出自动无缝切回远程链路。

### 3. 沉浸式阅读体验与 Liquid Glass 界面
- **全新液态玻璃视觉**：深色 / 浅色模式自适应，全界面统一半透明磨砂玻璃层次与自定义主题强调色。
- **专业漫画阅读器**：支持滚动、单页翻页、双页并排与跨页图智能拆分，支持桌面端快捷键（方向键 / `Space` 翻页、`F`/`M` 显隐工具栏、`Esc` / 鼠标侧键返回）。
- **一站式书架**：支持在线漫画、本地漫画导入与收藏管理，同时兼顾在线与本地 EPUB 轻小说阅读。

---

## 下载与安装

前往 [GitHub Releases](https://github.com/Kirin0-ay/LUOBO_Read/releases) 下载对应平台版本：

| 平台 / 版本 | 适用设备 | 说明 |
| --- | --- | --- |
| **Windows DirectML 通用版** | AMD / Intel / NVIDIA 全显卡（Win10/11 x64） | 默认推荐，开箱即用支持 DirectML 硬件超分 |
| **Windows NVIDIA 专版** | NVIDIA 独立显卡（Win10/11 x64） | 支持 CUDA / TensorRT 更高推理速度 |
| **Android APK（arm64）** | Android 手机 / 平板 | 独立阅读，或连接电脑端使用远程超分与电脑书库 |

### 快速开启实时超分
1. 在 Windows 端打开 **我的 → 超分管理器**，开启 **启用实时超分** 并点击 **启动超分服务**。
2. 直接打开任意在线或本地漫画，阅读器将自动对页面执行实时 2x 超分。
3. 如需在手机端使用，在 Android 端填入电脑的局域网 / Tailscale 地址并开启「按网络自动切换」（请确保 Windows 防火墙已放行 `8765` 与 `8766` 端口）。

---

## 从源码构建

开发环境要求：Flutter 3.44+ / Dart 3.11+（Windows 需安装 Visual Studio 2022 C++ 桌面开发工作负载与 CMake）。

```bash
flutter pub get
flutter analyze --no-pub
flutter build windows --release
flutter build apk --release --split-per-abi
```

---

## 开源许可与致谢

- **超分模型**：MangaJaNai / IllustrationJaNai 2x 模型来源于 [the-database/MangaJaNai](https://github.com/the-database/MangaJaNai)，感谢模型作者的开源贡献。
- **上游项目**：本项目基于 [Kira](https://github.com/caolib/kira)（MIT License）二次开发并深度重构，完整许可协议见 [`LICENSE`](LICENSE)。
- 问题反馈与建议请提交至 [Issues](https://github.com/Kirin0-ay/LUOBO_Read/issues)。
