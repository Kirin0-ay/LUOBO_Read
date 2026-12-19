#!/usr/bin/env python3
"""Detect GPU vendor and prepare the matching upscale runtime dependencies for LUOBO Read."""

import hashlib
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
INFERENCE = ROOT / "inference"
TOOLS = ROOT / "tools"
def _models_dir() -> Path:
    env = os.environ.get("AJI_RUNTIME_STORE", "").strip()
    if env:
        return Path(env)
    bundled = ROOT / "models"
    if bundled.is_dir():
        return bundled
    local = os.environ.get("LOCALAPPDATA") or str(Path.home())
    return Path(local) / "the-database" / "aji" / "packs"


MODELS = _models_dir()
RUNTIME_STORE = ROOT / "runtime"
AJI_RUNTIME = TOOLS / "aji-runtime.exe"
PACKS_INDEX = TOOLS / "packs-windows-x64.json"
PACKS_INDEX_SHA256 = (
    "5b6f0450ba4eed34d6e25dde072ce1298f083d91d142fd858495483e7711aea1"
)
MIRROR_PREFIX = "https://gh-proxy.com/"

DIRECTML_FILES = ["aji.dll", "aji_dml.dll", "DirectML.dll", "onnxruntime.dll"]
NVIDIA_FILES = ["aji.dll", "aji_trt.dll", "aji_trtrtx.dll", "aji_cuda.dll"]


def detect_gpus() -> list[str]:
    names = []
    try:
        r = subprocess.run(
            [
                "powershell",
                "-NoProfile",
                "-ExecutionPolicy",
                "Bypass",
                "-Command",
                "Get-CimInstance Win32_VideoController | ForEach-Object { $_.Name }",
            ],
            capture_output=True,
            text=True,
            timeout=20,
        )
        for line in r.stdout.splitlines():
            line = line.strip()
            if line and line not in names:
                names.append(line)
    except Exception:
        pass
    if not names:
        try:
            r = subprocess.run(
                ["wmic", "path", "win32_VideoController", "get", "name"],
                capture_output=True,
                text=True,
                timeout=15,
            )
            for line in r.stdout.splitlines():
                line = line.strip()
                if line and line.lower() != "name" and line not in names:
                    names.append(line)
        except Exception:
            pass
    filtered = [
        n
        for n in names
        if not any(
            x in n.lower()
            for x in ["basic display", "remote display", "virtual", "parsec", "meta"]
        )
    ]
    return filtered or names


def classify_gpus(names: list[str]) -> dict:
    up = [n.upper() for n in names]
    return {
        "nvidia": any("NVIDIA" in n or "RTX" in n or "GTX" in n for n in up),
        "amd": any("AMD" in n or "RADEON" in n for n in up),
        "intel": any("INTEL" in n for n in up),
    }


def runtime_status() -> dict:
    cfg_path = INFERENCE / "aji-runtime.json"
    info = {
        "trt_installed": False,
        "trtrtx_installed": False,
        "builder_installed": False,
        "config": str(cfg_path),
    }
    directml_ok = all((INFERENCE / f).is_file() for f in DIRECTML_FILES)
    nvidia_ok = all((INFERENCE / f).is_file() for f in NVIDIA_FILES)
    info["directml_ok"] = directml_ok
    info["nvidia_dlls_ok"] = nvidia_ok
    if not cfg_path.is_file():
        return info
    try:
        cfg = json.loads(cfg_path.read_text(encoding="utf-8"))
    except Exception:
        return info
    trt = cfg.get("trt")
    if isinstance(trt, str) and (Path(trt) / "nvinfer_11.dll").is_file():
        info["trt_installed"] = True
    trtrtx = cfg.get("trtrtx")
    if isinstance(trtrtx, str) and (Path(trtrtx) / "tensorrt_rtx_1_7.dll").is_file():
        info["trtrtx_installed"] = True
    builders = cfg.get("trt_builder") or []
    for b in builders:
        if not isinstance(b, str):
            continue
        d = Path(b)
        if d.is_dir() and any(p.name.startswith("nvinfer_builder_resource_") for p in d.glob("*.dll")):
            info["builder_installed"] = True
            break
    return info


def _merge_models_into_config() -> None:
    cfg_path = INFERENCE / "aji-runtime.json"
    if not cfg_path.is_file():
        return
    try:
        cfg = json.loads(cfg_path.read_text(encoding="utf-8"))
    except Exception:
        return
    model_dirs = []
    if MODELS.is_dir():
        for p in sorted(MODELS.glob("*/*")):
            if p.is_dir():
                model_dirs.append(str(p))
    if model_dirs:
        cfg["models"] = model_dirs
    cfg_path.write_text(json.dumps(cfg, ensure_ascii=False, indent=2), encoding="utf-8")


def _app_id() -> str:
    h = hashlib.sha1(str(ROOT).lower().encode("utf-8")).hexdigest()[:12]
    return f"luobo-upscale-{h}"


def _run_ensure(index_path: Path, index_sha: str) -> int:
    cmd = [
        str(AJI_RUNTIME),
        "ensure",
        "--app-id",
        _app_id(),
        "--app-path",
        str(ROOT / "luobo_read.exe"),
        "--index",
        str(index_path),
        "--index-sha256",
        index_sha,
        "--want",
        "trt,trtrtx",
        "--gpus",
        "auto",
        "--store",
        str(RUNTIME_STORE),
        "--aji-dir",
        str(INFERENCE),
        "--progress",
        "lines",
    ]
    r = subprocess.run(cmd)
    return r.returncode


def _mirrored_index() -> tuple[Path, str] | None:
    if not PACKS_INDEX.is_file():
        return None
    try:
        d = json.loads(PACKS_INDEX.read_text(encoding="utf-8"))
        for p in d.get("packs", []):
            url = p.get("url") or ""
            if url.startswith("https://github.com/"):
                p["url"] = MIRROR_PREFIX + url
        tmp = Path(tempfile.gettempdir()) / "kira_packs_mirrored.json"
        data = json.dumps(d, ensure_ascii=False).encode("utf-8")
        tmp.write_bytes(data)
        return tmp, hashlib.sha256(data).hexdigest()
    except Exception:
        return None


BUNDLED_PACKS_DIR = ROOT / "runtime_packs"
SEVEN_ZIP = TOOLS / "7za.exe"


def _load_pack_index() -> dict:
    try:
        d = json.loads(PACKS_INDEX.read_text(encoding="utf-8"))
        return {p["name"]: p for p in d.get("packs", [])}
    except Exception:
        return {}


def _detect_sm() -> str | None:
    forced = os.environ.get("KIRA_FORCE_SM", "").strip()
    if forced:
        return "sm" + forced.replace(".", "").replace("_", "")
    try:
        r = subprocess.run(
            ["nvidia-smi", "--query-gpu=compute_cap", "--format=csv,noheader"],
            capture_output=True, text=True, timeout=10,
        )
        if r.returncode == 0:
            line = r.stdout.strip().splitlines()[0].strip()
            if "." in line:
                return "sm" + line.replace(".", "")
    except Exception:
        pass
    try:
        import ctypes
        from ctypes import POINTER, Structure, byref, c_char, c_int, c_uint64, c_void_p

        class Dev(Structure):
            _fields_ = [("id", c_uint64), ("name", c_char * 128), ("vram", c_uint64),
                        ("major", c_int), ("minor", c_int)]

        lib = ctypes.CDLL(str(INFERENCE / "aji.dll"))
        lib.aji_img_enum_devices.restype = c_int
        lib.aji_img_enum_devices.argtypes = [c_int, POINTER(Dev), c_int]
        if lib.aji_img_enum_devices(1, None, 0) > 0:
            d = Dev()
            if lib.aji_img_enum_devices(1, byref(d), 1) > 0 and d.major > 0:
                return f"sm{d.major}{d.minor}"
    except Exception:
        pass
    return None


def _sm_cc(sm: str | None) -> tuple[int, int] | None:
    if not sm or not sm.startswith("sm"):
        return None
    digits = sm[2:]
    if len(digits) < 2 or not digits.isdigit():
        return None
    return int(digits[:-1]), int(digits[-1])


def _is_native_cc(cc: tuple[int, int] | None) -> bool:
    return cc is not None and cc >= (8, 0)


def _is_trt_cc(cc: tuple[int, int] | None) -> bool:
    return cc is not None and cc >= (7, 5)


def _trt_rtx_default(cc: tuple[int, int] | None) -> bool:
    if cc is None:
        return False
    major, minor = cc
    return (major, minor) in ((7, 5), (8, 6), (8, 9)) or major >= 12


def _verify_archive(pack: dict, archive: Path) -> bool:
    try:
        if not archive.is_file() or archive.stat().st_size != int(pack.get("bytes", 0)):
            return False
        h = hashlib.sha256()
        with open(archive, "rb") as f:
            while True:
                b = f.read(1024 * 1024)
                if not b:
                    break
                h.update(b)
        return h.hexdigest() == pack.get("sha256", "")
    except Exception:
        return False


def _extract_bundled_pack(name: str, pack: dict) -> Path | None:
    target = RUNTIME_STORE / "packs" / name / str(pack.get("version", ""))
    files = pack.get("files") or []
    if files and all((target / item["path"]).is_file() and (target / item["path"]).stat().st_size == int(item.get("bytes", 0)) for item in files):
        return target
    archive = BUNDLED_PACKS_DIR / str(pack.get("asset", ""))
    if not _verify_archive(pack, archive):
        return None
    target.mkdir(parents=True, exist_ok=True)
    r = subprocess.run([str(SEVEN_ZIP), "x", "-y", f"-o{target}", str(archive)], stdout=subprocess.DEVNULL)
    if r.returncode != 0:
        return None
    if files and not all((target / item["path"]).is_file() for item in files):
        return None
    return target


def _write_runtime_config(trt_dir: Path, builder_dirs: list[Path], trtrtx_dir: Path) -> None:
    cfg = {
        "format": 1,
        "trt": str(trt_dir),
        "trt_builder": [str(d) for d in builder_dirs],
        "trtrtx": str(trtrtx_dir),
    }
    model_dirs = [str(p) for p in sorted(MODELS.glob("*/*")) if p.is_dir()] if MODELS.is_dir() else []
    if model_dirs:
        cfg["models"] = model_dirs
    INFERENCE.mkdir(parents=True, exist_ok=True)
    (INFERENCE / "aji-runtime.json").write_text(json.dumps(cfg, ensure_ascii=False, indent=2), encoding="utf-8")


def ensure_nvidia_runtime_offline() -> bool:
    if not BUNDLED_PACKS_DIR.is_dir():
        return False
    packs = _load_pack_index()
    if not packs:
        return False
    sm = _detect_sm()
    print(f"显卡架构: {sm or '未知'}")
    def has_bundled(name: str) -> bool:
        p = packs.get(name)
        return bool(p) and (BUNDLED_PACKS_DIR / str(p.get("asset", ""))).is_file()

    builder_names = []
    if sm and has_bundled(f"trt-{sm}"):
        builder_names.append(f"trt-{sm}")
    elif has_bundled("trt-ptx"):
        builder_names.append("trt-ptx")
    required = ["trt-runtime", "trtrtx-runtime"] + builder_names
    if any(n not in packs for n in required):
        return False
    to_extract = []
    for n in required:
        p = packs[n]
        archive = BUNDLED_PACKS_DIR / str(p.get("asset", ""))
        if not archive.is_file():
            return False
        to_extract.append(n)
    print("使用包内 runtime_packs 离线安装 TensorRT 运行依赖 ...")
    dirs = {}
    for n in to_extract:
        d = _extract_bundled_pack(n, packs[n])
        if d is None:
            print(f"解压失败或压缩包损坏: {packs[n].get('asset')}")
            return False
        dirs[n] = d
        print(f"  已准备 {n}")
    builder_dirs = [dirs[n] for n in builder_names]
    if has_bundled("trt-ptx") and "trt-ptx" not in builder_names:
        ptx_dir = _extract_bundled_pack("trt-ptx", packs["trt-ptx"])
        if ptx_dir is not None:
            builder_dirs.append(ptx_dir)
    _write_runtime_config(dirs["trt-runtime"], builder_dirs, dirs["trtrtx-runtime"])
    return True


def _ensure_nvidia_trt_required() -> bool:
    missing = [f for f in NVIDIA_FILES if not (INFERENCE / f).is_file()]
    if missing:
        print("NVIDIA 推理后端文件缺失:", ", ".join(missing))
        return False
    if not AJI_RUNTIME.is_file():
        print("缺少运行时管理器:", AJI_RUNTIME)
        return False
    if not PACKS_INDEX.is_file():
        print("缺少运行时清单:", PACKS_INDEX)
        return False
    if not (ROOT / "server").is_dir():
        print("缺少 server 目录:", ROOT / "server")
        return False

    print("NVIDIA 显卡：安装/校验 TensorRT + CUDA 运行依赖（按显卡架构自动选择）...")
    if ensure_nvidia_runtime_offline():
        st = runtime_status()
        if st["trt_installed"] and st["trtrtx_installed"] and st["builder_installed"]:
            print("NVIDIA TensorRT 运行依赖已就绪（包内离线安装）。")
            return True
        print("包内离线安装校验不完整，尝试在线安装 ...")
    print("运行时存储目录:", RUNTIME_STORE)
    rc = _run_ensure(PACKS_INDEX, PACKS_INDEX_SHA256)
    if rc != 0:
        print(f"直连下载失败（退出码 {rc}），尝试镜像源重试 ...")
        mirrored = _mirrored_index()
        if mirrored:
            path, sha = mirrored
            print("使用镜像清单:", path)
            rc = _run_ensure(path, sha)
            try:
                path.unlink()
            except OSError:
                pass
    if rc != 0:
        print("TensorRT 运行依赖安装失败。请检查网络（可设置 HTTPS_PROXY）后重试。")
        return False
    _merge_models_into_config()
    st = runtime_status()
    if not (st["trt_installed"] and st["trtrtx_installed"] and st["builder_installed"]):
        print("TensorRT 运行依赖校验不完整，请重试。")
        return False
    print("NVIDIA TensorRT 运行依赖已就绪。")
    return True


def ensure_nvidia_runtime() -> bool:
    st = runtime_status()
    if not st["nvidia_dlls_ok"]:
        print("NVIDIA 推理后端文件缺失（需要 aji_cuda.dll / aji_trt.dll / aji_trtrtx.dll）")
        return False
    sm = _detect_sm()
    cc = _sm_cc(sm)
    if cc is None:
        print("未能识别 NVIDIA 显卡计算能力，按通用 CUDA/TensorRT 流程处理。")
        return _ensure_nvidia_trt_required()
    cc_text = f"{cc[0]}.{cc[1]}"
    if not _is_trt_cc(cc):
        print(f"NVIDIA 显卡计算能力 {cc_text} 低于 CUDA 最低要求 7.5，CUDA 不可用；将使用已内置的 DirectML 运行时。")
        return st["directml_ok"]
    if _is_native_cc(cc):
        print(f"NVIDIA 显卡计算能力 {cc_text}：内置 CUDA 内核可直接运行默认模型，TensorRT 为可选引擎回退。")
        if _trt_rtx_default(cc):
            print("  该显卡默认引擎回退优先使用 TensorRT-RTX，不可用时回退 TensorRT。")
        print("  CUDA 运行依赖（aji_cuda.dll）已随包内置，无需额外安装即可使用 NVIDIA 加速。")
        packs = _load_pack_index()
        def has_bundled(name: str) -> bool:
            p = packs.get(name)
            return bool(p) and (BUNDLED_PACKS_DIR / str(p.get("asset", ""))).is_file()
        if sm and has_bundled(f"trt-{sm}"):
            print("  检测到包内对应架构的 TensorRT 运行库，正在安装可选 TensorRT 引擎回退 ...")
            if ensure_nvidia_runtime_offline():
                st2 = runtime_status()
                if st2["trt_installed"] and st2["trtrtx_installed"] and st2["builder_installed"]:
                    print("  TensorRT 引擎回退已就绪（包内离线安装）。")
                else:
                    print("  可选 TensorRT 安装不完整，CUDA 内置内核仍可正常使用。")
            else:
                print("  可选 TensorRT 解压失败，CUDA 内置内核仍可正常使用。")
        else:
            print("  包内没有该架构的 TensorRT 构建包，跳过可选的 TensorRT 安装（CUDA 内置内核仍可正常使用）。")
        return True
    print(f"NVIDIA 显卡计算能力 {cc_text}（RTX 20 / GTX 16 系）：CUDA 需要 TensorRT 引擎。")
    return _ensure_nvidia_trt_required()


def report_only() -> int:
    names = detect_gpus()
    vendor = classify_gpus(names)
    print("检测到显卡:")
    for n in names:
        print("  -", n)
    if not names:
        print("  （未能获取显卡名称）")
    if vendor["nvidia"]:
        print("显卡类型: NVIDIA（CUDA 后端）")
        st = runtime_status()
        sm = _detect_sm()
        cc = _sm_cc(sm)
        if cc:
            print(f"计算能力: {cc[0]}.{cc[1]} ({sm})")
        print("NVIDIA 推理后端 DLL:", "OK" if st["nvidia_dlls_ok"] else "MISSING")
        print("TensorRT 运行时:", "OK" if st["trt_installed"] else "未安装（可选/按显卡需要）")
        print("TensorRT-RTX 运行时:", "OK" if st["trtrtx_installed"] else "未安装（可选/按显卡需要）")
        print("TensorRT 引擎构建器:", "OK" if st["builder_installed"] else "未安装（可选/按显卡需要）")
        if cc and _is_trt_cc(cc):
            native = _is_native_cc(cc)
            trt_ready = st["trt_installed"] and st["trtrtx_installed"] and st["builder_installed"]
            if native:
                print("RESULT: CUDA 内置内核可用（默认模型无需 TensorRT）" + ("；TensorRT 引擎回退已就绪" if trt_ready else ""))
                return 0 if st["nvidia_dlls_ok"] else 1
            if trt_ready:
                print("RESULT: NVIDIA TensorRT 运行依赖已就绪")
                return 0
            print("-> 该显卡 CUDA 需要 TensorRT，请运行控制面板的“检测显卡并安装运行依赖”安装")
            return 1
        if st["directml_ok"]:
            print("RESULT: 使用 DirectML 运行时")
            return 0
        return 1
    if vendor["amd"] or vendor["intel"]:
        label = "AMD" if vendor["amd"] else "Intel"
        print(f"显卡类型: {label}（使用 DirectML 后端）")
        st = runtime_status()
        print("DirectML 运行时:", "OK" if st["directml_ok"] else "MISSING")
        if st["directml_ok"]:
            print("RESULT: DirectML 运行依赖已就绪（已内置）")
            return 0
        print("-> DirectML 运行时文件缺失，请重新解压完整压缩包")
        return 1
    print("未识别到 AMD / NVIDIA 显卡，将尝试使用 DirectML。")
    return 0 if runtime_status()["directml_ok"] else 1


def ensure_runtime() -> bool:
    names = detect_gpus()
    vendor = classify_gpus(names)
    print("检测到显卡:")
    for n in names:
        print("  -", n)
    if vendor["nvidia"]:
        print("显卡类型: NVIDIA（使用 TensorRT / CUDA 后端）")
        ok = ensure_nvidia_runtime()
        if not ok:
            return False
        st = runtime_status()
        if not st["nvidia_dlls_ok"]:
            print("警告: NVIDIA 推理后端 DLL 不完整")
            return False
        return True
    if vendor["amd"] or vendor["intel"]:
        label = "AMD" if vendor["amd"] else "Intel"
        print(f"显卡类型: {label}（使用 DirectML 后端）")
        st = runtime_status()
        if st["directml_ok"]:
            print("DirectML 运行时已内置，无需安装 TensorRT。")
            return True
        print("DirectML 运行时文件缺失，请重新解压完整压缩包。")
        return False
    print("未识别到 AMD / NVIDIA 显卡；请确认显卡驱动已安装。")
    st = runtime_status()
    if st["directml_ok"]:
        print("将使用 DirectML 后端。")
        return True
    return False


def main() -> int:
    if "--detect" in sys.argv:
        return report_only()
    return 0 if ensure_runtime() else 1


if __name__ == "__main__":
    raise SystemExit(main())
