#!/usr/bin/env python3
"""Check the runtime environment for the packaged LUOBO Read + MangaJaNai upscale server."""

import ctypes
import os
import sys
import urllib.request
from ctypes import POINTER, Structure, byref, c_char, c_int, c_uint64, c_void_p
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP_EXE = ROOT / "luobo_read.exe"
INFERENCE = ROOT / "inference"
SERVER = ROOT / "server"
TOOLS = ROOT / "tools"


class AjiImgDevice(Structure):
    _fields_ = [
        ("id", c_uint64),
        ("name", c_char * 128),
        ("vram_bytes", c_uint64),
        ("sm_major", c_int),
        ("sm_minor", c_int),
    ]


def ok(name, good, detail=""):
    mark = "OK " if good else "MISSING"
    print(f"[{mark}] {name} {detail}".rstrip())
    return good


def main() -> int:
    failed = False
    print("=== Environment check ===")
    failed |= not ok("Python", sys.version_info >= (3, 10), sys.version.split()[0])
    try:
        import PIL

        failed |= not ok("Pillow", True, getattr(PIL, "__version__", ""))
    except Exception:
        failed |= not ok("Pillow", False, "(run 安装依赖 / 校验模型 in 超分管理器)")

    failed |= not ok("7za.exe", (TOOLS / "7za.exe").is_file())
    failed |= not ok("LUOBO Read exe", APP_EXE.is_file())
    failed |= not ok("server/server.py", (SERVER / "server.py").is_file())
    for f in ["aji.dll", "aji_dml.dll", "DirectML.dll", "onnxruntime.dll"]:
        failed |= not ok(f"inference/{f}", (INFERENCE / f).is_file())

    bundled = ROOT / "models"
    store = (
        os.environ.get("AJI_RUNTIME_STORE", "").strip()
        or (str(bundled) if bundled.is_dir() else "")
        or os.path.join(
            os.environ.get("LOCALAPPDATA", str(Path.home())),
            "the-database",
            "aji",
            "packs",
        )
    )
    models = list(Path(store).rglob("*.onnx")) if os.path.isdir(store) else []
    gray = [p for p in models if p.name.startswith("2x_MangaJaNai_")]
    color = [p for p in models if p.name.startswith("2x_IllustrationJaNai_V3denoise")]
    ok("Models directory", os.path.isdir(store), store)
    failed |= not ok("MangaJaNai 2x models", len(gray) > 0, f"{len(gray)} found")
    failed |= not ok("IllustrationJaNai 2x model", len(color) > 0, f"{len(color)} found")
    if not (gray and color):
        print("  -> run 安装依赖 / 校验模型 in 超分管理器 to download/repair model packs")

    print("--- GPU / DirectML runtime ---")
    gpu_names = []
    if sys.platform == "win32" and (INFERENCE / "aji.dll").is_file():
        try:
            os.add_dll_directory(str(INFERENCE))
            lib = ctypes.CDLL(str(INFERENCE / "aji.dll"))
            lib.aji_img_enum_devices.restype = c_int
            lib.aji_img_enum_devices.argtypes = [c_int, POINTER(AjiImgDevice), c_int]
            count = lib.aji_img_enum_devices(2, None, 0)
            if count <= 0:
                print("No DirectML GPU device found.")
                failed = True
            else:
                for i in range(min(count, 4)):
                    dev = AjiImgDevice()
                    lib.aji_img_enum_devices(2, byref(dev), 1) if count == 1 else None
                    if count > 1:
                        arr = (AjiImgDevice * count)()
                        lib.aji_img_enum_devices(2, arr, count)
                        dev = arr[i]
                    name = dev.name.decode(errors="replace")
                    gpu_names.append(name)
                    print(f"  GPU {i}: {name}  ({dev.vram_bytes / (1024**3):.1f} GB)")
        except Exception as ex:
            print(f"Could not query DirectML devices: {ex}")
            failed = True
    else:
        print("DirectML device query skipped (not Windows or missing aji.dll).")

    print("--- GPU vendor / runtime ---")
    try:
        import install_runtime

        adapter_names = install_runtime.detect_gpus()
        vendor = install_runtime.classify_gpus(adapter_names)
        for n in adapter_names:
            print(f"  Adapter: {n}")
        st = install_runtime.runtime_status()
        if vendor["nvidia"]:
            print("  Vendor: NVIDIA (CUDA backend)")
            failed |= not ok("NVIDIA backend DLLs", st["nvidia_dlls_ok"], "(aji_cuda / aji_trt / aji_trtrtx)")
            sm = install_runtime._detect_sm()
            cc = install_runtime._sm_cc(sm)
            if cc:
                print(f"  Compute capability: {cc[0]}.{cc[1]} ({sm})")
            if cc and not install_runtime._is_trt_cc(cc):
                print("  This NVIDIA GPU is older than compute 7.5: CUDA unsupported, DirectML will be used.")
                failed |= not ok("DirectML runtime", st["directml_ok"], "(bundled in inference)")
            elif cc and install_runtime._is_native_cc(cc):
                failed |= not ok("CUDA native kernels", st["nvidia_dlls_ok"], "(aji_cuda.dll, default models need no TensorRT)")
                trt_ready = st["trt_installed"] and st["trtrtx_installed"] and st["builder_installed"]
                if trt_ready:
                    print("[OK ] TensorRT engine fallback (optional on this GPU) installed")
                else:
                    print("[INFO] TensorRT engine fallback not installed (optional on RTX 30 series / newer)")
            else:
                failed |= not ok("TensorRT runtime", st["trt_installed"], "(required for CUDA on this GPU; run 检测显卡并安装运行依赖 in 超分管理器)")
                failed |= not ok("TensorRT-RTX runtime", st["trtrtx_installed"], "(run 检测显卡并安装运行依赖 in 超分管理器)")
                failed |= not ok("TensorRT engine builder", st["builder_installed"], "(matched to GPU architecture)")
        elif vendor["amd"] or vendor["intel"]:
            label = "AMD" if vendor["amd"] else "Intel"
            print(f"  Vendor: {label} (DirectML backend)")
            failed |= not ok("DirectML runtime", st["directml_ok"], "(bundled in inference)")
        else:
            print("  Vendor: unknown")
            failed |= not ok("DirectML runtime", st["directml_ok"], "(bundled in inference)")
    except Exception as ex:  # noqa: BLE001
        print(f"  GPU vendor check failed: {ex}")
        failed = True

    print("--- Server status ---")
    try:
        with urllib.request.urlopen("http://127.0.0.1:8765/health", timeout=1.5) as r:
            print(f"Upscale server: RUNNING  {r.read().decode(errors='replace')}")
    except Exception:
        print("Upscale server: not running (click 启动超分服务 in 超分管理器)")

    print()
    print("RESULT:", "OK" if not failed else "INCOMPLETE (fix items marked MISSING)")
    return 0 if not failed else 1


if __name__ == "__main__":
    raise SystemExit(main())
