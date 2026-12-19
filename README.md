<h1 align="center">LUOBO Read</h1>

<p align="center">
  <img src="assets/ic_launcher.png" width="120" alt="LUOBO Read" />
</p>

<p align="center">
  <img alt="License" src="https://img.shields.io/github/license/Kirin0-ay/LUOBO_Read" />
  <img alt="Issues" src="https://img.shields.io/github/issues/Kirin0-ay/LUOBO_Read" />
  <img alt="Stars" src="https://img.shields.io/github/stars/Kirin0-ay/LUOBO_Read" />
  <img alt="Downloads" src="https://img.shields.io/github/downloads/Kirin0-ay/LUOBO_Read/latest/total" />
</p>

LUOBO Read 是一个基于 [Kira](https://github.com/caolib/kira)（MIT）修改的开源漫画与轻小说阅读器，支持 Windows 与 Android，内置电脑书库、局域网 / Tailscale 双地址自动切换以及 AI 实时超分阅读。

- 仓库主页：<https://github.com/Kirin0-ay/LUOBO_Read>
- 问题反馈：<https://github.com/Kirin0-ay/LUOBO_Read/issues>
- 应用内「关于 → 使用说明」也可随时查看本说明

## 功能特性

- **漫画与轻小说**：浏览拷贝漫画与热辣漫画，支持书架收藏、最近阅读、浏览历史、本地漫画导入与 EPUB 轻小说导入。
- **电脑书库**：Windows 端启动后自动开启书库服务（端口 `8766`），手机在同一局域网或 Tailscale 下即可阅读电脑上的本地漫画。
- **双地址自动切换**：同时配置局域网地址与远程（Tailscale）地址后，在家优先走局域网，外出自动切换到远程，已导入的漫画无需重新导入。
- **AI 实时超分**：支持 MangaJaNai / IllustrationJaNai 2x 模型（模型来源于 [the-database/MangaJaNai](https://github.com/the-database/MangaJaNai)）；提供 DirectML（AMD / Intel / NVIDIA 全显卡通用）与 NVIDIA（CUDA / TensorRT 加速）两种版本，可在超分管理器中启动、停止并自动清理当前显卡用不到的文件。
- **桌面端快捷键**：`Esc` / `Alt+←` / 鼠标侧键返回，方向键 / `Space` / `Shift+Space` / 滚轮翻页，`F` 或 `M` 开关阅读器工具栏。
- **首次启动引导**：首次打开应用会自动进入使用说明，之后可在「关于」页再次查看。

## 下载与版本选择

发布产物统一放在 GitHub Releases：<https://github.com/Kirin0-ay/LUOBO_Read/releases>

| 文件 | 适用设备 | 说明 |
| --- | --- | --- |
| `LUOBO_Read-v1.0.0-windows-x64-DirectML-setup.exe` | Windows 10/11 x64（AMD / Intel / NVIDIA 通用） | 安装程序，按向导安装，可选创建桌面快捷方式 |
| `LUOBO_Read-v1.0.0-windows-x64-NVIDIA-setup.exe` | Windows 10/11 x64 + NVIDIA 独立显卡 | NVIDIA 加速版安装程序（CUDA / TensorRT 后端） |
| `LUOBO_Read-v1.0.0-android-arm64.apk` | Android arm64 手机 / 平板 | 与 Windows 端配合使用电脑书库与远程超分 |

> 不确定显卡类型时请选择 **DirectML 通用版**。AMD、Intel 与核显设备请使用 DirectML 版；NVIDIA 独立显卡可使用 NVIDIA 专版获得更快超分速度。

---

## 一、快速上手

1. **浏览漫画与轻小说**
   - 首页可浏览拷贝漫画与热辣漫画推荐内容，顶部搜索框可按名称搜索作品。
   - 轻小说入口位于「小说 / 轻小说」页面，支持在线轻小说与本地 EPUB 阅读。
2. **书架与最近阅读**
   - 在作品详情页点击收藏后，作品会出现在「书架」中。
   - 「最近阅读」会记录阅读进度，点击即可从上次位置继续阅读。
3. **本地导入**
   - 本地漫画与 EPUB 轻小说可从「本地 / 书架 → 本地」导入。
   - Android 端也支持通过系统分享或「用其他应用打开」将 EPUB 文件直接导入应用。
4. **双端适配**
   - Windows 宽屏下内容区自动居中，列表支持鼠标拖拽滚动。
   - Android 竖屏下自动使用移动布局，支持手势返回与底部导航。

---

## 二、桌面端操作（Windows）

### 全局导航
- `Esc`：返回上一页
- `Alt+←`：返回上一页
- 鼠标侧键（后退键）：返回上一页

### 阅读器
- `→` / `Space`：下一页
- `←` / `Shift+Space`：上一页
- 鼠标滚轮：上下滚动翻页
- `F` 或 `M`：开关阅读器工具栏（隐藏 / 显示界面元素）
- 全屏模式下滚动到底部会自动加载后续内容，无需手动点击「加载更多」。

### 窗口与列表
- 列表支持鼠标按住拖拽滚动。
- 卡片与对话框采用统一圆角与主题配色，可在「外观」中切换浅色 / 深色 / AMOLED 主题与字体大小。

---

## 三、手机连接电脑书库

电脑书库用于在手机上阅读 Windows 电脑中的本地漫画，无需把文件手动拷进手机。

### 1. 电脑端
- 启动 `luobo_read.exe` 后，应用会自动开启书库服务，默认端口 **`8766`**。
- 在电脑端打开「电脑书库 / 远程书库」页面，可查看访问地址与令牌（Token），地址格式类似：
  - 局域网：`http://192.168.x.x:8766/t/<令牌>`
  - Tailscale：`http://100.x.x.x:8766/t/<令牌>`

### 2. 手机端
- 打开「电脑书库」，填写：
  - **局域网地址**：同一 Wi-Fi 下电脑的局域网地址（含 `/t/<令牌>`）
  - **远程 / Tailscale 地址**：手机与电脑都安装并登录 Tailscale 后，使用电脑的 Tailscale 地址（含 `/t/<令牌>`）
- 打开 **「按网络自动切换」** 开关：
  - 在家 / 同一局域网时自动优先使用局域网地址；
  - 外出或切换到蜂窝网络时自动切换到 Tailscale 远程地址；
  - 已导入的电脑书库漫画会自动重写请求地址，无需重新导入。
- 点击「立即重新检测」可手动触发一次地址探测。

### 3. 网络与防火墙
- 手机无法连接时，请确认 Windows 防火墙已放行 **`8766`** 端口（书库）与 **`8765`** 端口（超分）。
- 使用 Tailscale 远程访问时，请确认手机与电脑的 Tailscale 均处于已连接状态。
- 电脑书库请求与超分请求会按现有直连规则访问局域网 / Tailscale 地址，不走代理。

### 4. 加载优化
- 手机端在阅读电脑书库漫画时，会按顺序预取后续页面并缓存解码（手机端保持 3 页预缓存）。
- 电脑端会把 PNG 或较大的 JPEG 实时转换为 WebP 并缓存到硬盘，缓存目录仅保留最近 100 张，无需手动清理。

---

## 四、AI 实时超分

Windows 端内置超分管理器（超分服务），可将漫画图片实时 2x 超分后供本机或手机阅读。

### 1. 选择正确的版本

| 文件 | 适用显卡 |
| --- | --- |
| `LUOBO_Read-v1.0.0-windows-x64-DirectML-setup.exe` | AMD、Intel、NVIDIA 全显卡通用（DirectML） |
| `LUOBO_Read-v1.0.0-windows-x64-NVIDIA-setup.exe` | NVIDIA 独立显卡（CUDA / TensorRT 加速） |
| `LUOBO_Read-v1.0.0-android-arm64.apk` | Android arm64 手机 / 平板 |

- 不确定显卡型号时使用 **DirectML 通用版**。
- NVIDIA 专版包含 `aji_cuda.dll`、`aji_trt.dll`、`aji_trtrtx.dll` 等加速后端；如系统缺少对应 CUDA / TensorRT 运行时，可在超分管理器中通过内置运行库安装工具（`tools/` 下的 `aji-runtime.exe`）按提示补全，或回退使用 DirectML 通用版。

### 2. 启动与使用
1. 在 Windows 端打开「超分管理器」。
2. 选择适合的模型（漫画推荐 MangaJaNai 系列，插画 / 彩色页推荐 IllustrationJaNai 系列）。
3. 点击启动超分服务，服务默认监听 **`8765`** 端口。
4. 在电脑端阅读时，阅读器会自动调用实时超分；也可以在超分管理器中打开测试页验证。
5. 安装完成后，超分管理器会自动检测当前显卡类型，并清理用不到的文件（例如 AMD 用户仅保留 DirectML 相关运行库）。

### 3. 模型目录
- 超分模型位于程序目录的 **`models/`** 文件夹（共 11 个 2x ONNX 模型），**请勿删除**。
- 超分模型来源于开源项目 [the-database/MangaJaNai](https://github.com/the-database/MangaJaNai)，感谢原作者与模型训练者的开源贡献。
- 如果模型缺失，可从安装包中重新覆盖 `models/` 目录。
- 超分管理器不会修改或清理 `models/` 中的模型文件。

### 4. 手机端远程超分
- 在手机端超分设置中，可分别填写「局域网服务器地址」与「远程 / Tailscale 服务器地址」。
- 打开「按网络自动切换」后，与电脑书库一致：在家走局域网，外出走 Tailscale，并显示当前连接模式（局域网 / 远程）。
- 电脑端需要保持超分服务运行（端口 `8765`），且防火墙已放行该端口。

### 5. 性能与首次加载
- 首次启动超分需要加载模型，首次超分耗时略长；之后进入正常推理速度。
- 彩色 / 黑白页面的模型自动选择由阅读器按页面特征完成，无需手动切换。

---

## 五、常见问题与反馈

**Q：手机连接不上电脑书库或超分服务？**
- 确认手机与电脑在同一局域网，或两端均已连接 Tailscale。
- 确认 Windows 防火墙已放行 `8765` 与 `8766` 端口。
- 确认地址中的 `http://`、端口与 `/t/<令牌>` 完整填写。
- 在手机端点「立即重新检测」后重试。

**Q：为什么换网络后已导入的电脑书库漫画打不开？**
- 请确认已填写局域网与远程两个地址并开启「按网络自动切换」；新版会自动把旧地址重写为当前可用地址。

**Q：超分服务显示未运行 / 无法启动？**
- 在超分管理器中查看服务日志，确认 `inference/` 运行库与 `models/` 模型目录完整。
- 确认没有其他程序占用 `8765` 端口。
- 确认当前选择的显卡版本与安装包匹配（AMD / Intel 请使用 DirectML 版）。

**Q：手机超分很慢或显卡未工作？**
- 确认电脑端超分服务正在运行且端口可从手机访问。
- 确认手机端超分服务器地址填写的是电脑当前可达的地址（局域网或 Tailscale）。

**Q：如何反馈问题？**
- 请在 GitHub Issues 提交，并附上应用版本、系统版本、显卡型号与复现步骤：  
  <https://github.com/Kirin0-ay/LUOBO_Read/issues>

---

## 六、开源许可与致谢

- **超分模型**：MangaJaNai / IllustrationJaNai 模型来源于 [the-database/MangaJaNai](https://github.com/the-database/MangaJaNai)，感谢原作者与模型训练者的开源贡献。
- 本项目基于 [Kira](https://github.com/caolib/kira)（MIT License，Copyright (c) 2026 孤独的Lonely）修改，并保留上游 MIT 版权声明。
- LUOBO Read 修改部分：Copyright (c) 2026 LUOBO Read contributors，项目地址 <https://github.com/Kirin0-ay/LUOBO_Read>。
- 完整许可证见根目录 [`LICENSE`](LICENSE)。Flutter 及第三方依赖的开源许可可在应用内「关于 → 开源许可」中查看。
- 请勿将本应用用于商业用途或未经授权传播下载的内容。

## 从源码构建

开发环境：Flutter 3.44+ / Dart 3.11+，Windows 需 Visual Studio 2022 C++ 桌面工作负载与 CMake。

```bash
flutter pub get
flutter analyze --no-pub
flutter test --no-pub
flutter build windows --release
flutter build apk --release --target-platform android-arm64
```

## 打包安装程序

发布前先完成 Windows Release 与 Android arm64 APK 构建，然后执行：

```bash
python tools/build_release_packages.py
```

脚本会检查并整理 DirectML / NVIDIA 两种显卡版本，编译 Inno Setup 安装程序（若本机已安装 Inno Setup 则自动生成 `setup.exe`，否则保留完整 `tools/installer.iss` 模板并提示编译方式），同时输出 `dist/v1.0.0/SHA256SUMS.txt`。

> `models/`、`inference/`、`dist/`、`build/` 已加入 `.gitignore`，请勿将模型或构建产物提交到 Git 仓库。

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
