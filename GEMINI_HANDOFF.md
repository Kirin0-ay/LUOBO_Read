# LUOBO Read 工作交接说明（给 Gemini）

> 生成时间：2026-12-19 15:45（Asia/Shanghai）
> 生成原因：用户希望由 Gemini 接手指挥，需要了解最近做了什么、当前状态和约束。

## 1. 项目与基础约定

- 项目根目录：`E:\LUOBO_Read`（Flutter 漫画/轻小说阅读器，Windows 桌面端 + Android APK）。
- 注意：Kimi 当前工具工作目录有时是 `E:\MangaJaNaiConverterGui`，执行命令前要 `cd /e/LUOBO_Read`。
- 用户使用中文沟通。
- 用户的默认工作流：修改 Dart/前端代码后，运行 `flutter analyze --no-pub`、相关单测，并重新构建 **Windows Release** 和 **Android arm64 APK**，最后报告产物路径和 APK SHA1。
- 不要在未要求时执行 git commit / push。
- 用户经常发来 `LUOBO_Read_*_Patch.zip` 覆盖源码；覆盖后可能重新引入重复参数、缺失 import、类型不匹配、旧 UI 测试失败，覆盖后应先 `flutter analyze --no-pub` 修复再构建。
- 用户所有请求默认直接动手实现；不要只给方案（除非用户明确说先分析/不要修改）。

环境命令：

```bash
export PATH="/e/tools/flutter/bin:/e/tools:/ucrt64/bin:$PATH"
export FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn

cd /e/LUOBO_Read
flutter --no-version-check analyze --no-pub
flutter --no-version-check test --no-pub <测试文件> --reporter compact
flutter --no-version-check build windows --release
flutter --no-version-check build apk --release --target-platform android-arm64
```

构建前如 Windows 端正在运行可能占用 exe：`taskkill //F //IM luobo_read.exe`。

## 2. 关键模块与当前架构

### 2.1 超分（电脑端 GPU）

- 运行库：`E:\LUOBO_Read\inference\`（AMD 使用 DirectML：`aji.dll`、`aji_dml.dll`、`DirectML.dll`、`onnxruntime.dll` 等）。
- 模型：`E:\LUOBO_Read\models\`（11 个 2x ONNX，245MB，结构 `models/models-mangajanai/1.0.0/`、`models/models-illustrationjanai/3.0.0/`）。构建时 `windows/CMakeLists.txt` 安装到 `Release\models\`。
- 原来共享的 `%LOCALAPPDATA%\the-database\aji\packs`（25 个模型）仍归 MangaJaNaiConverterGui 使用，不能删除；`tools/cleanup_unused.py` 已加保护只清理 `ROOT/models`。
- 模型解析优先级：环境变量 `AJI_RUNTIME_STORE` → exe 同级 `models` → 共享 packs（仅作兜底读取）。
- Python 超分服务：`E:\LUOBO_Read\server\server.py`（端口 8765，管理 `/health`、`/upscale`、`/prefetch`、`/test`；`server/reader.py` 负责 aji.dll ctypes 调用与模型选择）。
- 超分管理器页面：`lib/pages/upscale_manager_page.dart` + `lib/utils/upscale_manager_service.dart`（内置于 Windows 端，工具在 `tools/`：`setup.py`、`install_runtime.py`、`cleanup_unused.py`、`check_env.py`）。
- 单 DirectML 引擎改造：`lib/utils/upscale_service.dart` 在 Windows 端无显式服务器地址时，会先探测 `http://127.0.0.1:8765/health`，服务可用就走 `/upscale` 并释放进程内 `aji.dll` FFI 引擎（`lib/utils/upscale_engine.dart` 的 `_FfiEngine.dispose` + isolate `dispose` 消息）；服务不可用才启用进程内 FFI。管理器启动服务前也会先释放应用内引擎。

### 2.2 电脑本地书库（手机远程阅读）

- 服务实现：`lib/utils/local_library_server.dart`，运行在电脑端 Flutter 主进程内，**只有 `luobo_read.exe` 运行时才监听 8766**（`lib/main.dart` 桌面端启动时调用）。
- 端口：默认 8766（被占用则随机端口）；默认绑定 `0.0.0.0`。
- 访问地址格式：`http://<电脑IP>:8766/t/<token>/...`
  - `GET /ping`、`/comics`、`/comic/<pathWord>`、`/cover/<pathWord>`
  - `GET /page/<pathWord>/<chapterUuid>/<index>`：返回原图或转码后的 WebP
  - `GET /upscaled/<pathWord>/<chapterUuid>/<index>`：电脑端超分后返回 WebP
  - `POST /prefetch`：手机提交后续页预取窗口 `{items:[{pathWord,chapterUuid,index}], upscale: bool}`（最多 50 项）
  - `POST /sync`：收藏/阅读记录双向合并
- token 存在 `shared_preferences.json` 的 `flutter.local_library_token_v1`。
- 电脑端弹窗展示所有非回环 IPv4 地址：`192.168.*` 优先，`100.*`（Tailscale）排最后；`LocalLibraryServer.refreshUrls` 只在启动/打开弹窗时刷新。
- 手机端远程书库页面：`lib/pages/remote_library_page.dart`；客户端 `lib/utils/remote_library_client.dart`。
- 手机导入的电脑漫画在本地元数据中以 `remote_<sha1(baseUrl|pathWord)>` 为 pathWord；页面 URL 在导入时写成 `http://<当时地址>:8766/t/<token>/page/...`。
  - **已知历史问题（尚未改代码）**：换网络后旧条目里的局域网 IP 不会自动更新；改地址重连会生成新的 `remote_` 条目，旧条目仍然坏。需要删除旧条目/重新从“电脑书库”打开，或以后做 URL 重写。
- 手机页面字节缓存：`lib/utils/local_image_upscale.dart`
  - `RemoteCachedPageImageProvider`（不超分）→ `loadRemotePageBytes` → 临时目录 `remote_page_cache_v1`，上限 100 张。
  - `RemoteLibraryUpscaledPageImageProvider`（超分）→ `loadRemoteUpscaledPageBytes` → PC `/upscaled`，临时目录 `remote_upscaled_cache_v1`，上限 100 张。
- HTTP 客户端：`lib/utils/remote_library_http.dart` 是共享 keep-alive `HttpClient`（12s 连接、12s idle，失败重建客户端并重试；GET 默认最多 2 次，5xx/传输错误重试）。`comic_archive_source.dart` 的 `RemoteComicSource.readBytes` 与 `remote_library_client.dart` 都使用它。
- `/upscaled` 请求响应头等待 75 秒、最多重试 2 次；失败回退只请求 PC `/page` 原图，不再触发“手机下载原图→上传 PC 超分→再下载”链路。
- 代理直连：`lib/utils/network_proxy.dart` 的 `_isLocalUri` 已包含 `192.168.*`、`10.*`、`172.16–31.*`、`127.*`、`100.64.0.0/10` 和 `fd7a:115c:a1e0:`（Tailscale），这些地址不走代理。

### 2.3 预取与转码（最新一轮改造）

**手机端（`lib/pages/reader/reader_local_prefetch.dart` + `lib/pages/reader_page.dart`）**

- 对手机/电脑书库页面：窗口为**当前页起共 10 页**（可跨已下载的下一话）。
- 严格顺序串行队列 `_pumpLocalUpscalePrefetch`：每页完成下载 + 解码 + 自动裁剪/缩放 + `precacheImage` 进入 ImageCache 后，才开始下一个页；不是并发 2 路字节下载。
- 翻到第 2 页时窗口滑为 2–11 页：窗口外完成记录被清除，已完成的 2–10 页跳过，只补第 11 页，依次类推。
- 手机端缓存：图片 ImageCache 上限设为 256MB（`reader_page.dart` 的 `_readerImageCacheBytes`）；磁盘缓存仍是 `remote_page_cache_v1` / `remote_upscaled_cache_v1`，上限 100 张。
- 每次刷新窗口还会通过 `RemoteLibraryPrefetch.schedule` 把电脑端预取窗口发给 PC：
  - **不开超分：当前页起 50 页**，`upscale: false`；
  - 开启超分：当前页起 10 页，`upscale: true`。
- 延迟 150ms 再启动预取，让当前页请求先发出。
- 桌面端本地漫画实时超分仍是原 49 页 lookahead（第 1 页处理到第 50 页）；手机端本地实际文件也走这套顺序预取。

**电脑端（`lib/utils/local_library_server.dart`）**

- `/prefetch` 最多接收 50 项（`_maxPrefetchItems = 50`）。
- 后台单线程队列 `_runPrefetchLoop` 按窗口列表顺序逐项处理：
  - `upscale: true`：`loadLocalPageBytes(source, upscale: true, lowPriority: true)`（低优先级，让位当前页）；
  - `upscale: false`：读取原图字节后 `LocalPageTranscoder.optimize(source, original)` 提前转 WebP 并写缓存。
- 窗口更新时 `_prefetchDone` 保留仍在新窗口中的完成项，只追加新滑入的页（例如窗口 1–50 → 2–51 只处理 51）。
- 新模块 `lib/utils/local_page_transcode.dart`：
  - 触发条件：PNG（≥ 8KB）或 JPEG（≥ 512KB）；GIF 等其他格式不处理；
  - 独立 isolate 用 `package:image` 解码并编码 WebP：`lossless: false, quality: 90, method: 2`；
  - 转码后若没有变小则发送原图；
  - 缓存位置：`getTemporaryDirectory()/local_library_webp_cache_v1`（Windows 为 `%TEMP%\local_library_webp_cache_v1`）；
  - 缓存键包含来源路径、原文件 mtime+size、质量与版本；原子临时文件替换；命中缓存会更新 mtime；
  - **磁盘缓存只保留最近 100 张**（`maxCacheFiles = 100`，按 mtime 排序清理，串行写入队列）；
  - `pubspec.yaml` 已添加直接依赖 `image: ^4.12.0`（原本是锁定版本 4.12.0 的传递依赖，`pubspec.lock` 只改 `dependency: transitive` → `direct main`）。

## 3. 最近发现和诊断事实

- 用户手机在 Tailscale 里的节点：`VDE-AL00` / `vde-al00`（`100.96.119.115`）。截至交接时状态是 `active; relay "tok"`（东京 DERP 中转，约 79ms），不是 direct。同网络下两者都受这个链路限制。
- 实测用户最近在手机读的本地漫画大多是 PNG 且单页很大，而不是 1MB：
  - `[魔劍的姬士][無望菜志][未來數位]`：采样平均约 2.53MB PNG（最大 3.45MB，首页 4.03MB）；
  - `[秘嬌女僕][にぃと][未來數位]`：约 2.34MB PNG；
  - `[超純情辣妹！][八樹ひより][未來數位]`：约 1.45MB PNG；
  - 在线阅读超分 WebP 缓存（`%LOCALAPPDATA%\MangaJaNaiReader\cache\*.webp`，100 张）平均约 0.85MB、中位数约 0.80MB。
- 转码实测：
  - 4.22MB PNG（魔劍的姬士首页）→ 511KB WebP，首次请求 181ms，命中缓存 4ms；
  - 1.26MB JPEG（夏庵首页）→ 388KB WebP，解码+编码约 310ms；
  - PC `/prefetch` 50 页（魔劍的姬士页 10–59，非超分）：约 2s 10 张、4s 20 张、8s 40 张、12s 50 张；请求第 59 页返回 WebP 1.12MB，耗时 3ms；滑动到 11–60 后自动补第 60 页，请求耗时 3ms。
- 旧版本代码中电脑端 `/prefetch` 只有手机开超分才发送，所以不超分时电脑不会提前生成 WebP；现在已改为不超分也发 50 页窗口。
- 已知未修复的小问题/边界：
  - 本地书库中 `[巨人战争][三浦建太郎][新星出版社]`（`zip_5e70090f4b708295`）`/page` 和 `/upscaled` 都返回 500，原因是 ZIP 内文件名是 GBK 编码、导入后条目名为乱码，`_readArchiveEntry` 按乱码名找不到；其他 228 部漫画首页 `/page` 正常（本机 6–18ms）。
  - 本地已下载/电脑书库章节图片失败后 `reader_image_pipeline.dart` 的 errorBuilder 只有“复制图片路径”，没有自动重试按钮（在线章节有重试）。
  - `/upscaled` 路径开启超分时仍会等待 PC GPU 队列；手机端 10 页窗口滑页已接通。
  - 旧本地书库条目保存旧的 LAN URL 不会自动更新（见 2.2）。
  - 代理直连已补 `100.64.0.0/10`，但手机端是否开关代理未知。
- **当前进程状态（交接时）**：
  - `luobo_read.exe` PID 26340（15:41 启动），监听 `0.0.0.0:8766`（用户当前打开的电脑端）。
  - `pythonw.exe` PID 23124（13:30 启动），运行 `Release\server\server.py --host 0.0.0.0`，监听 `0.0.0.0:8765`，使用 `Release\models`（11 模型）。这是之前用新模型目录重启的超分服务。
  - 另有一个 `python.exe` PID 21868 运行 `bridge_server.py`，监听 `127.0.0.1:8765`（started 15:44）。Python server 设置了 `allow_reuse_address`，所以 8765 同时有两个监听者，可能造成请求落到非 LUOBO 服务或端口冲突，需留意/询问用户或停止 bridge_server。
- 最近构建产物：
  - Windows：`E:\LUOBO_Read\build\windows\x64\runner\Release\`，`data/app.so` 时间 15:33。
  - Android：`E:\LUOBO_Read\build\app\outputs\flutter-apk\app-release.apk`，15:34，SHA1 `d09265a8da78cf380c01484a5f78ffb5f2316eea`（30.1MB）。
- 最近验证：
  - `flutter analyze --no-pub`：No issues found。
  - `test/utils/remote_library_test.dart`（7 项，含 `/prefetch` 50 项）、`test/utils/local_page_transcode_test.dart`（2 项：PNG→WebP+缓存复用、缓存上限 100）、`test/utils/local_image_upscale_test.dart`（6 项）共 15 项全部通过。
  - `test/widgets/result_scroll_listener_test.dart` 7 项之前也通过。
  - 历史预存失败测试（不是本轮引入，勿直接当回归）：`profile_page_test`、`about_page_test`、`home_hot_layout_test` 等因用户之前 UI 补丁导致旧断言失效。

## 4. 当前正在做什么

- 当前没有未完成的代码修改任务。
- 最后一项实际代码工作是完成“手机 10 页顺序解码缓存 + 电脑 50 页顺序 WebP 预转”并构建 Windows/APK（15:33/15:34）。
- 用户刚要求“把最近的活和正在干什么写出来给 Gemini 指挥”，因此当前只产出本交接文件，没有改源码。
- 用户最近关心：不开超分时本地书库手机端阅读仍慢 → 想确认 10 页严格顺序手机预取、50 页电脑 WebP 预处理是否真正生效；后续可能要求继续优化、验证实机速度或处理上面“已知未修复”的问题。

## 5. 关键文件索引

- `lib/pages/reader_page.dart`：阅读器状态、预取状态字段、路由。
- `lib/pages/reader/reader_local_prefetch.dart`：10/50 滑动窗口、顺序预取泵、`_precacheRemoteLibraryPage`。
- `lib/utils/local_library_server.dart`：PC 8766 服务、`/page` 转码调用、`/upscaled`、`/prefetch` 队列。
- `lib/utils/local_page_transcode.dart`：PNG/大 JPEG → WebP、磁盘缓存 100 张。
- `lib/utils/local_image_upscale.dart`：手机远程页面缓存与图片 provider、`loadRemotePageBytes` / `loadRemoteUpscaledPageBytes`、`localReaderImageProvider`。
- `lib/utils/remote_library_http.dart`：共享 keep-alive HTTP 客户端。
- `lib/utils/remote_library_client.dart`：电脑书库客户端、`RemoteLibraryPrefetch`（`maxItems = 50`）、同步。
- `lib/utils/comic_archive_source.dart`：`LocalImageSource`、`RemoteComicSource.readBytes`。
- `lib/utils/network_proxy.dart`：代理直连规则（含 Tailscale 100.64/10）。
- `lib/utils/upscale_service.dart` / `lib/utils/upscale_engine.dart`：单 DirectML 引擎路由与进程内 FFI 释放。
- `server/server.py` / `server/reader.py`：Python 超分服务（8765）。
- `tools/`：超分管理器脚本；`windows/CMakeLists.txt`：安装 tools/server/inference/models。

## 6. 给 Gemini 的指挥建议

1. 若要继续优化本地书库速度：
   - 先用新 APK 实机验证 10/50 滑页预取是否按预期跑满；观察 PC 端 `%TEMP%\local_library_webp_cache_v1` 文件数和手机端响应速度。
   - 如果需要进一步压缩：可在 `LocalPageTranscoder` 增加按手机屏幕尺寸缩放（目前只有 quality 90 转码），或让电脑端 `/page` 返回转码进度/日志。
   - 如果要彻底解决旧条目 URL：在手机端保存 `remote_library_url_v1` 变化时重写所有 `remote_` 漫画的章节 content URL，并统一新 pathWord；或用 `RemoteLibraryClient` 当前地址替换 host。
2. 处理 `[巨人战争]` 500：在 `_readArchiveEntry` 对 ZIP 条目名做 GBK/CP936 回退解码或按顺序匹配条目。
3. 检查 8765 双监听：`python.exe bridge_server.py` 占用 `127.0.0.1:8765`，可能抢走 LUOBO 超分请求；如无必要，建议停止它或让 LUOBO 服务换端口/检测端口占用。
4. 任何代码修改后的验收顺序：`dart format` 改动文件 → `flutter analyze --no-pub` → `flutter test --no-pub 相关测试` → 构建 Windows Release 和 arm64 APK → 报告产物路径与 APK SHA1（用户习惯）。
5. 不要删除 `E:\LUOBO_Read\models` 或共享 `%LOCALAPPDATA%\the-database\aji\packs` 中的非 2x 模型（MangaJaNaiConverterGui 仍在用）。
