<h1 align="center">LUOBO Read</h1>

<p align="center">
  <img src="assets/ic_launcher.png" width="120" alt="LUOBO Read" />
</p>

<p align="center">
  <img alt="License" src="https://img.shields.io/github/license/Kirin0-ay/LUOBO_Readzzz" />
  <img alt="Issues" src="https://img.shields.io/github/issues/Kirin0-ay/LUOBO_Readzzz" />
  <img alt="Stars" src="https://img.shields.io/github/stars/Kirin0-ay/LUOBO_Readzzz" />
  <img alt="Downloads" src="https://img.shields.io/github/downloads/Kirin0-ay/LUOBO_Readzzz/latest/total" />
</p>

LUOBO Read 是一个基于 [Kira](https://github.com/caolib/kira)（MIT）修改的开源漫画与轻小说阅读器，支持 Windows 与 Android，内置电脑书库、局域网 / Tailscale 双地址自动切换以及 AI 实时超分阅读。

- 仓库主页：<https://github.com/Kirin0-ay/LUOBO_Readzzz>
- 问题反馈：<https://github.com/Kirin0-ay/LUOBO_Readzzz/issues>
- 完整使用说明：[使用说明.md](使用说明.md)（应用内「关于 → 使用说明」也可随时查看）

## 功能特性

- **漫画与轻小说**：浏览拷贝漫画与热辣漫画，支持书架收藏、最近阅读、浏览历史、本地漫画导入与 EPUB 轻小说导入。
- **电脑书库**：Windows 端启动后自动开启书库服务（端口 `8766`），手机在同一局域网或 Tailscale 下即可阅读电脑上的本地漫画。
- **双地址自动切换**：同时配置局域网地址与远程（Tailscale）地址后，在家优先走局域网，外出自动切换到远程，已导入的漫画无需重新导入。
- **AI 实时超分**：支持 MangaJaNai / IllustrationJaNai 2x 模型（模型来源于 [the-database/MangaJaNai](https://github.com/the-database/MangaJaNai)）；提供 DirectML（AMD / Intel / NVIDIA 全显卡通用）与 NVIDIA（CUDA / TensorRT 加速）两种版本，可在超分管理器中启动、停止并自动清理当前显卡用不到的文件。
- **桌面端快捷键**：`Esc` / `Alt+←` / 鼠标侧键返回，方向键 / `Space` / `Shift+Space` / 滚轮翻页，`F` 或 `M` 开关阅读器工具栏。
- **首次启动引导**：首次打开应用会自动进入使用说明，之后可在「关于」页再次查看。

## 下载与版本选择

发布产物统一放在 GitHub Releases：<https://github.com/Kirin0-ay/LUOBO_Readzzz/releases>

| 文件 | 适用设备 | 说明 |
| --- | --- | --- |
| `LUOBO_Read-v1.0.0-windows-x64-DirectML-setup.exe` | Windows 10/11 x64（AMD / Intel / NVIDIA 通用） | 安装程序，按向导安装，可选创建桌面快捷方式 |
| `LUOBO_Read-v1.0.0-windows-x64-DirectML-portable.zip` | Windows 10/11 x64（全显卡通用） | 解压即用便携包，内含 DirectML 推理运行库与 11 个 2x 超分模型 |
| `LUOBO_Read-v1.0.0-windows-x64-NVIDIA-setup.exe` | Windows 10/11 x64 + NVIDIA 独立显卡 | NVIDIA 加速版安装程序（CUDA / TensorRT 后端） |
| `LUOBO_Read-v1.0.0-windows-x64-NVIDIA-portable.zip` | Windows 10/11 x64 + NVIDIA 独立显卡 | NVIDIA 加速版便携包 |
| `LUOBO_Read-v1.0.0-android-arm64.apk` | Android arm64 手机 / 平板 | 与 Windows 端配合使用电脑书库与远程超分 |

> 不确定显卡类型时请选择 **DirectML 通用版**。AMD、Intel 与核显设备请使用 DirectML 版；NVIDIA 独立显卡可使用 NVIDIA 专版获得更快超分速度。

## 快速上手

1. **桌面端**：安装或解压后运行 `luobo_read.exe`。启动时会自动开启电脑书库服务（`8766` 端口），如需超分请打开「超分管理器」确认引擎与模型状态（`8765` 端口）。
2. **手机端**：安装 Android APK。在「电脑书库」中填写电脑端显示的局域网地址，以及可选的 Tailscale 远程地址，并开启「按网络自动切换」。
3. **超分**：Windows 端在超分管理器中选择模型并启动服务；手机端在超分设置中填写相同的双地址并开启自动切换即可在线阅读超分后的图片。
4. **防火墙**：如手机无法连接，请在 Windows 防火墙中放行 `8765`（超分）与 `8766`（书库）端口。

更多操作细节（桌面快捷键、Tailscale 配置、模型目录、常见问题）见 [使用说明.md](使用说明.md)。

## 从源码构建

开发环境：Flutter 3.44+ / Dart 3.11+，Windows 需 Visual Studio 2022 C++ 桌面工作负载与 CMake。

```bash
flutter pub get
flutter analyze --no-pub
flutter test --no-pub
flutter build windows --release
flutter build apk --release --target-platform android-arm64
```

## 打包发布产物

发布前先完成 Windows Release 与 Android arm64 APK 构建，然后执行：

```bash
python tools/build_release_packages.py
```

脚本会检查并整理 DirectML / NVIDIA 两种显卡版本，生成便携包与 Inno Setup 安装程序（若本机已安装 Inno Setup 则自动编译 `setup.exe`，否则保留完整 `tools/installer.iss` 模板并提示编译方式），同时输出 `dist/v1.0.0/SHA256SUMS.txt`。

> `models/`、`inference/`、`dist/`、`build/` 已加入 `.gitignore`，请勿将模型或构建产物提交到 Git 仓库。

## 开源许可与致谢

- **超分模型**：MangaJaNai / IllustrationJaNai 模型来源于 [the-database/MangaJaNai](https://github.com/the-database/MangaJaNai)，感谢原作者与模型训练者的开源贡献。
- 本项目基于 [Kira](https://github.com/caolib/kira)（MIT License，Copyright (c) 2026 孤独的Lonely）修改，并保留上游 MIT 版权声明。
- LUOBO Read 修改部分：Copyright (c) 2026 LUOBO Read contributors，项目地址 <https://github.com/Kirin0-ay/LUOBO_Readzzz>。
- 完整许可证见根目录 [`LICENSE`](LICENSE)。Flutter 及第三方依赖的开源许可可在应用内「关于 → 开源许可」中查看。

## 免责声明

> **请在使用本应用前仔细阅读以下声明：**
>
> - 本应用为非官方第三方客户端，仅基于第三方平台提供的接口或公开可访问资源进行内容展示与访问。
> - 本应用不生产、上传、编辑、修改或预先审查具体展示内容，相关内容均来源于第三方返回结果，开发者无法对其进行完全控制。
> - 下载的图片、文字等资源请在下载后 24 小时内自行删除，不得未经授权传播或用于商业用途。
> - 本应用展示的内容中，可能包含成人内容或其他不适宜未成年人浏览的信息；如您未满 18 周岁，或您所在地法律法规禁止访问相关内容，请立即停止使用本应用。
> - 用户应自行判断相关内容是否适合浏览，并确保其使用行为符合所在地法律法规。
> - 如第三方内容存在侵权、违法、违规或其他不当情形，相关责任原则上由内容提供方承担；开发者将在收到有效通知后，根据实际情况采取必要处理措施。
>
> 继续使用本应用，即表示您已阅读、理解并同意上述说明；如您不同意，请立即停止使用并卸载本应用。
