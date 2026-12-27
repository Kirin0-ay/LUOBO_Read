"""MangaJaNai 实时超分阅读器 - 预览版

在进程内直接调用 aji.dll (DirectML / CUDA) 对当前页做超分：
- 先显示原图，超分完成后无缝替换
- 后台预取相邻页；翻页时只取消已过期的任务
- 磁盘缓存：同一页/同一模型第二次打开 0ms
- 按页面内容自动选择模型（黑白 -> MangaJaNai，彩色 -> IllustrationJaNai）
- 支持在线章节：输入 manga-copy 章节链接直接读取图源，无需本地文件
"""

import ctypes
import hashlib
import io
import json
import os
import queue
import re
import subprocess
import sys
import threading
import time
import zipfile
from concurrent.futures import Future, ThreadPoolExecutor
from ctypes import (
    POINTER,
    Structure,
    byref,
    c_char,
    c_char_p,
    c_int,
    c_size_t,
    c_ssize_t,
    c_uint8,
    c_uint32,
    c_uint64,
    c_void_p,
)
from pathlib import Path

from PIL import Image, ImageChops, ImageTk

try:
    import mangacopy
except Exception:  # 缺 pycryptodome 时本地阅读仍可用，在线章节会提示
    mangacopy = None

IMAGE_EXTS = {".jpg", ".jpeg", ".png", ".webp", ".bmp", ".gif", ".tif", ".tiff"}
GRAY_THRESHOLD = 12

# ---- aji.dll bindings --------------------------------------------------------


class AjiImgDevice(Structure):
    _fields_ = [
        ("id", c_uint64),
        ("name", c_char * 128),
        ("vram_bytes", c_uint64),
        ("sm_major", c_int),
        ("sm_minor", c_int),
    ]


class AjiCreateParams(Structure):
    _fields_ = [
        ("api_version", c_uint32),
        ("backend", c_int),
        ("device_id", c_uint64),
        ("cache_dir", c_char_p),
        ("trtexec", c_char_p),
        ("trtexec_env", c_char_p),
        ("log", c_void_p),
        ("log_opaque", c_void_p),
    ]


class AjiModelParams(Structure):
    _fields_ = [
        ("onnx_path", c_char_p),
        ("tile_w", c_int),
        ("tile_h", c_int),
        ("overlap", c_int),
        ("flags", c_int),
    ]


class AjiModelInfo(Structure):
    _fields_ = [
        ("scale", c_int),
        ("in_channels", c_int),
        ("out_channels", c_int),
        ("tile_w", c_int),
        ("tile_h", c_int),
        ("overlap", c_int),
    ]


class AjiImgBuffer(Structure):
    _fields_ = [
        ("width", c_int),
        ("height", c_int),
        ("channels", c_int),
        ("stride", c_ssize_t),
        ("data", POINTER(c_uint8)),
    ]


AJI_IMG_TENSORRT = 1
AJI_IMG_DIRECTML = 2
AJI_IMG_VULKAN = 4
AJI_IMG_OK = 0
AJI_IMG_CANCELLED = -4

ProgressFn = ctypes.CFUNCTYPE(c_int, c_void_p, c_int, c_int)


def find_inference_dir() -> str:
    candidates = []
    if os.environ.get("AJI_DIR"):
        candidates.append(os.environ["AJI_DIR"])
    here = Path(__file__).resolve().parent
    candidates.append(str(here / "inference"))
    candidates.append(str(here.parent / "inference"))
    candidates.append(str(here.parent / "Kira" / "inference"))
    candidates.append(r"E:\MangaJaNaiConverterGui\inference")
    candidates.append(r"C:\Program Files\MangaJaNaiConverterGui\inference")
    for c in candidates:
        if os.path.isfile(os.path.join(c, "aji.dll")):
            return c
    raise FileNotFoundError("找不到包含 aji.dll 的 inference 目录，可用环境变量 AJI_DIR 指定")


def find_packs_dir() -> str:
    here = Path(__file__).resolve().parent
    candidates = [
        os.environ.get("AJI_RUNTIME_STORE", ""),
        str(here.parent / "models"),
        os.path.join(os.environ.get("LOCALAPPDATA", ""), "the-database", "aji", "packs"),
    ]
    for c in candidates:
        if c and os.path.isdir(c):
            return c
    return ""


class AjiEngine:
    """持有 aji 上下文；所有调用都在工作线程中进行。"""

    def __init__(self, inference_dir: str, backend=None):
        self.lib = ctypes.CDLL(os.path.join(inference_dir, "aji.dll"))
        self._bind()
        candidates = [backend] if backend is not None else [AJI_IMG_TENSORRT, AJI_IMG_DIRECTML, AJI_IMG_VULKAN]
        last_error = ""
        self.ctx = None
        self.backend = None
        for cand in candidates:
            if self.lib.aji_img_enum_devices(cand, None, 0) <= 0:
                continue
            dev = AjiImgDevice()
            if self.lib.aji_img_enum_devices(cand, byref(dev), 1) <= 0:
                continue
            err = ctypes.create_string_buffer(512)
            params = AjiCreateParams(api_version=1, backend=cand, device_id=0)
            ctx = self.lib.aji_img_create(byref(params), err, 512)
            if not ctx:
                last_error = err.value.decode(errors="replace")
                continue
            self.backend = cand
            self.ctx = ctx
            self.device_name = dev.name.decode(errors="replace")
            self.device_vram = dev.vram_bytes
            break
        if not self.ctx:
            raise RuntimeError("没有可用 GPU 后端（TensorRT / Vulkan / DirectML）: " + last_error)
        self.models = {}  # path -> (handle, info)
        self._slot_paths = {}  # slot ("gray" | "color") -> path

    def _bind(self):
        lib = self.lib
        lib.aji_img_enum_devices.restype = c_int
        lib.aji_img_enum_devices.argtypes = [c_int, POINTER(AjiImgDevice), c_int]
        lib.aji_img_create.restype = c_void_p
        lib.aji_img_create.argtypes = [POINTER(AjiCreateParams), c_char_p, c_size_t]
        lib.aji_img_load.restype = c_void_p
        lib.aji_img_load.argtypes = [c_void_p, POINTER(AjiModelParams)]
        lib.aji_img_model_info_get.restype = c_int
        lib.aji_img_model_info_get.argtypes = [c_void_p, POINTER(AjiModelInfo)]
        lib.aji_img_upscale.restype = c_int
        lib.aji_img_upscale.argtypes = [
            c_void_p,
            POINTER(AjiImgBuffer),
            POINTER(AjiImgBuffer),
            c_void_p,
            c_void_p,
        ]
        lib.aji_img_last_error.restype = c_char_p
        lib.aji_img_last_error.argtypes = [c_void_p]
        lib.aji_img_release.restype = None
        lib.aji_img_release.argtypes = [POINTER(c_void_p)]
        lib.aji_img_destroy.restype = None
        lib.aji_img_destroy.argtypes = [POINTER(c_void_p)]

    @staticmethod
    def _tile_params_for_model(path: str, backend: int | None) -> tuple[int, int, int]:
        name = os.path.basename(path).upper()
        # Transformer 类彩页模型（FDAT / DAT）在 1024 瓦片下注意力开销暴涨，固定 512x512；
        # 纯卷积黑白模型（ESRGAN / SPAN）在 DirectML 下用 1024x1024 可把 764-904x1200-1320
        # 压到 ~294ms、1125x1600 压到 ~582ms（比 512 瓦片快 4 倍以上）。
        if backend == AJI_IMG_DIRECTML and "FDAT" not in name and "_DAT" not in name:
            return (1024, 1024, 64)
        return (512, 512, 64)

    @staticmethod
    def _model_slot(path: str) -> str:
        name = os.path.basename(path).upper()
        if "ILLUSTRATION" in name or "FDAT" in name or "_DAT" in name:
            return "color"
        return "gray"

    def _release_model(self, path: str) -> None:
        item = self.models.pop(path, None)
        if item is not None:
            handle, _ = item
            ptr = c_void_p(handle)
            self.lib.aji_img_release(byref(ptr))
        for slot, spath in list(self._slot_paths.items()):
            if spath == path:
                self._slot_paths.pop(slot, None)

    def load_model(self, path: str):
        cached = self.models.get(path)
        if cached:
            return cached
        # 双槽位常驻缓存：最多同时保留 1 个黑白模型（1024 瓦片 ~4.4 GB）+ 1 个彩页模型（512 瓦片 ~0.6 GB）。
        # 切换同槽位分辨率前先释放旧模型，避免 DirectML 提交内存叠加到数十 GB。
        slot = self._model_slot(path)
        old_path = self._slot_paths.get(slot)
        if old_path and old_path != path:
            self._release_model(old_path)
        tw, th, ov = self._tile_params_for_model(path, self.backend)
        mp = AjiModelParams(onnx_path=path.encode("utf-8"), tile_w=tw, tile_h=th, overlap=ov, flags=0)
        handle = self.lib.aji_img_load(self.ctx, byref(mp))
        if not handle:
            err = self.lib.aji_img_last_error(self.ctx)
            raise RuntimeError("模型加载失败: " + (err.decode(errors="replace") if err else path))
        info = AjiModelInfo()
        self.lib.aji_img_model_info_get(handle, byref(info))
        self.models[path] = (handle, info)
        self._slot_paths[slot] = path
        return handle, info

    def upscale(self, model_path: str, im: Image.Image, cancel_event: threading.Event, on_progress=None, gray: bool = False):
        handle, info = self.load_model(model_path)
        scale = info.scale
        if gray:
            im = im.convert("L")
            channels = 1
        else:
            im = im.convert("RGB")
            channels = 3
        w, h = im.size
        sw, sh = w * scale, h * scale

        raw = im.tobytes()
        src = (c_uint8 * len(raw)).from_buffer_copy(raw)
        out = bytearray(sw * sh * channels)
        dst = (c_uint8 * len(out)).from_buffer(out)

        in_buf = AjiImgBuffer(w, h, channels, w * channels, ctypes.cast(src, POINTER(c_uint8)))
        out_buf = AjiImgBuffer(sw, sh, channels, sw * channels, ctypes.cast(dst, POINTER(c_uint8)))

        def _progress(_opaque, done, total):
            if on_progress is not None:
                try:
                    on_progress(done, total)
                except Exception:
                    pass
            return 1 if cancel_event.is_set() else 0

        cb = ProgressFn(_progress)
        rc = self.lib.aji_img_upscale(handle, byref(in_buf), byref(out_buf), cb, None)
        if rc == AJI_IMG_CANCELLED:
            return None, info
        if rc != AJI_IMG_OK:
            err = self.lib.aji_img_last_error(self.ctx)
            raise RuntimeError("超分失败: " + (err.decode(errors="replace") if err else str(rc)))
        return Image.frombytes("L" if gray else "RGB", (sw, sh), bytes(out)), info

    def release_all_models(self) -> int:
        count = len(self.models)
        for handle, _ in self.models.values():
            ptr = c_void_p(handle)
            self.lib.aji_img_release(byref(ptr))
        self.models.clear()
        self._slot_paths.clear()
        return count

    def close(self):
        self.release_all_models()
        if self.ctx:
            ptr = c_void_p(self.ctx)
            self.lib.aji_img_destroy(byref(ptr))
            self.ctx = None


# ---- pages -------------------------------------------------------------------


def natural_key(name: str):
    return [int(t) if t.isdigit() else t.lower() for t in re.split(r"(\d+)", name)]


class Page:
    def __init__(self, kind: str, path: str, entry: str | None = None):
        self.kind = kind  # "file" | "zip" | "url"
        self.path = path
        self.entry = entry
        if kind == "url":
            self.name = f"第 {int(entry) + 1} 页"
        else:
            self.name = entry if entry is not None else os.path.basename(path)

    def read_bytes(self) -> bytes:
        if self.kind == "file":
            with open(self.path, "rb") as f:
                return f.read()
        if self.kind == "url":
            return mangacopy.download_image(self.path)
        with zipfile.ZipFile(self.path) as z:
            return z.read(self.entry)


def collect_remote_chapter(url: str) -> tuple[list[Page], dict]:
    if mangacopy is None:
        raise RuntimeError("没有安装 pycryptodome，无法读取在线章节（pip install pycryptodome）")
    info = mangacopy.get_chapter_info(url)
    pages = [Page("url", u, str(i)) for i, u in enumerate(info["urls"])]
    return pages, info


def collect_chapter_from_payload(payload: dict) -> tuple[list[Page], dict]:
    """从内置浏览器回传的章节数据构造页面列表。

    payload 来自浏览器页面的 JS：contentKey/cct 是加密的章节图片列表（登录后才有），
    或直接给出现成的 imgs（图片 URL 数组，通常只在页面已渲染时才有）。
    """
    urls: list[str] = []
    ck = payload.get("contentKey") or ""
    cct = payload.get("cct") or ""
    if ck and len(ck) > 16 and cct and mangacopy is not None:
        try:
            items = mangacopy._decrypt_content_key(cct, ck)
            for it in items:
                u = it.get("url") if isinstance(it, dict) else it
                if u:
                    urls.append(u)
        except Exception:
            urls = []
    if not urls:
        urls = [u for u in (payload.get("imgs") or []) if mangacopy is None or mangacopy.image_host_allowed(u)]
    if not urls:
        raise RuntimeError("这个章节没有可用的图片地址（页面未返回 contentKey，可能需要登录或页面还没加载完）")
    title = payload.get("title") or payload.get("url") or ""
    if mangacopy is not None:
        title = mangacopy.clean_title(title) or title
    info = {
        "url": payload.get("url"),
        "title": title,
        "prev": payload.get("prev"),
        "next": payload.get("next"),
        "toc": None,
    }
    return [Page("url", u, str(i)) for i, u in enumerate(urls)], info


def collect_pages(path: str) -> list[Page]:
    if path.startswith("http://") or path.startswith("https://"):
        pages, _info = collect_remote_chapter(path)
        return pages
    p = Path(path)
    if p.is_dir():
        files = [f for f in p.iterdir() if f.is_file() and f.suffix.lower() in IMAGE_EXTS]
        files.sort(key=lambda f: natural_key(f.name))
        return [Page("file", str(f)) for f in files]
    if p.suffix.lower() in {".zip", ".cbz"}:
        with zipfile.ZipFile(str(p)) as z:
            names = [
                n
                for n in z.namelist()
                if not n.endswith("/")
                and os.path.splitext(n)[1].lower() in IMAGE_EXTS
                and not n.startswith("__MACOSX")
            ]
        names.sort(key=natural_key)
        return [Page("zip", str(p), n) for n in names]
    raise ValueError(f"不支持的路径: {path}")


# ---- model selection ---------------------------------------------------------

MODEL_HEIGHT_BUCKETS = [
    (1250, "1200p"),
    (1350, "1300p"),
    (1450, "1400p"),
    (1550, "1500p"),
    (1760, "1600p"),
    (1984, "1920p"),
    (10**9, "2048p"),
]


def list_models(packs_dir: str) -> list[str]:
    models = []
    if packs_dir and os.path.isdir(packs_dir):
        for root, _dirs, files in os.walk(packs_dir):
            for f in files:
                if f.endswith(".onnx"):
                    models.append(os.path.join(root, f))
    models.sort()
    return models


def pick_model(models: list[str], is_gray: bool, height: int) -> str | None:
    def find(substr: str, scale: str = "2x_") -> str | None:
        for m in models:
            base = os.path.basename(m)
            if base.startswith(scale) and substr in base:
                return m
        return None

    if is_gray:
        bucket = next(b for limit, b in MODEL_HEIGHT_BUCKETS if height <= limit)
        return (
            find(f"MangaJaNai_{bucket}")
            or find("MangaJaNai_1200p")
            or find("MangaJaNai")
        )
    return (
        find("IllustrationJaNai_V3denoise_SPAN_S")
        or find("SPAN_S")
        or find("IllustrationJaNai_V3denoise_FDAT_M")
        or find("IllustrationJaNai_V3denoise")
        or find("IllustrationJaNai")
    )


def looks_grayscale(im: Image.Image) -> bool:
    if im.mode in ("L", "LA", "1", "I", "I;16"):
        return True
    small = im.convert("RGB")
    if max(small.size) > 512:
        small = small.copy()
        small.thumbnail((512, 512))
    r, g, b = small.split()
    max_diff = max(
        ImageChops.difference(r, g).getextrema()[1],
        ImageChops.difference(g, b).getextrema()[1],
    )
    return max_diff <= GRAY_THRESHOLD


# ---- worker ------------------------------------------------------------------


class UpscaleWorker:
    """两阶段流水线：
    - 下载线程池（4 路）后台预取后续页的原图字节（连接复用、直连/代理回退、重试）
    - GPU 单线程负责解码 + 超分，当前页优先，其余页按优先级预取
    - 原图与超分结果都落磁盘缓存，再次打开直接命中
    """

    DOWNLOAD_WORKERS = 4
    RAW_KEEP = 12  # 内存中最多保留多少页原图字节

    def __init__(self, engine: AjiEngine, cache_dir: str, model_provider, out_queue: queue.Queue):
        self.engine = engine
        self.cache_dir = cache_dir
        self.raw_cache_dir = os.path.join(cache_dir, "raw")
        try:
            os.makedirs(self.raw_cache_dir, exist_ok=True)
        except OSError:
            self.raw_cache_dir = ""
        self.model_provider = model_provider  # (is_gray, height) -> path | None
        self.out_queue = out_queue
        self.cond = threading.Condition()
        self.wanted: dict[int, int] = {}
        self.pages: list[Page] = []
        self.generation = 0
        self.cancel_event = threading.Event()
        self.processing_index: int | None = None
        self.done: set[int] = set()
        self.stop_flag = False
        # 下载阶段
        self.raw: dict[int, bytes] = {}
        self.raw_pending: dict[int, "Future"] = {}
        self.dl_executor = ThreadPoolExecutor(
            max_workers=self.DOWNLOAD_WORKERS, thread_name_prefix="mj-dl"
        )
        # GPU 阶段
        self.thread = threading.Thread(target=self._run, daemon=True)
        self.thread.start()

    # ---- book / request management -----------------------------------------

    def set_book(self, pages: list[Page]):
        with self.cond:
            self.pages = pages
            self.wanted.clear()
            self.done.clear()
            self.processing_index = None
            self.raw.clear()
            for f in self.raw_pending.values():
                f.cancel()
            self.raw_pending.clear()
            self.generation += 1
            self.cancel_event.set()
            self.cond.notify_all()
            return self.generation

    def forget(self, index: int):
        with self.cond:
            self.done.discard(index)
            self.raw.pop(index, None)
            fut = self.raw_pending.pop(index, None)
            if fut is not None and not fut.done():
                fut.cancel()

    def request_many(self, items: list[tuple[int, int]]):
        """items: [(page_index, priority)]，priority 0 为当前页。替换整个待办列表。"""
        with self.cond:
            self.wanted = dict(items)
            new_current = min(self.wanted, key=lambda i: self.wanted[i]) if self.wanted else -1
            # 正在处理的是新目标页（例如预取的就是下一页）时，不打断它
            if self.processing_index != new_current:
                self.cancel_event.set()
            self._schedule_downloads_locked()
            self.cond.notify_all()

    def _schedule_downloads_locked(self):
        """按优先级把待办页的下载交给线程池（最多同时排 8 个）。"""
        order = sorted(self.wanted, key=lambda i: self.wanted[i])
        for idx in order:
            if len(self.raw_pending) >= self.DOWNLOAD_WORKERS * 3:
                break
            if idx in self.raw or idx in self.raw_pending or idx in self.done:
                continue
            if not (0 <= idx < len(self.pages)):
                continue
            gen = self.generation
            page = self.pages[idx]
            fut = self.dl_executor.submit(self._download_job, idx, gen, page)
            self.raw_pending[idx] = fut

    def stop(self):
        with self.cond:
            self.stop_flag = True
            self.cancel_event.set()
            self.cond.notify_all()
        self.thread.join(timeout=5)
        self.dl_executor.shutdown(wait=False, cancel_futures=True)

    # ---- download stage ----------------------------------------------------

    def _raw_cache_path(self, page: Page) -> str | None:
        if not self.raw_cache_dir or page.kind != "url":
            return None
        return os.path.join(self.raw_cache_dir, hashlib.sha1(page.path.encode("utf-8")).hexdigest() + ".img")

    def _download_job(self, index: int, gen: int, page: Page) -> None:
        """在线程池里执行：下载（或读原图缓存）一页的原始字节。"""
        try:
            data = None
            cache_path = self._raw_cache_path(page)
            if cache_path and os.path.isfile(cache_path):
                try:
                    with open(cache_path, "rb") as f:
                        data = f.read()
                    if len(data) < 32:
                        data = None
                except OSError:
                    data = None
            if data is None:
                data = page.read_bytes()
                if cache_path:
                    try:
                        tmp = cache_path + ".tmp"
                        with open(tmp, "wb") as f:
                            f.write(data)
                        os.replace(tmp, cache_path)
                    except OSError:
                        pass
            with self.cond:
                self.raw_pending.pop(index, None)
                if gen == self.generation:
                    self.raw[index] = data
                    # 控制内存里原图数量：丢掉离当前页最远的
                    while len(self.raw) > self.RAW_KEEP:
                        cur = self.wanted.get(index, index)
                        far = max(self.raw, key=lambda i: abs(i - cur))
                        if far == index:
                            break
                        self.raw.pop(far, None)
                self.cond.notify_all()
        except Exception as ex:  # noqa: BLE001
            with self.cond:
                self.raw_pending.pop(index, None)
                if gen == self.generation:
                    self.out_queue.put(("error", index, gen, f"下载失败: {ex}"))
                self.cond.notify_all()

    # ---- GPU stage ---------------------------------------------------------

    def _run(self):
        while True:
            with self.cond:
                while not self.stop_flag:
                    todo = [
                        i
                        for i in self.wanted
                        if 0 <= i < len(self.pages)
                        and i not in self.done
                        and i not in self.raw_pending
                        and i in self.raw
                    ]
                    if todo:
                        break
                    # 还没开始下载的，安排下载
                    self._schedule_downloads_locked()
                    self.cond.wait(timeout=0.2)
                if self.stop_flag:
                    return
                index = min(todo, key=lambda i: self.wanted[i])
                gen = self.generation
                page = self.pages[index]
                data = self.raw.pop(index, None)
                self.processing_index = index
                self.cancel_event.clear()

            ok = False
            try:
                ok = self._process(index, gen, page, data)
            except Exception as ex:
                self.out_queue.put(("error", index, gen, str(ex)))
            finally:
                with self.cond:
                    self.processing_index = None
                    if ok:
                        self.done.add(index)
                        self.wanted.pop(index, None)
                    self._schedule_downloads_locked()

    def _process(self, index: int, gen: int, page: Page, data: bytes | None) -> bool:
        if data is None:
            try:
                data = page.read_bytes()
            except Exception as ex:
                self.out_queue.put(("error", index, gen, f"读取失败: {ex}"))
                return True
        if self.cancel_event.is_set():
            return False

        try:
            original = Image.open(io.BytesIO(data))
            original.load()
        except Exception as ex:
            self.out_queue.put(("error", index, gen, f"解码失败: {ex}"))
            return True

        is_gray = looks_grayscale(original)
        height = original.size[1]
        self.out_queue.put(("preview", index, gen, original.copy(), is_gray))
        if self.cancel_event.is_set():
            return False

        model_path = self.model_provider(is_gray, height)
        if not model_path:
            self.out_queue.put(
                ("final", index, gen, original.copy(), None, False, 0.0, is_gray)
            )
            return True

        file_hash = hashlib.sha1(data).hexdigest()
        model_key = os.path.basename(model_path)
        cache_file = os.path.join(self.cache_dir, f"{file_hash}_{model_key}.webp")

        if os.path.isfile(cache_file):
            try:
                cached = Image.open(cache_file)
                cached.load()
                self.out_queue.put(
                    ("final", index, gen, cached, model_path, True, 0.0, is_gray)
                )
                return True
            except Exception:
                pass

        started = time.time()
        last_progress = [0.0]

        def on_progress(done, total):
            now = time.time()
            if now - last_progress[0] > 0.25:
                last_progress[0] = now
                self.out_queue.put(("progress", index, gen, done, total))

        result, _info = self.engine.upscale(model_path, original, self.cancel_event, on_progress, gray=is_gray)
        if result is None:
            return False

        self.out_queue.put(
            ("final", index, gen, result, model_path, False, time.time() - started, is_gray)
        )
        try:
            result.save(cache_file, "WEBP", quality=88, method=0)
        except Exception:
            pass
        return True


# ---- GUI ---------------------------------------------------------------------


# ---- GUI ---------------------------------------------------------------------


def run_gui(initial_path: str | None):
    import tkinter as tk
    from tkinter import filedialog, ttk

    try:
        ctypes.windll.shcore.SetProcessDpiAwareness(1)
    except Exception:
        pass

    inference_dir = find_inference_dir()
    packs_dir = find_packs_dir()
    models = list_models(packs_dir)
    if not models:
        raise RuntimeError(
            "没有找到 .onnx 模型；请先运行 MangaJaNaiConverterGui 完成组件下载，"
            "或用环境变量 AJI_RUNTIME_STORE 指定 packs 目录"
        )

    engine = AjiEngine(inference_dir)
    cache_dir = os.path.join(os.environ.get("LOCALAPPDATA", str(Path.home())), "MangaJaNaiReader", "cache")
    os.makedirs(cache_dir, exist_ok=True)

    root = tk.Tk()
    root.title("MangaJaNai 实时超分阅读器 (预览版)")
    root.geometry("1280x900")
    root.configure(bg="#111111")

    state = {
        "pages": [],
        "index": 0,
        "book_gen": -1,
        "manual_model": None,
        "show_original": False,
        "previews": {},  # index -> original Image
        "finals": {},    # index -> dict(im, model, cached, elapsed, gray)
        "photos": [],
        "chapter": None,  # online chapter info: title/prev/next/url
        "scroll_tops": [],
        "scroll_heights": [],
    }
    ui_queue: queue.Queue = queue.Queue()

    def model_provider(is_gray: bool, height: int):
        if state["manual_model"]:
            return state["manual_model"]
        return pick_model(models, is_gray, height)

    worker = UpscaleWorker(engine, cache_dir, model_provider, ui_queue)

    # ---- variables ----------------------------------------------------------
    status_var = tk.StringVar(value="就绪")
    info_var = tk.StringVar(value="")
    model_var = tk.StringVar(value="自动 (黑白→MangaJaNai / 彩色→Illustration)")
    url_var = tk.StringVar(value="")
    compare_var = tk.BooleanVar(value=False)
    scroll_mode_var = tk.BooleanVar(value=False)

    # ---- widgets -------------------------------------------------------------
    toolbar = tk.Frame(root, bg="#1b1b1b")
    toolbar.pack(side="top", fill="x")

    canvas = tk.Canvas(root, bg="#111111", highlightthickness=0)
    canvas.pack(fill="both", expand=True)
    status_bar = tk.Label(root, textvariable=status_var, anchor="w", bg="#222222", fg="#cccccc", padx=8)
    status_bar.pack(side="bottom", fill="x")

    # ---- image sizing / drawing ---------------------------------------------
    SCROLL_MAX_PAGE_W = 1000
    SCROLL_MAX_PAGE_H = 2400

    def fit_image(im: Image.Image, max_w: int, max_h: int | None) -> Image.Image:
        if im is None:
            return im
        if max_h is None:
            scale = max_w / im.width
        else:
            scale = min(max_w / im.width, max_h / im.height)
        if scale <= 0:
            return im
        tw, th = max(1, int(im.width * scale)), max(1, int(im.height * scale))
        if (tw, th) == im.size:
            return im
        resample = Image.Resampling.BILINEAR if scale < 1 else Image.Resampling.BICUBIC
        return im.resize((tw, th), resample)

    def display_image(idx: int) -> Image.Image | None:
        if state["show_original"]:
            return state["previews"].get(idx) or state["finals"].get(idx, {}).get("im")
        return state["finals"].get(idx, {}).get("im") or state["previews"].get(idx)

    # ---- paged mode ----------------------------------------------------------
    def draw_paged():
        canvas.delete("all")
        canvas.configure(scrollregion=(0, 0, 0, 0))
        idx = state["index"]
        im = display_image(idx) if state["pages"] else None
        if im is None:
            return
        cw = max(canvas.winfo_width(), 1)
        ch = max(canvas.winfo_height(), 1)
        disp = fit_image(im, cw, ch)
        photo = ImageTk.PhotoImage(disp)
        state["photos"] = [photo]
        canvas.create_image(cw // 2, ch // 2, anchor="center", image=photo)

    # ---- continuous scroll mode ---------------------------------------------
    def render_scroll(reset_scroll: bool = False):
        cw = max(canvas.winfo_width(), 320)
        canvas.delete("all")
        pages = state["pages"]
        if not pages:
            state["scroll_tops"] = []
            state["scroll_heights"] = []
            state["scroll_photos"] = []
            state["scroll_key"] = None
            canvas.configure(scrollregion=(0, 0, cw, 1))
            return
        max_w = min(cw - 32, SCROLL_MAX_PAGE_W)
        x0 = (cw - max_w) // 2
        # 只把"当前页附近"的页面缩放成 PhotoImage，其余只放占位框；
        # 离屏页保持已生成的 PhotoImage，避免每次重绘整章重新缩放。
        photos = state.setdefault("scroll_photos", [None] * len(pages))
        if len(photos) != len(pages):
            photos = [None] * len(pages)
            state["scroll_photos"] = photos
        disp_sizes = state.setdefault("scroll_sizes", [None] * len(pages))
        if len(disp_sizes) != len(pages):
            disp_sizes = [None] * len(pages)
            state["scroll_sizes"] = disp_sizes
        tops, heights = [], []
        y = 16
        near_lo = max(0, state["index"] - 2)
        near_hi = min(len(pages) - 1, state["index"] + 4)
        for idx in range(len(pages)):
            im = display_image(idx)
            if im is None:
                frame_h = 700
                canvas.create_rectangle(x0, y, x0 + max_w, y + frame_h, outline="#2a2a2a", fill="#161616")
                canvas.create_text(cw // 2, y + frame_h // 2,
                                   text=f"第 {idx + 1} 页 加载中…", fill="#666666",
                                   font=("Microsoft YaHei", 14))
                photos[idx] = None
                disp_sizes[idx] = (0, frame_h)
                h = frame_h
            else:
                if idx < near_lo or idx > near_hi:
                    # 远页：如果有已算好的尺寸，按尺寸留白，不再缩放
                    old = disp_sizes[idx]
                    if photos[idx] is None or old is None:
                        h = 700
                        canvas.create_rectangle(x0, y, x0 + max_w, y + h, outline="#2a2a2a", fill="#161616")
                        canvas.create_text(cw // 2, y + h // 2, text=f"第 {idx + 1} 页", fill="#555555",
                                           font=("Microsoft YaHei", 14))
                    else:
                        h = old[1]
                        canvas.create_rectangle(x0, y, x0 + max_w, y + h, outline="#2a2a2a", fill="#161616")
                else:
                    old = disp_sizes[idx]
                    if photos[idx] is None or old is None or old[0] != im.width:
                        disp = fit_image(im, max_w, SCROLL_MAX_PAGE_H)
                        photos[idx] = ImageTk.PhotoImage(disp)
                        disp_sizes[idx] = (im.width, disp.height)
                    canvas.create_image(cw // 2, y, anchor="n", image=photos[idx])
                    h = disp_sizes[idx][1]
            tops.append(y)
            heights.append(h)
            y += h + 12
        y += 16
        state["scroll_tops"] = tops
        state["scroll_heights"] = heights
        state["scroll_key"] = (cw, state["index"] // 2)
        state["scroll_near"] = (near_lo, near_hi)
        state["photos"] = photos
        canvas.configure(scrollregion=(0, 0, cw, y))
        if reset_scroll and tops:
            total = max(y - canvas.winfo_height(), 1)
            canvas.yview_moveto(max(0.0, min(1.0, (tops[state["index"]] - 16) / total)))

    def redraw(reset_scroll: bool = False):
        if scroll_mode_var.get():
            render_scroll(reset_scroll=reset_scroll)
        else:
            draw_paged()

    # ---- page navigation -----------------------------------------------------
    def page_from_scroll() -> int:
        tops = state["scroll_tops"]
        if not tops:
            return state["index"]
        try:
            top_y = canvas.canvasy(0) + 160
        except Exception:
            top_y = 0
        best = 0
        for i, t in enumerate(tops):
            if t <= top_y:
                best = i
            else:
                break
        return best

    def on_scroll(_event=None):
        if not scroll_mode_var.get() or not state["pages"]:
            return
        idx = page_from_scroll()
        if idx != state["index"]:
            old_near = state.get("scroll_key")
            state["index"] = idx
            info_var.set(f"{idx + 1}/{len(state['pages'])}  {state['pages'][idx].name}")
            evict_far()
            request_pages(idx)
            set_status_from_final(idx)
            # 滚动到新页附近且附近窗口变化时，重绘（补上刚加载出来的页面）
            new_window = (max(0, idx - 2), idx + 4)
            if state.get("scroll_near") != new_window:
                state["scroll_near"] = new_window
                render_scroll(reset_scroll=False)

    def request_pages(index: int):
        pages = state["pages"]
        order = [(index, 0)]
        # 向后预取 6 页（主要阅读方向），向前 2 页
        for d in range(1, 7):
            j = index + d
            if 0 <= j < len(pages):
                order.append((j, d * 2))
        for d in range(1, 3):
            j = index - d
            if 0 <= j < len(pages):
                order.append((j, d * 2 + 1))
        worker.request_many(order)

    def evict_far():
        keep = set(range(state["index"] - 3, state["index"] + 9))
        for store in (state["previews"], state["finals"]):
            for i in list(store):
                if i not in keep:
                    del store[i]
                    worker.forget(i)

    def set_status_from_final(index: int):
        fin = state["finals"].get(index)
        if fin:
            model_name = os.path.basename(fin["model"]) if fin["model"] else "无模型"
            if fin["cached"]:
                status_var.set(
                    f"第 {index + 1} 页  缓存命中  {fin['im'].width}x{fin['im'].height}  "
                    f"{'黑白' if fin['gray'] else '彩色'}  [{model_name}]"
                )
            else:
                status_var.set(
                    f"第 {index + 1} 页  超分完成  {fin['elapsed']:.2f}s  "
                    f"{fin['im'].width}x{fin['im'].height}  "
                    f"{'黑白' if fin['gray'] else '彩色'}  [{model_name}]"
                )
        else:
            status_var.set(f"第 {index + 1} 页  加载中…")

    def show_page(index: int):
        pages = state["pages"]
        if not pages:
            return
        index = max(0, min(len(pages) - 1, index))
        state["index"] = index
        if state["show_original"]:
            state["show_original"] = False
            compare_var.set(False)
        info_var.set(f"{index + 1}/{len(pages)}  {pages[index].name}")
        evict_far()
        request_pages(index)
        redraw(reset_scroll=True)
        set_status_from_final(index)

    # ---- book loading --------------------------------------------------------
    def load_book(pages, label: str, chapter: dict | None = None):
        state["pages"] = pages
        state["previews"].clear()
        state["finals"].clear()
        state["scroll_tops"] = []
        state["scroll_heights"] = []
        state["scroll_photos"] = []
        state["scroll_sizes"] = []
        state["index"] = 0
        state["chapter"] = chapter
        state["book_gen"] = worker.set_book(pages)
        update_chapter_buttons()
        root.title(f"MangaJaNai 实时超分阅读器 (预览版) - {label} ({len(pages)} 页)")
        show_page(0)

    def open_path(path: str):
        try:
            pages = collect_pages(path)
        except Exception as ex:
            status_var.set(f"打开失败: {ex}")
            return
        if not pages:
            status_var.set("这个文件夹/压缩包没有图片")
            return
        load_book(pages, os.path.basename(path.rstrip("/\\")))

    def open_remote(url: str):
        url = (url or "").strip()
        if not url:
            status_var.set("请输入 manga-copy 章节链接")
            return
        if not url.startswith("http"):
            url = "https://" + url
        if "/chapter/" not in url:
            # 主页 / 漫画详情页：用内置浏览窗口打开
            url_var.set(url)
            open_site_browser(url)
            return
        status_var.set("正在解析章节链接…")
        url_var.set(url)

        def work():
            try:
                pages, info = collect_remote_chapter(url)
                if not pages:
                    ui_queue.put(("open_error", "这个章节没有图片"))
                    return
                ui_queue.put(("book", pages, info))
            except Exception as ex:
                ui_queue.put(("open_error", str(ex)))

        threading.Thread(target=work, daemon=True).start()

    def open_payload(payload: dict):
        """直接用浏览器页面的章节数据打开（不重新抓章节页，不走 Python 的 Cookie）。"""
        url = payload.get("url") or ""
        if url:
            url_var.set(url)
        status_var.set("正在从浏览器页面读取章节…")

        def work():
            try:
                pages, info = collect_chapter_from_payload(payload)
                ui_queue.put(("book", pages, info))
            except Exception as ex:
                ui_queue.put(("open_error", str(ex)))

        threading.Thread(target=work, daemon=True).start()

    def open_site_browser(url: str | None = None):
        """启动内置 manga-copy 浏览窗口；用户点章节链接后自动切回阅读器打开。"""
        browser_py = os.path.join(os.path.dirname(os.path.abspath(__file__)), "browser.py")
        if not os.path.isfile(browser_py):
            status_var.set("找不到 browser.py")
            return
        start_url = url or "https://www.manga-copy.com/"
        status_var.set("已打开漫画浏览窗口，点漫画 → 开始阅读/章节 → 自动在阅读器打开")
        exe = sys.executable
        # pythonw 下没有控制台，用 python.exe 隐藏窗口更稳
        if exe.lower().endswith("pythonw.exe"):
            cand = exe[:-len("pythonw.exe")] + "python.exe"
            if os.path.isfile(cand):
                exe = cand
        cmd = [exe, browser_py, "--url", start_url]
        flags = 0
        if os.name == "nt":
            flags = getattr(subprocess, "CREATE_NO_WINDOW", 0)
        try:
            proc = subprocess.Popen(
                cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                text=True, encoding="utf-8", errors="replace", creationflags=flags,
            )
        except Exception as ex:
            status_var.set(f"启动浏览窗口失败: {ex}")
            return

        def watch():
            try:
                for line in proc.stdout:
                    line = line.strip()
                    if line.startswith("CHAPTER_JSON "):
                        try:
                            payload = json.loads(line[len("CHAPTER_JSON "):])
                        except Exception:
                            continue
                        ui_queue.put(("browser_chapter_json", payload))
                    elif line.startswith("CHAPTER "):
                        ui_queue.put(("browser_chapter", line[len("CHAPTER "):].strip()))
            except Exception:
                pass
            finally:
                try:
                    proc.wait(timeout=3)
                except Exception:
                    pass

        threading.Thread(target=watch, daemon=True).start()

    def update_chapter_buttons():
        ch = state["chapter"]
        prev_btn.config(state="normal" if (ch and ch.get("prev")) else "disabled")
        next_btn.config(state="normal" if (ch and ch.get("next")) else "disabled")

    # ---- queue polling -------------------------------------------------------
    def poll_queue():
        try:
            while True:
                msg = ui_queue.get_nowait()
                kind = msg[0]
                if kind == "preview":
                    _, idx, gen, im, is_gray = msg
                    if gen != state["book_gen"]:
                        continue
                    if idx not in state["previews"]:
                        state["previews"][idx] = im
                        if scroll_mode_var.get():
                            if state["index"] - 2 <= idx <= state["index"] + 4:
                                redraw()
                        elif idx == state["index"] and idx not in state["finals"]:
                            redraw()
                            status_var.set(
                                f"第 {idx + 1} 页  原图显示中，超分进行中… "
                                f"({im.width}x{im.height} {'黑白' if is_gray else '彩色'})"
                            )
                elif kind == "progress":
                    _, idx, gen, done, total = msg
                    if gen != state["book_gen"]:
                        continue
                    if idx == state["index"] and idx not in state["finals"]:
                        status_var.set(f"第 {idx + 1} 页  超分中 {done}/{total} 块")
                elif kind == "final":
                    _, idx, gen, im, model_path, cached, elapsed, is_gray = msg
                    if gen != state["book_gen"]:
                        continue
                    state["finals"][idx] = {
                        "im": im,
                        "model": model_path,
                        "cached": cached,
                        "elapsed": elapsed,
                        "gray": is_gray,
                    }
                    if scroll_mode_var.get():
                        if state["index"] - 2 <= idx <= state["index"] + 4:
                            redraw()
                    elif idx == state["index"]:
                        redraw()
                    if idx == state["index"]:
                        set_status_from_final(idx)
                elif kind == "error":
                    _, idx, gen, err = msg
                    if gen != state["book_gen"]:
                        continue
                    if idx == state["index"]:
                        status_var.set(f"错误: {err}")
                elif kind == "book":
                    _, pages, info = msg
                    load_book(pages, info.get("title") or info.get("url", ""), info)
                elif kind == "open_error":
                    status_var.set(f"打开失败: {msg[1]}")
                elif kind == "browser_chapter":
                    open_remote(msg[1])
                elif kind == "browser_chapter_json":
                    open_payload(msg[1])
        except queue.Empty:
            pass
        root.after(30, poll_queue)

    # ---- toolbar actions -----------------------------------------------------
    def choose_folder():
        path = filedialog.askdirectory(title="选择漫画文件夹")
        if path:
            open_path(path)

    def choose_archive():
        path = filedialog.askopenfilename(
            title="选择漫画压缩包", filetypes=[("CBZ/ZIP", "*.cbz *.zip"), ("All", "*.*")]
        )
        if path:
            open_path(path)

    def on_open_url():
        open_remote(url_var.get())

    def clear_cache():
        removed = 0
        for f in os.listdir(cache_dir):
            if f.endswith(".webp"):
                try:
                    os.remove(os.path.join(cache_dir, f))
                    removed += 1
                except Exception:
                    pass
        state["finals"].clear()
        state["previews"].clear()
        if state["pages"]:
            state["book_gen"] = worker.set_book(state["pages"])
            show_page(state["index"])
        status_var.set(f"已清理 {removed} 个缓存文件")

    def on_model_change(_event=None):
        sel = model_var.get()
        state["manual_model"] = None if sel.startswith("自动") else models[model_paths.index(sel) - 1]
        if state["pages"]:
            state["finals"].clear()
            state["book_gen"] = worker.set_book(state["pages"])
            show_page(state["index"])

    def on_compare():
        state["show_original"] = compare_var.get()
        redraw()

    def on_toggle_scroll():
        redraw(reset_scroll=True)

    def on_wheel(event):
        if scroll_mode_var.get():
            canvas.yview_scroll(int(-event.delta / 120) * 3, "units")
            on_scroll()

    # ---- toolbar widgets -----------------------------------------------------
    tk.Button(toolbar, text="浏览漫画", command=lambda: open_site_browser(), bg="#2d5a8a", fg="white").pack(side="left", padx=(4, 4), pady=4)
    tk.Button(toolbar, text="打开文件夹", command=choose_folder).pack(side="left", padx=4, pady=4)
    tk.Button(toolbar, text="打开 CBZ", command=choose_archive).pack(side="left", padx=4, pady=4)

    url_entry = tk.Entry(toolbar, textvariable=url_var, width=46)
    url_entry.pack(side="left", padx=(10, 2), pady=4)
    url_entry.bind("<Return>", lambda e: on_open_url())
    tk.Button(toolbar, text="打开链接", command=on_open_url).pack(side="left", padx=2, pady=4)

    prev_btn = tk.Button(toolbar, text="上一话", state="disabled",
                         command=lambda: state["chapter"] and state["chapter"].get("prev") and open_remote(state["chapter"]["prev"]))
    prev_btn.pack(side="left", padx=(8, 2), pady=4)
    next_btn = tk.Button(toolbar, text="下一话", state="disabled",
                         command=lambda: state["chapter"] and state["chapter"].get("next") and open_remote(state["chapter"]["next"]))
    next_btn.pack(side="left", padx=2, pady=4)

    ttk.Checkbutton(toolbar, text="连续滚动", variable=scroll_mode_var, command=on_toggle_scroll).pack(
        side="left", padx=(10, 2)
    )
    ttk.Checkbutton(toolbar, text="显示原图", variable=compare_var, command=on_compare).pack(side="left", padx=2)

    model_paths = ["自动 (黑白→MangaJaNai / 彩色→Illustration)"] + [
        os.path.relpath(m, packs_dir) if packs_dir else os.path.basename(m) for m in models
    ]
    model_box = ttk.Combobox(toolbar, textvariable=model_var, values=model_paths, width=44, state="readonly")
    model_box.pack(side="left", padx=8)
    model_box.bind("<<ComboboxSelected>>", on_model_change)
    tk.Button(toolbar, text="清理缓存", command=clear_cache).pack(side="left", padx=4)

    info_label = tk.Label(toolbar, textvariable=info_var, bg="#1b1b1b", fg="#cccccc")
    info_label.pack(side="right", padx=8)

    # ---- bindings -------------------------------------------------------------
    canvas.bind("<Configure>", lambda e: redraw())
    canvas.bind_all("<MouseWheel>", on_wheel)
    canvas.bind("<Button-1>", lambda e: canvas.focus_set())
    root.bind("<Right>", lambda e: show_page(state["index"] + 1))
    root.bind("<space>", lambda e: show_page(state["index"] + 1))
    root.bind("<Page_Down>", lambda e: show_page(state["index"] + 1))
    root.bind("<Left>", lambda e: show_page(state["index"] - 1))
    root.bind("<BackSpace>", lambda e: show_page(state["index"] - 1))
    root.bind("<Page_Up>", lambda e: show_page(state["index"] - 1))
    root.bind("<Home>", lambda e: show_page(0))
    root.bind("<End>", lambda e: show_page(len(state["pages"]) - 1))
    root.bind("<Escape>", lambda e: root.quit())

    def on_close():
        worker.stop()
        root.destroy()

    root.protocol("WM_DELETE_WINDOW", on_close)

    status_var.set(f"推理设备: {engine.device_name}  ({engine.device_vram // (1024**3)} GB)  缓存: {cache_dir}")
    root.after(30, poll_queue)

    if initial_path:
        if initial_path.startswith("http://") or initial_path.startswith("https://"):
            root.after(100, lambda: open_remote(initial_path))
        else:
            root.after(100, lambda: open_path(initial_path))

    root.mainloop()
    worker.stop()
    engine.close()


if __name__ == "__main__":
    run_gui(sys.argv[1] if len(sys.argv) > 1 else None)