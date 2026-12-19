"""MangaJaNai 在线超分服务（配合浏览器扩展/油猴脚本使用）

浏览器里的阅读页把原图 URL 发给本服务，服务下载原图、调用 aji.dll 超分、
写磁盘缓存（与本地阅读器共用），再把超分后的 webp 返回给页面替换显示。

用法:
    python server.py [--port 8765]

接口:
    GET /health                          服务状态 JSON
    GET /upscale?url=<图片URL>           超分并返回 webp 图片
    GET /upscale?url=<图片URL>&prefetch=1 仅后台预取（立即返回 202）
    POST /upscale                        请求体为原始图片字节，返回 webp
    GET /test                            简单测试页
"""

import argparse
import hashlib
import heapq
import io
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

DEFAULT_PORT = 8765
MAX_DOWNLOAD_BYTES = 150 * 1024 * 1024
MAX_INPUT_PIXELS = 200_000_000
URL_CACHE_LIMIT = 48
CACHE_MAX_FILES = 100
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
    """按修改时间保留最新的 max_files 张缓存图（webp 与原图 raw 各自上限）。"""
    removed = 0
    for sub, suffix in ((cdir, ".webp"), (os.path.join(cdir, "raw"), ".img")):
        if not os.path.isdir(sub):
            continue
        entries = []
        try:
            for name in os.listdir(sub):
                if not name.endswith(suffix):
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

            with ThreadPoolExecutor(max_workers=len(ranges)) as pool:
                tail = list(pool.map(fetch_part, ranges))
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



def _url_cache_key(url: str) -> str:
    return "u" + hashlib.sha1(url.encode("utf-8")).hexdigest()


def _find_url_cache_file(cache_dir: str, url: str) -> str | None:
    prefix = _url_cache_key(url) + "_"
    found = None
    try:
        for name in os.listdir(cache_dir):
            if name.startswith(prefix) and name.endswith(".webp"):
                candidate = os.path.join(cache_dir, name)
                if found is None or os.path.getmtime(candidate) > os.path.getmtime(found):
                    found = candidate
    except OSError:
        return None
    return found


class Job:
    __slots__ = (
        "key", "image", "model_path", "gray", "priority", "cache_file",
        "event", "cancel_event", "result", "info", "error", "done",
        "prefetch_url", "dropped",
    )

    def __init__(self, key, image, model_path, gray, priority, cache_file, prefetch_url=None):
        self.key = key
        self.image = image
        self.model_path = model_path
        self.gray = gray
        self.priority = priority
        self.cache_file = cache_file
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
        self._prefetch_done: set[str] = set()
        self._prefetch_failed: dict[str, int] = {}
        self._prefetch_retry_after: dict[str, float] = {}
        self.thread = threading.Thread(target=self._run, daemon=True)
        self.thread.start()
        self.prefetch_thread = threading.Thread(target=self._prefetch_run, daemon=True)
        self.prefetch_thread.start()

    def set_prefetch_batch(self, urls: list[str]) -> dict:
        """客户端发来的是当前预取快照：保留仍在窗口内的进度，删除过期项，
        正在进行的下载只要 URL 仍在窗口内就不会被丢弃。"""
        incoming = list(dict.fromkeys(urls))[:8]
        wanted = set(incoming)
        with self.prefetch_cond:
            self._prefetch_targets = incoming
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
            try:
                if _find_url_cache_file(self.cache_dir, url) is not None:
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
                img = decode_image(data)
                self.process(
                    data,
                    img,
                    priority=1,
                    wait=False,
                    cache_key=_url_cache_key(url),
                    prefetch_url=url,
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

    def submit(self, key, image, model_path, gray, priority, cache_file,
               prefetch_url: str | None = None) -> Job:
        with self.cond:
            job = self.pending.get(key)
            if job is None:
                job = Job(key, image, model_path, gray, priority, cache_file, prefetch_url)
                self.pending[key] = job
                heapq.heappush(self.heap, (priority, self._next_seq(), job))
                if priority == 0 and self.current is not None and self.current.priority > 0:
                    self.current.cancel_event.set()
                self.cond.notify_all()
            return job

    def process(self, data: bytes, img: Image.Image, priority: int = 0, wait: bool = True,
                cache_key: str | None = None, prefetch_url: str | None = None) -> dict:
        is_gray = reader.looks_grayscale(img)
        model_path = reader.pick_model(self.models, is_gray, img.size[1])
        if not model_path:
            return {"status": "nomodel", "data": data if wait else None, "model": None, "gray": is_gray}
        base_key = cache_key or hashlib.sha1(data).hexdigest()
        key = base_key + "_" + os.path.basename(model_path)
        cache_file = os.path.join(self.cache_dir, key + ".webp")

        if os.path.isfile(cache_file):
            try:
                with open(cache_file, "rb") as f:
                    cached = f.read()
                if cached:
                    return {"status": "cached", "data": cached, "model": model_path, "gray": is_gray}
            except OSError:
                pass

        job = self.submit(
            key, img, model_path, is_gray, priority, cache_file, prefetch_url
        )
        if not wait:
            return {"status": "prefetch", "data": None, "model": model_path, "gray": is_gray}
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
        }

    def _run(self):
        for path in self._warmup_paths:
            try:
                self.engine.load_model(path)
                log(f"预热模型 {os.path.basename(path)}")
            except Exception as ex:  # noqa: BLE001
                log("预热模型失败", path, ex)
        while True:
            with self.cond:
                while not self.heap:
                    self.cond.wait()
                _pri, _seq, job = heapq.heappop(self.heap)
                if self.pending.get(job.key) is not job or job.done:
                    continue
                self.current = job

            cancelled = False
            try:
                job.cancel_event.clear()
                result_img, info = self.engine.upscale(
                    job.model_path, job.image, job.cancel_event, gray=job.gray
                )
                if result_img is None:
                    cancelled = True
                else:
                    buf = io.BytesIO()
                    result_img.save(buf, "WEBP", quality=88, method=0)
                    result = buf.getvalue()
                    tmp = job.cache_file + ".tmp"
                    with open(tmp, "wb") as f:
                        f.write(result)
                    os.replace(tmp, job.cache_file)
                    try:
                        prune_cache(self.cache_dir)
                    except Exception:
                        pass
                    job.result = result
                    job.info = info
            except Exception as ex:  # noqa: BLE001
                job.error = ex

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
            self._handle_upscale_url(url, prefetch, low_priority=low_priority)
            return
        self._send_json(404, {"error": "not found"})

    def do_POST(self):
        parsed = urllib.parse.urlsplit(self.path)
        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            length = 0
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
            stats = self.server.service.set_prefetch_batch(clean)
            self._send_json(
                202,
                {"status": "queued", "count": len(clean), "prefetch": stats},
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
        self._handle_bytes(data, priority=1 if low_priority else 0)

    def _handle_upscale_url(self, url: str, prefetch: bool, low_priority: bool = False):
        started = time.time()
        service = self.server.service
        url_hash = hashlib.sha1(url.encode("utf-8")).hexdigest()
        url_prefix = f"u{url_hash}_"
        url_key = f"u{url_hash}"

        # URL 维度缓存：命中时连原图都不再下载，直接返回超分结果。
        cached_path = None
        try:
            for name in os.listdir(service.cache_dir):
                if name.startswith(url_prefix) and name.endswith(".webp"):
                    candidate = os.path.join(service.cache_dir, name)
                    if cached_path is None or os.path.getmtime(candidate) > os.path.getmtime(cached_path):
                        cached_path = candidate
        except OSError:
            cached_path = None
        if cached_path and os.path.isfile(cached_path):
            try:
                with open(cached_path, "rb") as f:
                    cached_bytes = f.read()
                if cached_bytes:
                    try:
                        os.utime(cached_path, None)
                    except OSError:
                        pass
                    model_name = os.path.basename(cached_path)[len(url_prefix):-len(".webp")]
                    elapsed_ms = int((time.time() - started) * 1000)
                    if prefetch:
                        self._send_json(202, {"status": "cached", "model": model_name})
                        return
                    self._send_bytes(200, cached_bytes, "image/webp", {
                        "X-Upscale-Status": "cached",
                        "X-Upscale-Model": model_name,
                        "X-Upscale-Ms": elapsed_ms,
                    })
                    log(f"超分 cached {model_name} ({elapsed_ms}ms) {url.rsplit('/', 1)[-1]}")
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
            )
        except Exception as ex:  # noqa: BLE001
            log("超分失败", url, ex)
            self._send_json(500, {"error": f"超分失败: {ex}"})
            return

        elapsed_ms = int((time.time() - started) * 1000)
        model_name = os.path.basename(res["model"]) if res.get("model") else ""
        if prefetch:
            self._send_json(202, {"status": res["status"], "model": model_name})
            log(f"预取 {res['status']} {img.size} -> {model_name} ({elapsed_ms}ms) {url.rsplit('/', 1)[-1]}")
            return

        payload = res["data"]
        if res["status"] == "nomodel":
            content_type = self._guess_type(data)
        else:
            content_type = "image/webp"
        extra = {
            "X-Upscale-Status": res["status"],
            "X-Upscale-Model": model_name,
            "X-Upscale-Gray": "1" if res.get("gray") else "0",
            "X-Upscale-Ms": elapsed_ms,
        }
        self._send_bytes(200, payload, content_type, extra)
        log(
            f"超分 {res['status']} {img.size} {'黑白' if res.get('gray') else '彩色'} "
            f"-> {model_name or '无模型'} ({elapsed_ms}ms) {url.rsplit('/', 1)[-1]}"
        )

    def _handle_bytes(self, data: bytes, priority: int = 0):
        started = time.time()
        try:
            img = decode_image(data)
        except Exception as ex:  # noqa: BLE001
            self._send_json(422, {"error": f"解码图片失败: {ex}"})
            return
        try:
            res = self.server.service.process(data, img, priority=priority, wait=True)
        except Exception as ex:  # noqa: BLE001
            log("超分失败", ex)
            self._send_json(500, {"error": f"超分失败: {ex}"})
            return
        elapsed_ms = int((time.time() - started) * 1000)
        model_name = os.path.basename(res["model"]) if res.get("model") else ""
        payload = res["data"]
        self._send_bytes(
            200,
            payload,
            "image/webp" if res["status"] != "nomodel" else self._guess_type(data),
            {
                "X-Upscale-Status": res["status"],
                "X-Upscale-Model": model_name,
                "X-Upscale-Gray": "1" if res.get("gray") else "0",
                "X-Upscale-Ms": elapsed_ms,
            },
        )
        log(f"超分(POST) {res['status']} {img.size} -> {model_name or '无模型'} ({elapsed_ms}ms)")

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


class Server(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True

    def __init__(self, addr, service: UpscaleService, engine):
        super().__init__(addr, Handler)
        self.service = service
        self.engine = engine

    def health(self):
        with self.service.cond:
            queue_len = len(self.service.heap)
            current = self.service.current is not None
        try:
            cache_files = sum(1 for f in os.listdir(self.service.cache_dir) if f.endswith(".webp"))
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


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=DEFAULT_PORT)
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument(
        "--image-proxy",
        default=None,
        help="下载 CDN 原图时使用的代理；默认自动探测 127.0.0.1:7890，传 none 禁用",
    )
    args = ap.parse_args()
    global IMAGE_PROXY_ARG
    if args.image_proxy is not None:
        IMAGE_PROXY_ARG = "" if args.image_proxy.lower() in ("none", "off", "0") else args.image_proxy

    inference_dir = reader.find_inference_dir()
    packs_dir = reader.find_packs_dir()
    models = reader.list_models(packs_dir)
    if not models:
        raise RuntimeError("没有找到 .onnx 模型，请先完成 MangaJaNai 组件下载")
    log(f"推理目录: {inference_dir}")
    log(f"模型目录: {packs_dir}  ({len(models)} 个模型)")

    engine = reader.AjiEngine(inference_dir)
    backend_name = "CUDA/TensorRT" if engine.backend == reader.AJI_IMG_TENSORRT else "DirectML"
    log(f"推理设备: {engine.device_name} ({engine.device_vram // (1024**3)} GB)  后端: {backend_name}")

    cdir = cache_dir()
    pruned = prune_cache(cdir)
    log(f"缓存目录: {cdir}（上限 {CACHE_MAX_FILES} 张，启动清理 {pruned} 个旧文件）")
    warmup_paths: list[str] = []
    for h in (1200, 1300, 1400, 1500, 1600, 1920, 2048):
        picked = reader.pick_model(models, True, h)
        if picked and picked not in warmup_paths:
            warmup_paths.append(picked)
    color_picked = reader.pick_model(models, False, 1500)
    if color_picked and color_picked not in warmup_paths:
        warmup_paths.append(color_picked)
    service = UpscaleService(engine, models, cdir, warmup_paths=warmup_paths)
    server = Server((args.host, args.port), service, engine)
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