#!/usr/bin/env python3
"""Install dependencies and download the 2x model packs for 超分管理器."""

import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.request
from pathlib import Path

PACKS_INDEX_URL = (
    "https://github.com/the-database/animejanai-inference/releases/download/"
    "runtime-2/packs-windows-x64.json"
)
PACKS_INDEX_SHA256 = (
    "5b6f0450ba4eed34d6e25dde072ce1298f083d91d142fd858495483e7711aea1"
)
REQUIRED_PACKS = ["models-mangajanai", "models-illustrationjanai"]
ROOT = Path(__file__).resolve().parent.parent
SEVEN_ZIP = ROOT / "tools" / "7za.exe"
UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131 Safari/537.36"


def log(*args):
    print(*args, flush=True)


def store_dir() -> Path:
    env = os.environ.get("AJI_RUNTIME_STORE", "").strip()
    if env:
        return Path(env)
    bundled = ROOT / "models"
    if bundled.is_dir():
        return bundled
    local = os.environ.get("LOCALAPPDATA") or str(Path.home())
    return Path(local) / "the-database" / "aji" / "packs"


def ensure_pillow():
    try:
        import PIL  # noqa: F401

        log("Pillow: OK")
        return
    except Exception:
        pass
    log("Installing Pillow ...")
    base = [sys.executable, "-m", "pip", "install", "--disable-pip-version-check", "Pillow"]
    r = subprocess.run(base)
    if r.returncode != 0:
        r = subprocess.run(base + ["--user"])
    if r.returncode != 0:
        raise RuntimeError("Pillow install failed; run: python -m pip install Pillow")


def http_get(url: str, timeout: int = 30) -> bytes:
    curl = shutil.which("curl")
    if curl:
        r = subprocess.run(
            [curl, "-fsSL", "--connect-timeout", str(timeout), "--max-time", str(timeout * 2), url],
            capture_output=True,
        )
        if r.returncode == 0 and r.stdout:
            return r.stdout
        raise RuntimeError(f"curl failed ({r.returncode}): {r.stderr.decode(errors='replace')[:160]}")
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.read()


def fetch_index() -> dict:
    last = None
    candidates = [
        PACKS_INDEX_URL,
        "https://gh-proxy.com/" + PACKS_INDEX_URL,
    ]
    for attempt in range(1, 4):
        for url in candidates:
            try:
                log(f"Fetching pack index (attempt {attempt}) ...")
                data = http_get(url, timeout=25)
                digest = hashlib.sha256(data).hexdigest()
                if digest != PACKS_INDEX_SHA256:
                    raise RuntimeError("pack index sha256 mismatch")
                return json.loads(data.decode("utf-8"))
            except Exception as ex:  # noqa: BLE001
                last = ex
        time.sleep(1.5 * attempt)
    raise RuntimeError(f"Could not download pack index: {last} (try setting HTTPS_PROXY)")


def needed_files(pack: dict) -> list:
    # 服务端与 LUOBO Read 只使用 2x 模型；4x 模型不再解压和校验。
    files = pack.get("files") or []
    return [
        item
        for item in files
        if not Path(str(item.get("path", ""))).name.lower().startswith("4x_")
    ]


def pack_present(target: Path, pack: dict) -> bool:
    files = needed_files(pack)
    if not files:
        return target.is_dir() and any(target.rglob("*.onnx"))
    for item in files:
        p = target / item["path"]
        try:
            if not p.is_file() or p.stat().st_size != int(item.get("bytes", 0)):
                return False
        except OSError:
            return False
    return True


def _download_once(url: str, dest: Path, expected_size: int) -> None:
    curl = shutil.which("curl")
    if not curl:
        raise RuntimeError("curl not found")
    start = time.time()
    proc = subprocess.Popen(
        [curl, "-fL", "--retry", "2", "--connect-timeout", "25", "-o", str(dest), url],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    last_log = 0.0
    while proc.poll() is None:
        time.sleep(0.5)
        now = time.time()
        if now - last_log > 2:
            last_log = now
            try:
                size = dest.stat().st_size
            except OSError:
                size = 0
            pct = size * 100 / expected_size if expected_size else 0
            log(f"  {pct:5.1f}%  {size / 1048576:.1f}/{expected_size / 1048576:.1f} MB")
    if proc.returncode != 0:
        raise RuntimeError(f"curl exited with {proc.returncode}")
    log(f"  done in {time.time() - start:.1f}s")


def download_file(url: str, dest: Path, expected_sha: str, expected_size: int) -> None:
    last = None
    candidates = [url, "https://gh-proxy.com/" + url]
    for attempt in range(1, 4):
        for candidate in candidates:
            try:
                log(f"Downloading {dest.name} ({expected_size / 1048576:.0f} MB) attempt {attempt} ...")
                try:
                    dest.unlink()
                except OSError:
                    pass
                _download_once(candidate, dest, expected_size)
                if dest.stat().st_size != expected_size:
                    raise RuntimeError("size mismatch")
                if expected_sha:
                    h = hashlib.sha256()
                    with open(dest, "rb") as f:
                        while True:
                            chunk = f.read(1024 * 1024)
                            if not chunk:
                                break
                            h.update(chunk)
                    if h.hexdigest() != expected_sha:
                        raise RuntimeError("sha256 mismatch")
                return
            except Exception as ex:  # noqa: BLE001
                last = ex
                log(f"  failed: {ex}")
        time.sleep(1.5 * attempt)
    raise RuntimeError(f"Download failed: {last} (try enabling proxy / HTTPS_PROXY)")


def main() -> int:
    log("=== 超分管理器 setup ===")
    if sys.version_info < (3, 10):
        log("ERROR: Python 3.10+ is required.")
        return 1
    ensure_pillow()
    if not SEVEN_ZIP.is_file():
        log(f"ERROR: missing {SEVEN_ZIP}")
        return 1

    store = store_dir()
    store.mkdir(parents=True, exist_ok=True)
    log(f"Model store: {store}")
    index = fetch_index()
    packs = {p["name"]: p for p in index.get("packs", [])}
    for name in REQUIRED_PACKS:
        pack = packs.get(name)
        if not pack:
            log(f"ERROR: pack {name} not found in index")
            return 1
        target = store / name / str(pack.get("version", ""))
        if pack_present(target, pack):
            log(f"{name}: already installed, skip")
            continue
        target.mkdir(parents=True, exist_ok=True)
        archive = Path(tempfile.gettempdir()) / f"mj_{name}.7z"
        url = pack.get("url") or (
            "https://github.com/the-database/animejanai-inference/releases/download/"
            f"runtime-2/{pack.get('asset', '')}"
        )
        try:
            download_file(url, archive, pack.get("sha256", ""), int(pack.get("bytes", 0)))
            log(f"Extracting {name} -> {target} ...")
            r = subprocess.run(
                [str(SEVEN_ZIP), "x", "-y", f"-o{target}", "-xr!4x_*.onnx", str(archive)],
                stdout=subprocess.DEVNULL,
            )
            if r.returncode != 0:
                raise RuntimeError(f"7za exited with {r.returncode}")
            if not any(target.rglob("2x_*.onnx")):
                raise RuntimeError("no 2x .onnx files after extraction")
            log(f"{name}: installed")
        finally:
            try:
                archive.unlink()
            except OSError:
                pass
    log("--- GPU runtime dependencies ---")
    try:
        import install_runtime

        if not install_runtime.ensure_runtime():
            log("ERROR: GPU runtime dependency setup failed.")
            return 1
    except Exception as ex:  # noqa: BLE001
        log(f"ERROR: GPU runtime dependency setup failed: {ex}")
        return 1
    log("=== Setup complete ===")
    log("Next: in 超分管理器 run 环境检查 and 启动超分服务")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
