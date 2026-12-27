"""MangaJaNai 在线超分服务（配合浏览器扩展/油猴脚本使用）

浏览器里的阅读页把原图 URL 发给本服务，服务下载原图、调用 aji.dll 超分、
写磁盘缓存（与本地阅读器共用），再把超分后的 webp 返回给页面替换显示。

用法:
    python server.py [--port 18765]

接口:
    GET /health                          服务状态 JSON
    GET /upscale?url=<图片URL>           超分并返回 webp 图片
    GET /upscale?url=<图片URL>&prefetch=1 仅后台预取（立即返回 202）
    POST /upscale                        请求体为原始图片字节，返回 webp
    GET /sync                            获取已保存的设备收藏与浏览记录快照
    POST /sync                           合并并保存设备收藏与浏览记录，返回合并结果
    GET /test                            简单测试页
"""

import argparse
import ctypes
import hashlib
import heapq
import io
import ipaddress
import json
import os
import re
import socket
import sys
import threading
import time
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from collections import OrderedDict
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from PIL import Image

import reader

DEFAULT_PORT = 18765
MAX_DOWNLOAD_BYTES = 150 * 1024 * 1024
MAX_INPUT_PIXELS = 200_000_000
URL_CACHE_LIMIT = 48
CACHE_MAX_FILES = 100
IDLE_UNLOAD_SECONDS = 600
MAX_PREFETCH_ATTEMPTS = 2
PREFETCH_DOWNLOAD_TIMEOUT = 10

# 允许本服务代下载的图片域名（防止被任意网页当作代理）
ALLOWED_IMAGE_SUFFIXES = (
    "mangafunb.fun",
    "mangafuna.xyz",
    "rsc.cdn77.org",
    "manga-copy.com",
    "mangacopy.com",
    "copymanga.tv",
    "copy-manga.com",
)

USER_AGENT = (
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
    "(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
)
REFERER = "https://www.manga-copy.com/"

DEFAULT_SOURCE_PROFILES_FILE = os.path.join(
    os.path.dirname(os.path.abspath(__file__)), "source_profiles.json"
)
SOURCE_PROFILES_FILE = os.environ.get("KIRA_SOURCE_PROFILES") or DEFAULT_SOURCE_PROFILES_FILE
_SOURCE_PROFILES_LOCK = threading.Lock()
_SOURCE_PROFILES_CACHE = {"path": None, "mtime": None, "sources": []}
_SOURCE_PROFILES_LOGGED = None


SERVER_LOG_FILE = os.environ.get("LUOBO_SERVER_LOG", "").strip()
_LOG_LOCK = threading.Lock()


def log(*args):
    line = f"{time.strftime('%H:%M:%S')} {' '.join(str(a) for a in args)}"
    if SERVER_LOG_FILE:
        try:
            with _LOG_LOCK:
                with open(SERVER_LOG_FILE, "a", encoding="utf-8") as f:
                    f.write(line + "\n")
        except OSError:
            pass
    try:
        print(line, flush=True)
    except OSError:
        pass


def _load_source_profiles() -> list[dict]:
    """读取源图片配置（按文件 mtime 热更新）；格式：
    {"sources": [{"id": "demo", "imageHosts": ["example.com"],
                  "imageReferer": "https://example.com/",
                  "headers": {"User-Agent": "..."}}]}
    """
    global _SOURCE_PROFILES_LOGGED
    path = SOURCE_PROFILES_FILE
    try:
        mtime = os.path.getmtime(path)
    except OSError:
        mtime = None
    with _SOURCE_PROFILES_LOCK:
        cache = _SOURCE_PROFILES_CACHE
        if cache["path"] == path and cache["mtime"] == mtime:
            return list(cache["sources"])
        sources = []
        if mtime is not None:
            try:
                with open(path, "r", encoding="utf-8") as f:
                    data = json.load(f)
                raw_sources = data.get("sources") if isinstance(data, dict) else data
                if isinstance(raw_sources, list):
                    for raw in raw_sources:
                        if not isinstance(raw, dict):
                            continue
                        source_id = str(raw.get("id") or raw.get("name") or "").strip()
                        raw_hosts = raw.get("imageHosts")
                        if raw_hosts is None:
                            raw_hosts = raw.get("imageHostSuffixes")
                        if not isinstance(raw_hosts, list):
                            raw_hosts = []
                        suffixes = []
                        for item in raw_hosts:
                            suffix = str(item).strip().lower().lstrip(".")
                            if suffix:
                                suffixes.append(suffix)
                        headers = {}
                        raw_headers = raw.get("headers")
                        if isinstance(raw_headers, dict):
                            for key, value in raw_headers.items():
                                if isinstance(key, str) and isinstance(value, (str, int, float)):
                                    headers[key] = str(value)
                        referer = raw.get("imageReferer") or raw.get("referer")
                        if isinstance(referer, str) and referer.strip():
                            headers.setdefault("Referer", referer.strip())
                        if source_id and suffixes:
                            sources.append(
                                {"id": source_id, "suffixes": suffixes, "headers": headers}
                            )
            except Exception as ex:  # noqa: BLE001
                log("源配置读取失败，仅使用内置图片域名:", ex)
        cache["path"] = path
        cache["mtime"] = mtime
        cache["sources"] = sources
        if mtime is not None and sources and _SOURCE_PROFILES_LOGGED != (path, mtime):
            _SOURCE_PROFILES_LOGGED = (path, mtime)
            log("已加载源图片配置:", ", ".join(source["id"] for source in sources))
        return list(sources)


def _all_allowed_image_suffixes() -> list[str]:
    suffixes = list(ALLOWED_IMAGE_SUFFIXES)
    for source in _load_source_profiles():
        for suffix in source["suffixes"]:
            if suffix not in suffixes:
                suffixes.append(suffix)
    return suffixes


def _match_source_profile(url: str):
    try:
        host = (urllib.parse.urlsplit(url).hostname or "").lower()
    except ValueError:
        return None
    if not host:
        return None
    for source in _load_source_profiles():
        for suffix in source["suffixes"]:
            if host == suffix or host.endswith("." + suffix):
                return source
    return None


def headers_for_url(url: str) -> dict:
    headers = {
        "User-Agent": USER_AGENT,
        "Referer": REFERER,
        "Accept": "image/avif,image/webp,image/apng,image/*,*/*;q=0.8",
    }
    profile = _match_source_profile(url)
    if profile:
        headers.update(profile["headers"])
    return headers


def cache_dir() -> str:
    d = os.path.join(os.environ.get("LOCALAPPDATA", str(Path.home())), "MangaJaNaiReader", "cache")
    os.makedirs(d, exist_ok=True)
    return d


def prune_cache(cdir: str, max_files: int = CACHE_MAX_FILES) -> int:
    """按修改时间保留最新的 max_files 张缓存图（超分图 .webp/.jpg 合并计上限，原图 raw 单独上限）。"""
    removed = 0
    for sub, suffixes in (
        (cdir, (".webp", ".jpg")),
        (os.path.join(cdir, "raw"), (".img",)),
    ):
        if not os.path.isdir(sub):
            continue
        entries = []
        try:
            for name in os.listdir(sub):
                if not name.endswith(suffixes):
                    continue
                path = os.path.join(sub, name)
                try:
                    entries.append((os.path.getmtime(path), path))
                except OSError:
                    pass
        except OSError:
            continue
        entries.sort(reverse=True)
        for _, path in entries[max_files:]:
            try:
                os.remove(path)
                removed += 1
                if sub == cdir:
                    _evict_url_cache_file(cdir, path)
            except OSError:
                pass
    return removed


def host_allowed(url: str) -> bool:
    try:
        u = urllib.parse.urlsplit(url)
    except ValueError:
        return False
    if u.scheme not in ("http", "https") or not u.hostname:
        return False
    host = u.hostname.lower()
    return any(host == s or host.endswith("." + s) for s in _all_allowed_image_suffixes())


class UrlCache:
    def __init__(self, limit: int = URL_CACHE_LIMIT):
        self.limit = limit
        self.data: OrderedDict[str, bytes] = OrderedDict()
        self.lock = threading.Lock()

    def get(self, url: str):
        with self.lock:
            if url in self.data:
                self.data.move_to_end(url)
                return self.data[url]
        return None

    def put(self, url: str, data: bytes):
        with self.lock:
            self.data[url] = data
            self.data.move_to_end(url)
            while len(self.data) > self.limit:
                self.data.popitem(last=False)


url_cache = UrlCache()


IMAGE_PROXY_ARG = None  # None=自动探测本机 7890 代理；""=禁用；其他=指定代理
_PROXY_CACHE = {"checked": 0.0, "proxy": None}


def _active_image_proxy() -> str | None:
    if IMAGE_PROXY_ARG is not None:
        return IMAGE_PROXY_ARG or None
    now = time.time()
    if now - _PROXY_CACHE["checked"] < 10.0:
        return _PROXY_CACHE["proxy"]
    _PROXY_CACHE["checked"] = now
    _PROXY_CACHE["proxy"] = None
    try:
        with socket.create_connection(("127.0.0.1", 7890), timeout=0.3):
            _PROXY_CACHE["proxy"] = "http://127.0.0.1:7890"
    except OSError:
        pass
    return _PROXY_CACHE["proxy"]


def _urlopen_with(url: str, headers: dict, proxy: str | None, timeout: int = 30):
    req = urllib.request.Request(url, headers=headers)
    opener = urllib.request.build_opener(
        urllib.request.ProxyHandler({"http": proxy, "https": proxy} if proxy else {})
    )
    return opener.open(req, timeout=timeout)


_DL_LOCK = threading.Lock()
_DL_INFLIGHT: dict[str, threading.Event] = {}


class _PriorityGate:
    """同一时间只允许一个 CDN 下载；等待者按 priority 排序（0 当前页优先于 1 预取）。"""

    def __init__(self):
        self.cond = threading.Condition()
        self.busy = False
        self.waiters: list = []
        self.seq = 0

    def acquire(self, priority: int):
        with self.cond:
            self.seq += 1
            token = (priority, self.seq)
            heapq.heappush(self.waiters, token)
            while self.busy or self.waiters[0] != token:
                self.cond.wait()
            heapq.heappop(self.waiters)
            self.busy = True

    def release(self):
        with self.cond:
            self.busy = False
            self.cond.notify_all()


_CDN_GATE = _PriorityGate()
_RANGE_POOL = ThreadPoolExecutor(max_workers=6, thread_name_prefix="range-dl")


def _download_single(url: str, headers: dict, proxy: str | None, timeout: int = 30) -> bytes:
    with _urlopen_with(url, headers, proxy, timeout) as resp:
        return resp.read(MAX_DOWNLOAD_BYTES + 1)


def _download_ranged(
    url: str,
    headers: dict,
    proxy: str | None,
    timeout: int = 30,
    allow_single_fallback: bool = True,
) -> bytes:
    """第一段 Range 拿到总长度后，剩余部分用 3 个连接并发下载。
    高优先级当前页失败时回退整包下载；低优先级预取直接失败交给上层有限重试。"""
    first_headers = dict(headers)
    first_headers["Range"] = "bytes=0-65535"
    try:
        with _urlopen_with(url, first_headers, proxy, timeout) as resp:
            if resp.status != 206:
                return resp.read(MAX_DOWNLOAD_BYTES + 1)
            content_range = resp.headers.get("Content-Range") or ""
            match = re.search(r"/(\d+)\s*$", content_range)
            first = resp.read(65537)
            if not match:
                rest = resp.read(MAX_DOWNLOAD_BYTES + 1)
                return first + rest
            total = int(match.group(1))
            if total <= 65536:
                rest = resp.read(MAX_DOWNLOAD_BYTES + 1)
                return first + rest
            if total > MAX_DOWNLOAD_BYTES:
                raise ValueError("图片过大")
            if len(first) != 65536:
                if allow_single_fallback:
                    return _download_single(url, headers, proxy, timeout)
                raise RuntimeError("range short first")
            remaining = total - len(first)
            parts_n = 3
            chunk = (remaining + parts_n - 1) // parts_n
            ranges = []
            pos = len(first)
            for _ in range(parts_n):
                if pos >= total:
                    break
                end = min(total - 1, pos + chunk - 1)
                ranges.append((pos, end))
                pos = end + 1

            def fetch_part(rng):
                part_headers = dict(headers)
                part_headers["Range"] = f"bytes={rng[0]}-{rng[1]}"
                with _urlopen_with(url, part_headers, proxy, timeout) as r:
                    if r.status != 206:
                        raise RuntimeError(f"range status {r.status}")
                    part = r.read(rng[1] - rng[0] + 1)
                if len(part) != rng[1] - rng[0] + 1:
                    raise RuntimeError("range short")
                return part

            futures = [_RANGE_POOL.submit(fetch_part, rng) for rng in ranges]
            tail = [f.result() for f in futures]
            data = first + b"".join(tail)
            if len(data) != total:
                raise RuntimeError("range mismatch")
            return data
    except ValueError:
        raise
    except Exception:
        if not allow_single_fallback:
            raise
        return _download_single(url, headers, proxy, timeout)


def fetch_remote_image(url: str, priority: int = 0) -> bytes:
    if not host_allowed(url):
        raise ValueError("不允许的图片域名")
    cached = url_cache.get(url)
    if cached is not None:
        return cached

    # 同一 URL 的并发请求只下载一次（singleflight）。
    while True:
        cached = url_cache.get(url)
        if cached is not None:
            return cached
        with _DL_LOCK:
            event = _DL_INFLIGHT.get(url)
            if event is None:
                event = threading.Event()
                _DL_INFLIGHT[url] = event
                owner = True
            else:
                owner = False
        if not owner:
            event.wait(timeout=60)
            cached = url_cache.get(url)
            if cached is not None:
                return cached
            continue

        headers = headers_for_url(url)
        proxy = _active_image_proxy()
        last_error = None
        modes = [(proxy, "proxy")] if proxy else []
        modes.append((None, "direct"))
        timeout = PREFETCH_DOWNLOAD_TIMEOUT if priority > 0 else 30
        try:
            data = None
            # 每个下载模式单独占用/释放 CDN 门，慢代理失败后当前页请求可插队。
            for chosen, _label in modes:
                try:
                    _CDN_GATE.acquire(priority)
                    try:
                        cached = url_cache.get(url)
                        if cached is not None:
                            return cached
                        data = _download_ranged(
                            url,
                            headers,
                            chosen,
                            timeout=timeout,
                            allow_single_fallback=priority == 0,
                        )
                        if data:
                            break
                    finally:
                        _CDN_GATE.release()
                except Exception as ex:  # noqa: BLE001
                    last_error = ex
                    if chosen is not None:
                        log(f"CDN 代理下载失败，回退直连: {ex}")
                        continue
                    raise
            if data is None:
                raise last_error or RuntimeError("图片下载失败")
            if len(data) > MAX_DOWNLOAD_BYTES:
                raise ValueError("图片过大")
            if len(data) < 32:
                raise ValueError("图片内容为空")
            url_cache.put(url, data)
            return data
        finally:
            with _DL_LOCK:
                _DL_INFLIGHT.pop(url, None)
            event.set()


def decode_image(data: bytes) -> Image.Image:
    img = Image.open(io.BytesIO(data))
    img.load()
    if img.width * img.height > MAX_INPUT_PIXELS:
        raise ValueError(f"图片像素过大: {img.width}x{img.height}")
    return img



OUTPUT_FORMAT_JPEG = "jpeg"
OUTPUT_FORMAT_WEBP = "webp"
_TAILSCALE_V4_NET = ipaddress.ip_network("100.64.0.0/10")
_RFC1918_NETS = (
    ipaddress.ip_network("10.0.0.0/8"),
    ipaddress.ip_network("172.16.0.0/12"),
    ipaddress.ip_network("192.168.0.0/16"),
)


def _is_lan_or_loopback_ip(ip_str: str | None) -> bool:
    if not ip_str:
        return False
    try:
        addr = ipaddress.ip_address(ip_str.strip())
    except ValueError:
        return False
    if isinstance(addr, ipaddress.IPv6Address) and addr.ipv4_mapped is not None:
        addr = addr.ipv4_mapped
    if addr.is_loopback:
        return True
    if isinstance(addr, ipaddress.IPv4Address):
        if addr in _TAILSCALE_V4_NET:
            return False
        return any(addr in net for net in _RFC1918_NETS)
    return bool(addr.is_link_local)


def _resolve_output_format(raw: str | None, client_ip: str | None = None) -> str:
    val = (raw or "").strip().lower()
    if val in ("jpg", "jpeg"):
        return OUTPUT_FORMAT_JPEG
    if val == "webp":
        return OUTPUT_FORMAT_WEBP
    return OUTPUT_FORMAT_JPEG if _is_lan_or_loopback_ip(client_ip) else OUTPUT_FORMAT_WEBP


def _format_ext(fmt: str) -> str:
    return ".jpg" if fmt == OUTPUT_FORMAT_JPEG else ".webp"


def _format_content_type(fmt: str) -> str:
    return "image/jpeg" if fmt == OUTPUT_FORMAT_JPEG else "image/webp"


def _encode_upscaled_image(img: Image.Image, fmt: str) -> bytes:
    buf = io.BytesIO()
    if fmt == OUTPUT_FORMAT_JPEG:
        target = img if img.mode in ("L", "RGB") else img.convert("RGB")
        target.save(buf, "JPEG", quality=92, optimize=False)
    else:
        img.save(buf, "WEBP", quality=88, method=0)
    return buf.getvalue()


_URL_CACHE_INDEX_LOCK = threading.Lock()
_URL_CACHE_INDEX_DIR: str | None = None
_URL_CACHE_INDEX: dict[tuple[str, str], str] = {}


def _url_cache_key(url: str) -> str:
    return "u" + hashlib.sha1(url.encode("utf-8")).hexdigest()


def _extract_url_cache_key(filename: str) -> tuple[str, str] | None:
    if not filename.startswith("u"):
        return None
    if filename.endswith(".webp"):
        fmt = OUTPUT_FORMAT_WEBP
    elif filename.endswith(".jpg"):
        fmt = OUTPUT_FORMAT_JPEG
    else:
        return None
    sep = filename.find("_")
    if sep <= 1:
        return None
    return (filename[:sep], fmt)


def _ensure_url_cache_index(cdir: str) -> None:
    global _URL_CACHE_INDEX_DIR
    with _URL_CACHE_INDEX_LOCK:
        if _URL_CACHE_INDEX_DIR == cdir:
            return
        best: dict[tuple[str, str], tuple[float, str]] = {}
        try:
            for name in os.listdir(cdir):
                key = _extract_url_cache_key(name)
                if not key:
                    continue
                candidate = os.path.join(cdir, name)
                try:
                    mtime = os.path.getmtime(candidate)
                except OSError:
                    continue
                prev = best.get(key)
                if prev is None or mtime > prev[0]:
                    best[key] = (mtime, candidate)
        except OSError:
            pass
        _URL_CACHE_INDEX.clear()
        for key, (_mtime, path) in best.items():
            _URL_CACHE_INDEX[key] = path
        _URL_CACHE_INDEX_DIR = cdir


def _record_url_cache_file(cdir: str, cache_file: str) -> None:
    key = _extract_url_cache_key(os.path.basename(cache_file))
    if not key:
        return
    with _URL_CACHE_INDEX_LOCK:
        if _URL_CACHE_INDEX_DIR == cdir:
            _URL_CACHE_INDEX[key] = cache_file


def _evict_url_cache_file(cdir: str, cache_file: str) -> None:
    key = _extract_url_cache_key(os.path.basename(cache_file))
    if not key:
        return
    with _URL_CACHE_INDEX_LOCK:
        if _URL_CACHE_INDEX_DIR == cdir and _URL_CACHE_INDEX.get(key) == cache_file:
            _URL_CACHE_INDEX.pop(key, None)


def _find_url_cache_file(cdir: str, url: str, fmt: str = OUTPUT_FORMAT_WEBP) -> str | None:
    _ensure_url_cache_index(cdir)
    url_key = _url_cache_key(url)
    # 请求 jpeg 但未命中时，直接复用旧版同页 .webp 缓存，避免冷重算。
    fmts = (fmt, OUTPUT_FORMAT_WEBP) if fmt == OUTPUT_FORMAT_JPEG else (fmt,)
    for candidate_fmt in fmts:
        key = (url_key, candidate_fmt)
        with _URL_CACHE_INDEX_LOCK:
            candidate = _URL_CACHE_INDEX.get(key)
        if candidate and os.path.isfile(candidate):
            return candidate
        if candidate:
            with _URL_CACHE_INDEX_LOCK:
                if _URL_CACHE_INDEX.get(key) == candidate:
                    _URL_CACHE_INDEX.pop(key, None)
    return None


class Job:
    __slots__ = (
        "key", "image", "model_path", "gray", "priority", "cache_file",
        "output_format", "event", "cancel_event", "result", "info", "error",
        "done", "prefetch_url", "dropped",
    )

    def __init__(
        self,
        key,
        image,
        model_path,
        gray,
        priority,
        cache_file,
        prefetch_url=None,
        output_format: str = OUTPUT_FORMAT_WEBP,
    ):
        self.key = key
        self.image = image
        self.model_path = model_path
        self.gray = gray
        self.priority = priority
        self.cache_file = cache_file
        self.output_format = output_format
        self.event = threading.Event()
        self.cancel_event = threading.Event()
        self.result = None
        self.info = None
        self.error = None
        self.done = False
        self.prefetch_url = prefetch_url
        self.dropped = False


class UpscaleService:
    """单工作线程串行占用 GPU；普通请求优先，预取请求可被打断重排。"""

    def __init__(self, engine, pack_models: list[str], cdir: str, warmup_paths: list[str] | None = None):
        self.engine = engine
        self.models = pack_models
        self.cache_dir = cdir
        self.cond = threading.Condition()
        self.heap: list = []
        self.seq = 0
        self.pending: dict[str, Job] = {}
        self.current: Job | None = None
        self._warmup_paths = warmup_paths or []
        self.prefetch_cond = threading.Condition()
        self._prefetch_targets: list[str] = []
        self._prefetch_format: str = OUTPUT_FORMAT_JPEG
        self._prefetch_done: set[str] = set()
        self._prefetch_failed: dict[str, int] = {}
        self._prefetch_retry_after: dict[str, float] = {}
        self._prune_lock = threading.Lock()
        self._writes_since_prune = 0
        self._prune_running = False
        self._last_activity = time.monotonic()
        self._encode_pool = ThreadPoolExecutor(
            max_workers=2, thread_name_prefix="upscale_encode"
        )
        self.thread = threading.Thread(target=self._run, daemon=True)
        self.thread.start()
        self.prefetch_thread = threading.Thread(target=self._prefetch_run, daemon=True)
        self.prefetch_thread.start()

    def set_prefetch_batch(
        self, urls: list[str], output_format: str = OUTPUT_FORMAT_WEBP
    ) -> dict:
        """客户端发来的是当前预取快照：保留仍在窗口内的进度，删除过期项，
        正在进行的下载只要 URL 仍在窗口内就不会被丢弃。"""
        incoming = list(dict.fromkeys(urls))[:8]
        wanted = set(incoming)
        with self.prefetch_cond:
            fmt_changed = self._prefetch_format != output_format
            self._prefetch_format = output_format
            self._prefetch_targets = incoming
            if fmt_changed:
                self._prefetch_done.clear()
            else:
                self._prefetch_done = {u for u in self._prefetch_done if u in wanted}
            self._prefetch_failed = {
                u: c for u, c in self._prefetch_failed.items() if u in wanted
            }
            self._prefetch_retry_after = {
                u: t for u, t in self._prefetch_retry_after.items() if u in wanted
            }
            self.prefetch_cond.notify_all()
            stats = self._prefetch_stats_locked()
        self._drop_stale_prefetch_jobs(wanted)
        return stats

    def _prefetch_stats_locked(self) -> dict:
        total = len(self._prefetch_targets)
        done = 0
        failed = 0
        for url in self._prefetch_targets:
            if url in self._prefetch_done:
                done += 1
            elif self._prefetch_failed.get(url, 0) >= MAX_PREFETCH_ATTEMPTS:
                failed += 1
        return {
            "targets": total,
            "pending": max(0, total - done - failed),
            "done": done,
            "failed": failed,
        }

    def prefetch_stats(self) -> dict:
        with self.prefetch_cond:
            return self._prefetch_stats_locked()

    def _drop_stale_prefetch_jobs(self, wanted: set[str]):
        """移除已过期 URL 的预取 GPU 任务，避免旧页排在下一话首屏之前。"""
        with self.cond:
            if (
                self.current is not None
                and self.current.prefetch_url is not None
                and self.current.prefetch_url not in wanted
            ):
                self.current.dropped = True
                self.current.cancel_event.set()
                if self.pending.get(self.current.key) is self.current:
                    self.pending.pop(self.current.key, None)
            kept = []
            changed = False
            for item in self.heap:
                job = item[2]
                if job.prefetch_url is not None and job.prefetch_url not in wanted:
                    job.dropped = True
                    if self.pending.get(job.key) is job:
                        self.pending.pop(job.key, None)
                    job.done = True
                    job.event.set()
                    changed = True
                    continue
                kept.append(item)
            if changed:
                self.heap = kept
                heapq.heapify(self.heap)

    def _prefetch_run(self):
        while True:
            url = None
            with self.prefetch_cond:
                while url is None:
                    now = time.time()
                    next_ready = None
                    for candidate in self._prefetch_targets:
                        if candidate in self._prefetch_done:
                            continue
                        if self._prefetch_failed.get(candidate, 0) >= MAX_PREFETCH_ATTEMPTS:
                            continue
                        ready_at = self._prefetch_retry_after.get(candidate, 0.0)
                        if ready_at > now:
                            if next_ready is None or ready_at < next_ready:
                                next_ready = ready_at
                            continue
                        url = candidate
                        break
                    if url is None:
                        wait_s = (
                            5.0
                            if next_ready is None
                            else max(0.05, min(5.0, next_ready - time.time()))
                        )
                        self.prefetch_cond.wait(timeout=wait_s)
                prefetch_fmt = self._prefetch_format
            try:
                if _find_url_cache_file(self.cache_dir, url, prefetch_fmt) is not None:
                    with self.prefetch_cond:
                        if url in self._prefetch_targets:
                            self._prefetch_done.add(url)
                            self._prefetch_failed.pop(url, None)
                            self._prefetch_retry_after.pop(url, None)
                    continue
                data = fetch_remote_image(url, priority=1)
                with self.prefetch_cond:
                    if url not in self._prefetch_targets:
                        continue
                    prefetch_fmt = self._prefetch_format
                img = decode_image(data)
                self.process(
                    data,
                    img,
                    priority=1,
                    wait=False,
                    cache_key=_url_cache_key(url),
                    prefetch_url=url,
                    output_format=prefetch_fmt,
                )
                with self.prefetch_cond:
                    if url in self._prefetch_targets:
                        self._prefetch_done.add(url)
                        self._prefetch_failed.pop(url, None)
                        self._prefetch_retry_after.pop(url, None)
                log(f"预取入队 {url.rsplit('/', 1)[-1]}")
            except Exception as ex:  # noqa: BLE001
                with self.prefetch_cond:
                    if url not in self._prefetch_targets:
                        continue
                    attempts = self._prefetch_failed.get(url, 0) + 1
                    self._prefetch_failed[url] = attempts
                    if attempts < MAX_PREFETCH_ATTEMPTS:
                        self._prefetch_retry_after[url] = time.time() + 0.6 * attempts
                        will_retry = True
                    else:
                        self._prefetch_retry_after.pop(url, None)
                        will_retry = False
                if will_retry:
                    log(
                        f"预取失败，稍后重试({attempts}/{MAX_PREFETCH_ATTEMPTS})",
                        url.rsplit('/', 1)[-1],
                        ex,
                    )
                else:
                    log("预取失败，已放弃", url.rsplit('/', 1)[-1], ex)

    def _next_seq(self):
        self.seq += 1
        return self.seq

    def submit(
        self,
        key,
        image,
        model_path,
        gray,
        priority,
        cache_file,
        prefetch_url: str | None = None,
        output_format: str = OUTPUT_FORMAT_WEBP,
    ) -> Job:
        with self.cond:
            job = self.pending.get(key)
            if job is None:
                job = Job(
                    key,
                    image,
                    model_path,
                    gray,
                    priority,
                    cache_file,
                    prefetch_url,
                    output_format=output_format,
                )
                self.pending[key] = job
                heapq.heappush(self.heap, (priority, self._next_seq(), job))
                if priority == 0 and self.current is not None and self.current.priority > 0:
                    self.current.cancel_event.set()
                self.cond.notify_all()
            return job

    def process(
        self,
        data: bytes,
        img: Image.Image,
        priority: int = 0,
        wait: bool = True,
        cache_key: str | None = None,
        prefetch_url: str | None = None,
        output_format: str = OUTPUT_FORMAT_WEBP,
    ) -> dict:
        is_gray = reader.looks_grayscale(img)
        model_path = reader.pick_model(self.models, is_gray, img.size[1])
        if not model_path:
            return {
                "status": "nomodel",
                "data": data if wait else None,
                "model": None,
                "gray": is_gray,
                "format": output_format,
            }
        base_key = cache_key or hashlib.sha1(data).hexdigest()
        ext = _format_ext(output_format)
        model_base = os.path.basename(model_path)
        key = f"{base_key}_{model_base}_{output_format}"
        cache_file = os.path.join(self.cache_dir, f"{base_key}_{model_base}{ext}")
        cache_candidates = [(cache_file, output_format)]
        if output_format == OUTPUT_FORMAT_JPEG:
            legacy_webp = os.path.join(self.cache_dir, f"{base_key}_{model_base}.webp")
            cache_candidates.append((legacy_webp, OUTPUT_FORMAT_WEBP))

        for cand_path, cand_fmt in cache_candidates:
            if not os.path.isfile(cand_path):
                continue
            try:
                with open(cand_path, "rb") as f:
                    cached = f.read()
                if cached:
                    return {
                        "status": "cached",
                        "data": cached,
                        "model": model_path,
                        "gray": is_gray,
                        "format": cand_fmt,
                    }
            except OSError:
                pass

        job = self.submit(
            key,
            img,
            model_path,
            is_gray,
            priority,
            cache_file,
            prefetch_url,
            output_format=output_format,
        )
        if not wait:
            return {
                "status": "prefetch",
                "data": None,
                "model": model_path,
                "gray": is_gray,
                "format": output_format,
            }
        if not job.event.wait(timeout=300):
            raise TimeoutError("超分超时")
        if job.error is not None:
            raise job.error
        if job.result is None:
            raise RuntimeError("超分任务已取消")
        return {
            "status": "upscaled",
            "data": job.result,
            "model": model_path,
            "gray": is_gray,
            "info": job.info,
            "format": output_format,
        }

    def cancel_all(self) -> dict:
        with self.prefetch_cond:
            self._prefetch_targets = []
            self._prefetch_done.clear()
            self._prefetch_failed.clear()
            self._prefetch_retry_after.clear()
            self.prefetch_cond.notify_all()

        cancelled_current = False
        cancelled_queued = 0
        with self.cond:
            if self.current is not None:
                self.current.dropped = True
                self.current.cancel_event.set()
                cancelled_current = True
            for _pri, _seq, job in self.heap:
                if job.done:
                    continue
                job.dropped = True
                job.cancel_event.set()
                job.done = True
                if self.pending.get(job.key) is job:
                    self.pending.pop(job.key, None)
                job.event.set()
                cancelled_queued += 1
            self.heap.clear()
            self.cond.notify_all()
        return {
            "status": "cancelled",
            "cancelled_current": cancelled_current,
            "cancelled_queued": cancelled_queued,
        }

    def _finish_encode(self, job: Job, result_img: Image.Image, info) -> None:
        try:
            if not job.dropped:
                result = _encode_upscaled_image(result_img, job.output_format)
                tmp = f"{job.cache_file}.{threading.get_ident()}.tmp"
                with open(tmp, "wb") as f:
                    f.write(result)
                os.replace(tmp, job.cache_file)
                _record_url_cache_file(self.cache_dir, job.cache_file)
                self._schedule_prune()
                job.result = result
                job.info = info
        except Exception as ex:  # noqa: BLE001
            job.error = ex
        finally:
            with self.cond:
                job.done = True
                if self.pending.get(job.key) is job:
                    self.pending.pop(job.key, None)
                job.event.set()
                self.cond.notify_all()

    def _run(self):
        for path in self._warmup_paths:
            try:
                self.engine.load_model(path)
                log(f"预热模型 {os.path.basename(path)}")
            except Exception as ex:  # noqa: BLE001
                log("预热模型失败", path, ex)
        while True:
            should_unload = False
            job = None
            with self.cond:
                while not self.heap:
                    if self.engine.models:
                        remaining = IDLE_UNLOAD_SECONDS - (
                            time.monotonic() - self._last_activity
                        )
                        if remaining <= 0:
                            should_unload = True
                            break
                        self.cond.wait(timeout=remaining)
                    else:
                        self.cond.wait()
                if not should_unload:
                    _pri, _seq, job = heapq.heappop(self.heap)
                    if self.pending.get(job.key) is not job or job.done:
                        continue
                    self.current = job
                    self._last_activity = time.monotonic()

            if should_unload:
                released = self.engine.release_all_models()
                if released > 0:
                    log(
                        f"空闲超过 {IDLE_UNLOAD_SECONDS // 60} 分钟，已释放 {released} 个常驻模型以回收内存"
                    )
                continue

            cancelled = False
            result_img = None
            info = None
            try:
                if job.dropped:
                    cancelled = True
                else:
                    job.cancel_event.clear()
                    result_img, info = self.engine.upscale(
                        job.model_path, job.image, job.cancel_event, gray=job.gray
                    )
                    self._last_activity = time.monotonic()
                    if result_img is None or job.dropped:
                        cancelled = True
            except Exception as ex:  # noqa: BLE001
                job.error = ex

            if not cancelled and job.error is None and result_img is not None:
                with self.cond:
                    self.current = None
                    self.cond.notify_all()
                self._encode_pool.submit(self._finish_encode, job, result_img, info)
                continue

            with self.cond:
                self.current = None
                if cancelled and not job.dropped:
                    heapq.heappush(self.heap, (job.priority, self._next_seq(), job))
                else:
                    job.done = True
                    if self.pending.get(job.key) is job:
                        self.pending.pop(job.key, None)
                    job.event.set()
                self.cond.notify_all()

    def _schedule_prune(self):
        with self._prune_lock:
            self._writes_since_prune += 1
            if self._prune_running or self._writes_since_prune < 10:
                return
            self._writes_since_prune = 0
            self._prune_running = True

        def _worker():
            try:
                prune_cache(self.cache_dir)
            except Exception:
                pass
            finally:
                with self._prune_lock:
                    self._prune_running = False

        threading.Thread(target=_worker, daemon=True).start()


class Handler(BaseHTTPRequestHandler):
    server_version = "MangaJaNaiServer/0.1"
    protocol_version = "HTTP/1.1"
    timeout = 120

    def log_message(self, fmt, *args):
        log(fmt % args)

    def _cors(self):
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.send_header("Access-Control-Allow-Headers", "*")
        self.send_header("Access-Control-Allow-Private-Network", "true")
        self.send_header("Access-Control-Max-Age", "86400")

    def _send_bytes(self, code, data: bytes, content_type: str, extra: dict | None = None):
        try:
            self.send_response(code)
            self._cors()
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            if extra:
                for k, v in extra.items():
                    if v is not None:
                        self.send_header(k, str(v))
            self.end_headers()
            self.wfile.write(data)
        except (ConnectionError, OSError):
            self.close_connection = True

    def _send_json(self, code, obj):
        data = json.dumps(obj, ensure_ascii=False).encode("utf-8")
        self._send_bytes(code, data, "application/json; charset=utf-8")

    def do_OPTIONS(self):
        self.send_response(204)
        self._cors()
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_GET(self):
        parsed = urllib.parse.urlsplit(self.path)
        path = parsed.path
        params = urllib.parse.parse_qs(parsed.query)

        if path == "/health":
            self._send_json(200, self.server.health())
            return
        if path == "/sync":
            self._send_bytes(
                200,
                self.server.sync_store.snapshot_json_bytes(),
                "application/json; charset=utf-8",
            )
            return
        if path == "/test":
            self._send_bytes(200, TEST_PAGE.encode("utf-8"), "text/html; charset=utf-8")
            return
        if path == "/upscale":
            url = (params.get("url") or [None])[0]
            if not url:
                self._send_json(400, {"error": "缺少 url 参数"})
                return
            prefetch = (params.get("prefetch") or ["0"])[0] == "1"
            low_priority = (params.get("priority") or ["0"])[0] == "1"
            client_ip = self.client_address[0] if self.client_address else None
            output_format = _resolve_output_format((params.get("fmt") or [None])[0], client_ip)
            self._handle_upscale_url(
                url, prefetch, low_priority=low_priority, output_format=output_format
            )
            return
        self._send_json(404, {"error": "not found"})

    def do_POST(self):
        parsed = urllib.parse.urlsplit(self.path)
        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            length = 0
        if parsed.path == "/cancel":
            if 0 < length <= 65536:
                try:
                    self.rfile.read(length)
                except (ConnectionError, OSError):
                    pass
            stats = self.server.service.cancel_all()
            log(
                f"取消超分任务 current={stats['cancelled_current']} queued={stats['cancelled_queued']}"
            )
            self._send_json(200, stats)
            return
        if parsed.path == "/prefetch":
            if length <= 0 or length > 65536:
                self._send_json(400, {"error": "请求体无效"})
                return
            body = self.rfile.read(length)
            try:
                payload = json.loads(body.decode("utf-8"))
                raw_urls = payload.get("urls") if isinstance(payload, dict) else None
            except Exception:
                raw_urls = None
            if not isinstance(raw_urls, list):
                self._send_json(400, {"error": "缺少 urls 列表"})
                return
            clean = [str(u) for u in raw_urls if isinstance(u, str) and host_allowed(str(u))][:8]
            client_ip = self.client_address[0] if self.client_address else None
            raw_fmt = payload.get("format") if isinstance(payload, dict) else None
            output_format = _resolve_output_format(
                str(raw_fmt) if isinstance(raw_fmt, str) else None, client_ip
            )
            stats = self.server.service.set_prefetch_batch(clean, output_format=output_format)
            self._send_json(
                202,
                {"status": "queued", "count": len(clean), "prefetch": stats},
            )
            return
        if parsed.path == "/sync":
            if length <= 0 or length > 8 * 1024 * 1024:
                self._send_json(400, {"error": "同步请求体大小无效"})
                return
            body = self.rfile.read(length)
            try:
                payload = json.loads(body.decode("utf-8"))
            except Exception:
                self._send_json(400, {"error": "invalid_json"})
                return
            if not isinstance(payload, dict):
                self._send_json(400, {"error": "invalid_state"})
                return
            merged = self.server.sync_store.merge(payload)
            self._send_json(200, merged)
            log(
                f"同步(POST) 漫画收藏={len(merged.get('comicFavorites', []))} "
                f"小说收藏={len(merged.get('novelFavorites', []))} "
                f"漫画记录={len(merged.get('comicHistory', []))} "
                f"小说记录={len(merged.get('novelHistory', []))}"
            )
            return
        if parsed.path != "/upscale":
            self._send_json(404, {"error": "not found"})
            return
        if length <= 0 or length > MAX_DOWNLOAD_BYTES:
            self._send_json(400, {"error": "图片大小无效"})
            return
        data = self.rfile.read(length)
        params = urllib.parse.parse_qs(parsed.query)
        low_priority = (params.get("priority") or ["0"])[0] == "1"
        client_ip = self.client_address[0] if self.client_address else None
        output_format = _resolve_output_format((params.get("fmt") or [None])[0], client_ip)
        self._handle_bytes(data, priority=1 if low_priority else 0, output_format=output_format)

    def _handle_upscale_url(
        self,
        url: str,
        prefetch: bool,
        low_priority: bool = False,
        output_format: str = OUTPUT_FORMAT_WEBP,
    ):
        started = time.time()
        service = self.server.service
        url_hash = hashlib.sha1(url.encode("utf-8")).hexdigest()
        url_prefix = f"u{url_hash}_"
        url_key = f"u{url_hash}"
        # URL 维度缓存（O(1) 内存索引）：命中时连原图都不再下载，直接返回超分结果。
        cached_path = _find_url_cache_file(service.cache_dir, url, output_format)
        if cached_path and os.path.isfile(cached_path):
            try:
                with open(cached_path, "rb") as f:
                    cached_bytes = f.read()
                if cached_bytes:
                    try:
                        os.utime(cached_path, None)
                    except OSError:
                        pass
                    actual_fmt = (
                        OUTPUT_FORMAT_WEBP
                        if cached_path.lower().endswith(".webp")
                        else OUTPUT_FORMAT_JPEG
                    )
                    actual_ext = _format_ext(actual_fmt)
                    model_name = os.path.basename(cached_path)[len(url_prefix):-len(actual_ext)]
                    elapsed_ms = int((time.time() - started) * 1000)
                    if prefetch:
                        self._send_json(202, {"status": "cached", "model": model_name, "format": actual_fmt})
                        return
                    self._send_bytes(200, cached_bytes, _format_content_type(actual_fmt), {
                        "X-Upscale-Status": "cached",
                        "X-Upscale-Model": model_name,
                        "X-Upscale-Format": actual_fmt,
                        "X-Upscale-Ms": elapsed_ms,
                    })
                    log(f"超分 cached {actual_fmt} {model_name} ({elapsed_ms}ms) {url.rsplit('/', 1)[-1]}")
                    return
            except OSError:
                pass

        try:
            data = fetch_remote_image(
                url, priority=1 if (prefetch or low_priority) else 0
            )
        except Exception as ex:  # noqa: BLE001
            log("下载失败", url, ex)
            self._send_json(502, {"error": f"下载图片失败: {ex}"})
            return
        try:
            img = decode_image(data)
        except Exception as ex:  # noqa: BLE001
            log("解码失败", url, ex)
            self._send_json(422, {"error": f"解码图片失败: {ex}"})
            return

        try:
            res = service.process(
                data,
                img,
                priority=1 if (prefetch or low_priority) else 0,
                wait=not prefetch,
                cache_key=url_key,
                output_format=output_format,
            )
        except Exception as ex:  # noqa: BLE001
            log("超分失败", url, ex)
            self._send_json(500, {"error": f"超分失败: {ex}"})
            return

        elapsed_ms = int((time.time() - started) * 1000)
        model_name = os.path.basename(res["model"]) if res.get("model") else ""
        actual_fmt = res.get("format") or output_format
        if prefetch:
            self._send_json(202, {"status": res["status"], "model": model_name, "format": actual_fmt})
            log(f"预取 {res['status']} {actual_fmt} {img.size} -> {model_name} ({elapsed_ms}ms) {url.rsplit('/', 1)[-1]}")
            return

        payload = res["data"]
        if res["status"] == "nomodel":
            content_type = self._guess_type(data)
        else:
            content_type = _format_content_type(actual_fmt)
        extra = {
            "X-Upscale-Status": res["status"],
            "X-Upscale-Model": model_name,
            "X-Upscale-Gray": "1" if res.get("gray") else "0",
            "X-Upscale-Format": actual_fmt,
            "X-Upscale-Ms": elapsed_ms,
        }
        self._send_bytes(200, payload, content_type, extra)
        log(
            f"超分 {res['status']} {actual_fmt} {img.size} {'黑白' if res.get('gray') else '彩色'} "
            f"-> {model_name or '无模型'} ({elapsed_ms}ms) {url.rsplit('/', 1)[-1]}"
        )

    def _handle_bytes(
        self, data: bytes, priority: int = 0, output_format: str = OUTPUT_FORMAT_WEBP
    ):
        started = time.time()
        try:
            img = decode_image(data)
        except Exception as ex:  # noqa: BLE001
            self._send_json(422, {"error": f"解码图片失败: {ex}"})
            return
        try:
            res = self.server.service.process(
                data, img, priority=priority, wait=True, output_format=output_format
            )
        except Exception as ex:  # noqa: BLE001
            log("超分失败", ex)
            self._send_json(500, {"error": f"超分失败: {ex}"})
            return
        elapsed_ms = int((time.time() - started) * 1000)
        model_name = os.path.basename(res["model"]) if res.get("model") else ""
        actual_fmt = res.get("format") or output_format
        payload = res["data"]
        self._send_bytes(
            200,
            payload,
            _format_content_type(actual_fmt) if res["status"] != "nomodel" else self._guess_type(data),
            {
                "X-Upscale-Status": res["status"],
                "X-Upscale-Model": model_name,
                "X-Upscale-Gray": "1" if res.get("gray") else "0",
                "X-Upscale-Format": actual_fmt,
                "X-Upscale-Ms": elapsed_ms,
            },
        )
        log(f"超分(POST) {res['status']} {actual_fmt} {img.size} -> {model_name or '无模型'} ({elapsed_ms}ms)")

    @staticmethod
    def _guess_type(data: bytes) -> str:
        if data.startswith(b"\xff\xd8"):
            return "image/jpeg"
        if data.startswith(b"\x89PNG"):
            return "image/png"
        if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
            return "image/webp"
        if data[:6] in (b"GIF87a", b"GIF89a"):
            return "image/gif"
        return "application/octet-stream"


class DeviceSyncStore:
    """持久化合并电脑与手机的收藏及最近浏览记录，供 /sync 通道中转。"""

    HISTORY_LIMIT = 20

    def __init__(self, path: str):
        self.path = path
        self.lock = threading.Lock()
        self.state = self._load()

    @staticmethod
    def _empty_state() -> dict:
        return {
            "version": 1,
            "deviceId": "upscale-server",
            "comicFavorites": [],
            "novelFavorites": [],
            "comicHistory": [],
            "novelHistory": [],
        }

    def _load(self) -> dict:
        try:
            if os.path.isfile(self.path):
                with open(self.path, "r", encoding="utf-8") as f:
                    data = json.load(f)
                if isinstance(data, dict):
                    base = self._empty_state()
                    for key in ("comicFavorites", "novelFavorites", "comicHistory", "novelHistory"):
                        val = data.get(key)
                        if isinstance(val, list):
                            base[key] = val
                    return base
        except Exception as ex:  # noqa: BLE001
            log("读取同步快照失败，将使用空状态", ex)
        return self._empty_state()

    def _save(self):
        parent = os.path.dirname(self.path)
        if parent:
            os.makedirs(parent, exist_ok=True)
        tmp = self.path + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(self.state, f, ensure_ascii=False)
        os.replace(tmp, self.path)

    @staticmethod
    def _str(val) -> str:
        return str(val).strip() if val is not None else ""

    @staticmethod
    def _int_or_none(val):
        if isinstance(val, bool):
            return None
        if isinstance(val, int):
            return val
        if isinstance(val, float):
            return int(val)
        if isinstance(val, str):
            try:
                return int(val.strip())
            except ValueError:
                return None
        return None

    @classmethod
    def _merge_comic_fav_entry(cls, a: dict, b: dict) -> dict:
        a_comic = a.get("comic") if isinstance(a.get("comic"), dict) else {}
        b_comic = b.get("comic") if isinstance(b.get("comic"), dict) else {}
        a_upd = cls._str(a_comic.get("datetime_updated"))
        b_upd = cls._str(b_comic.get("datetime_updated"))
        newer, older = (b, a) if b_upd > a_upd else (a, b)
        merged = dict(newer)
        a_fav = cls._str(a.get("favoritedAt"))
        b_fav = cls._str(b.get("favoritedAt"))
        if a_fav and b_fav:
            merged["favoritedAt"] = min(a_fav, b_fav)
        else:
            merged["favoritedAt"] = a_fav or b_fav
        a_read_at = cls._str(a.get("lastReadAt"))
        b_read_at = cls._str(b.get("lastReadAt"))
        if b_read_at > a_read_at:
            merged["lastReadAt"] = b_read_at
            if b.get("readChapterName"):
                merged["readChapterName"] = b.get("readChapterName")
            if b.get("readChapterNumber") is not None:
                merged["readChapterNumber"] = b.get("readChapterNumber")
        elif a_read_at:
            merged["lastReadAt"] = a_read_at
            if a.get("readChapterName"):
                merged["readChapterName"] = a.get("readChapterName")
            if a.get("readChapterNumber") is not None:
                merged["readChapterNumber"] = a.get("readChapterNumber")
        else:
            a_num = cls._int_or_none(a.get("readChapterNumber")) or 0
            b_num = cls._int_or_none(b.get("readChapterNumber")) or 0
            if b_num > a_num:
                merged["readChapterNumber"] = b.get("readChapterNumber")
                if b.get("readChapterName"):
                    merged["readChapterName"] = b.get("readChapterName")
        a_tot = cls._int_or_none(a.get("totalChapters")) or 0
        b_tot = cls._int_or_none(b.get("totalChapters")) or 0
        if max(a_tot, b_tot) > 0:
            merged["totalChapters"] = max(a_tot, b_tot)
        merged["hasUpdate"] = bool(newer.get("hasUpdate") or older.get("hasUpdate"))
        return merged

    @classmethod
    def _merge_novel_fav_entry(cls, a: dict, b: dict) -> dict:
        a_book = a.get("book") if isinstance(a.get("book"), dict) else {}
        b_book = b.get("book") if isinstance(b.get("book"), dict) else {}
        a_upd = cls._str(a_book.get("datetime_updated"))
        b_upd = cls._str(b_book.get("datetime_updated"))
        newer = b if b_upd > a_upd else a
        merged = dict(newer)
        a_fav = cls._str(a.get("favoritedAt"))
        b_fav = cls._str(b.get("favoritedAt"))
        if a_fav and b_fav:
            merged["favoritedAt"] = min(a_fav, b_fav)
        else:
            merged["favoritedAt"] = a_fav or b_fav
        return merged

    @classmethod
    def _merge_history(cls, current: list, incoming: list, limit: int) -> list:
        by_key: dict[str, dict] = {}
        for source in (current, incoming):
            if not isinstance(source, list):
                continue
            for item in source:
                if not isinstance(item, dict):
                    continue
                pw = cls._str(item.get("pathWord"))
                if not pw:
                    continue
                existing = by_key.get(pw)
                if existing is None:
                    by_key[pw] = dict(item)
                else:
                    ex_t = cls._str(existing.get("updatedAt"))
                    in_t = cls._str(item.get("updatedAt"))
                    if in_t >= ex_t:
                        merged = dict(existing)
                        merged.update({k: v for k, v in item.items() if v not in (None, "")})
                        by_key[pw] = merged
        items = list(by_key.values())
        items.sort(key=lambda x: (cls._str(x.get("updatedAt")), cls._str(x.get("pathWord"))), reverse=True)
        return items[:limit]

    def snapshot(self) -> dict:
        with self.lock:
            return json.loads(json.dumps(self.state, ensure_ascii=False))

    def snapshot_json_bytes(self) -> bytes:
        with self.lock:
            return json.dumps(self.state, ensure_ascii=False).encode("utf-8")

    def merge(self, incoming: dict) -> dict:
        with self.lock:
            comic_map: dict[str, dict] = {}
            for source in (self.state.get("comicFavorites", []), incoming.get("comicFavorites", [])):
                if not isinstance(source, list):
                    continue
                for item in source:
                    if not isinstance(item, dict):
                        continue
                    comic = item.get("comic")
                    if not isinstance(comic, dict):
                        continue
                    pw = self._str(comic.get("path_word") or comic.get("pathWord"))
                    if not pw:
                        continue
                    existing = comic_map.get(pw)
                    comic_map[pw] = dict(item) if existing is None else self._merge_comic_fav_entry(existing, item)

            novel_map: dict[str, dict] = {}
            for source in (self.state.get("novelFavorites", []), incoming.get("novelFavorites", [])):
                if not isinstance(source, list):
                    continue
                for item in source:
                    if not isinstance(item, dict):
                        continue
                    book = item.get("book")
                    if not isinstance(book, dict):
                        continue
                    pw = self._str(book.get("path_word") or book.get("pathWord"))
                    if not pw:
                        continue
                    existing = novel_map.get(pw)
                    novel_map[pw] = dict(item) if existing is None else self._merge_novel_fav_entry(existing, item)

            comic_favs = list(comic_map.values())
            comic_favs.sort(
                key=lambda x: (
                    1 if x.get("hasUpdate") else 0,
                    self._str(x.get("lastReadAt")) or self._str(x.get("favoritedAt")),
                    self._str(x.get("favoritedAt")),
                ),
                reverse=True,
            )
            novel_favs = list(novel_map.values())
            novel_favs.sort(key=lambda x: self._str(x.get("favoritedAt")), reverse=True)

            self.state = {
                "version": 1,
                "deviceId": "upscale-server",
                "comicFavorites": comic_favs,
                "novelFavorites": novel_favs,
                "comicHistory": self._merge_history(
                    self.state.get("comicHistory", []),
                    incoming.get("comicHistory", []),
                    self.HISTORY_LIMIT,
                ),
                "novelHistory": self._merge_history(
                    self.state.get("novelHistory", []),
                    incoming.get("novelHistory", []),
                    self.HISTORY_LIMIT,
                ),
            }
            try:
                self._save()
            except Exception as ex:  # noqa: BLE001
                log("保存同步快照失败", ex)
            return json.loads(json.dumps(self.state, ensure_ascii=False))


class Server(ThreadingHTTPServer):
    daemon_threads = True
    # Windows 下 SO_REUSEADDR 允许多个进程同时绑定同一端口，会导致新请求被旧僵尸进程劫持。
    allow_reuse_address = os.name != "nt"

    def __init__(self, addr, service: UpscaleService, engine):
        super().__init__(addr, Handler)
        self.service = service
        self.engine = engine
        log_env = os.environ.get("LUOBO_SERVER_LOG", "").strip()
        sync_dir = os.path.dirname(os.path.abspath(log_env)) if log_env else os.path.dirname(os.path.abspath(__file__))
        self.sync_store = DeviceSyncStore(os.path.join(sync_dir, "device_sync_state.json"))

    def server_bind(self):
        if os.name == "nt" and hasattr(socket, "SO_EXCLUSIVEADDRUSE"):
            try:
                self.socket.setsockopt(
                    socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1
                )
            except OSError:
                pass
        super().server_bind()

    def health(self):
        with self.service.cond:
            queue_len = len(self.service.heap)
            current = self.service.current is not None
        try:
            cache_files = sum(
                1 for f in os.listdir(self.service.cache_dir) if f.endswith((".webp", ".jpg"))
            )
        except OSError:
            cache_files = 0
        return {
            "ok": True,
            "device": self.engine.device_name,
            "vram_gb": round(self.engine.device_vram / (1024**3), 1),
            "models": len(self.service.models),
            "queue": queue_len,
            "upscaling": current,
            "cache_files": cache_files,
            "prefetch": self.service.prefetch_stats(),
            "sync": True,
        }


TEST_PAGE = """<!doctype html>
<html lang="zh-CN">
<head><meta charset="utf-8"><title>MangaJaNai Server 测试</title>
<style>body{background:#181818;color:#ddd;font-family:sans-serif;padding:20px}
img{max-width:45vw;border:1px solid #444} .row{display:flex;gap:16px;align-items:flex-start}
button{padding:8px 14px;font-size:14px} pre{color:#8f8}</style></head>
<body>
<h2>MangaJaNai 本地超分服务测试</h2>
<p>点击按钮：服务端下载一张 CDN 图片 → aji.dll 超分 → 返回浏览器显示。</p>
<button id="run">测试超分</button>
<pre id="info"></pre>
<div class="row"><div><div>原图</div><img id="orig"></div><div><div>超分后</div><img id="up"></div></div>
<script>
const TEST_URL = "https://sh.mangafunb.fun/h/HAIBIANZHIYE/cover/1673192300.jpg.328x422.jpg";
document.getElementById("orig").src = TEST_URL;
document.getElementById("run").onclick = async () => {
  const info = document.getElementById("info");
  info.textContent = "处理中…";
  const t0 = performance.now();
  try {
    const res = await fetch("/upscale?url=" + encodeURIComponent(TEST_URL));
    if (!res.ok) throw new Error(await res.text());
    const blob = await res.blob();
    document.getElementById("up").src = URL.createObjectURL(blob);
    info.textContent = `OK ${res.headers.get("X-Upscale-Status")} model=${res.headers.get("X-Upscale-Model")} ` +
      `gray=${res.headers.get("X-Upscale-Gray")} server=${res.headers.get("X-Upscale-Ms")}ms total=${Math.round(performance.now()-t0)}ms`;
  } catch (e) {
    info.textContent = "失败: " + e;
  }
};
</script>
</body></html>
"""


def _wait_for_parent_exit(parent_pid: int) -> None:
    """阻塞直到指定父进程退出（Windows 优先使用内核 WaitForSingleObject，零 CPU 占用）。"""
    if parent_pid <= 0:
        return
    if os.name == "nt":
        from ctypes import wintypes

        SYNCHRONIZE = 0x00100000
        PROCESS_QUERY_LIMITED_INFORMATION = 0x1000
        INFINITE = 0xFFFFFFFF
        WAIT_OBJECT_0 = 0x00000000
        STILL_ACTIVE = 259
        ERROR_INVALID_PARAMETER = 87

        kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
        kernel32.OpenProcess.argtypes = [wintypes.DWORD, wintypes.BOOL, wintypes.DWORD]
        kernel32.OpenProcess.restype = wintypes.HANDLE
        kernel32.WaitForSingleObject.argtypes = [wintypes.HANDLE, wintypes.DWORD]
        kernel32.WaitForSingleObject.restype = wintypes.DWORD
        kernel32.GetExitCodeProcess.argtypes = [wintypes.HANDLE, ctypes.POINTER(wintypes.DWORD)]
        kernel32.GetExitCodeProcess.restype = wintypes.BOOL
        kernel32.CloseHandle.argtypes = [wintypes.HANDLE]
        kernel32.CloseHandle.restype = wintypes.BOOL

        handle = kernel32.OpenProcess(SYNCHRONIZE, False, int(parent_pid))
        if handle:
            try:
                res = kernel32.WaitForSingleObject(handle, INFINITE)
                if res == WAIT_OBJECT_0:
                    return
            finally:
                kernel32.CloseHandle(handle)
        elif ctypes.get_last_error() == ERROR_INVALID_PARAMETER:
            return

        # 兜底轮询（例如无 SYNCHRONIZE 权限时）
        while True:
            time.sleep(0.5)
            h = kernel32.OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, False, int(parent_pid))
            if not h:
                if ctypes.get_last_error() == ERROR_INVALID_PARAMETER:
                    return
                continue
            try:
                code = wintypes.DWORD(0)
                if kernel32.GetExitCodeProcess(h, ctypes.byref(code)) and code.value != STILL_ACTIVE:
                    return
            finally:
                kernel32.CloseHandle(h)
    else:
        while True:
            try:
                os.kill(parent_pid, 0)
            except ProcessLookupError:
                return
            except PermissionError:
                pass
            time.sleep(0.5)


def _start_parent_watchdog(parent_pid: int, state: dict, on_exit=None) -> threading.Thread | None:
    """启动守护线程监控父进程；父进程退出时立即取消推理并关闭服务。"""
    if parent_pid <= 0:
        return None

    def _watch():
        _wait_for_parent_exit(parent_pid)
        log(f"检测到主程序已退出 (PID={parent_pid})，自动关闭超分服务…")
        if on_exit is not None:
            on_exit()
            return
        # 硬超时兜底，避免 DirectML/aji.dll 释放阻塞导致残留
        hard_exit = threading.Timer(1.5, lambda: os._exit(0))
        hard_exit.daemon = True
        hard_exit.start()
        service = state.get("service")
        if service is not None:
            try:
                service.cancel_all()
            except Exception:
                pass
        server = state.get("server")
        if server is not None:
            try:
                server.shutdown()
                server.server_close()
            except Exception:
                pass
        engine = state.get("engine")
        if engine is not None:
            try:
                engine.close()
            except Exception:
                pass
        os._exit(0)

    t = threading.Thread(target=_watch, name="parent-watchdog", daemon=True)
    t.start()
    return t


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=DEFAULT_PORT)
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument(
        "--image-proxy",
        default=None,
        help="下载 CDN 原图时使用的代理；默认自动探测 127.0.0.1:7890，传 none 禁用",
    )
    ap.add_argument(
        "--parent-pid",
        type=int,
        default=0,
        help="监控父进程 PID，父进程退出时自动关闭超分服务",
    )
    args = ap.parse_args()
    global IMAGE_PROXY_ARG
    if args.image_proxy is not None:
        IMAGE_PROXY_ARG = "" if args.image_proxy.lower() in ("none", "off", "0") else args.image_proxy

    lifecycle_state: dict = {"service": None, "server": None, "engine": None}
    if args.parent_pid > 0:
        log(f"已启用父进程联动监控: PID={args.parent_pid}")
        _start_parent_watchdog(args.parent_pid, lifecycle_state)

    inference_dir = reader.find_inference_dir()
    packs_dir = reader.find_packs_dir()
    models = reader.list_models(packs_dir)
    if not models:
        raise RuntimeError("没有找到 .onnx 模型，请先完成 MangaJaNai 组件下载")
    log(f"推理目录: {inference_dir}")
    log(f"模型目录: {packs_dir}  ({len(models)} 个模型)")

    engine = reader.AjiEngine(inference_dir)
    lifecycle_state["engine"] = engine
    backend_name = {
        reader.AJI_IMG_TENSORRT: "CUDA/TensorRT",
        reader.AJI_IMG_VULKAN: "Vulkan",
        reader.AJI_IMG_DIRECTML: "DirectML",
    }.get(engine.backend, f"Backend({engine.backend})")
    log(f"推理设备: {engine.device_name} ({engine.device_vram // (1024**3)} GB)  后端: {backend_name}")

    cdir = cache_dir()
    pruned = prune_cache(cdir)
    log(f"缓存目录: {cdir}（上限 {CACHE_MAX_FILES} 张，启动清理 {pruned} 个旧文件）")
    # 全部模型改为按需懒加载 + 双槽位缓存（最多常驻 1 个黑白 + 1 个彩页），
    # 避免启动预热 7 个 1024x1024 DirectML 模型占用 ~31 GB 提交内存。
    service = UpscaleService(engine, models, cdir, warmup_paths=[])
    lifecycle_state["service"] = service
    server = Server((args.host, args.port), service, engine)
    lifecycle_state["server"] = server
    log(f"服务已启动: http://{args.host}:{args.port}/  (测试页: /test)")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        log("正在退出…")
    finally:
        server.server_close()
        engine.close()


if __name__ == "__main__":
    main()