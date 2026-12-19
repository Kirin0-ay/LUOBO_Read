#!/usr/bin/env python3
"""Detect the local GPU and remove runtime files that are not used.

- AMD / Intel / old NVIDIA (< compute 7.5): keep DirectML only, remove NVIDIA
  CUDA/TensorRT DLLs, runtime_packs, extracted runtime and NVIDIA runtime tools.
- NVIDIA (compute >= 7.5): keep CUDA/TensorRT DLLs; remove DirectML files once
  the NVIDIA backend is usable; remove runtime_packs after TensorRT is installed
  (otherwise keep only the packs matching this GPU).
- All GPUs: in the dedicated models folder (ROOT/models), remove unused 4x
  models (server/reader only use 2x models); the shared packs directory used
  by MangaJaNaiConverterGui is never touched. Also remove old .bat scripts
  replaced by 超分管理器 and __pycache__ directories.
"""

import argparse
import os
import sys
from pathlib import Path

import install_runtime as rt

ROOT = Path(__file__).resolve().parent.parent
INFERENCE = ROOT / "inference"
TOOLS = ROOT / "tools"
RUNTIME = ROOT / "runtime"
RUNTIME_PACKS = ROOT / "runtime_packs"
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

NVIDIA_DLLS = ["aji_cuda.dll", "aji_trt.dll", "aji_trtrtx.dll"]
DIRECTML_DLLS = ["aji_dml.dll", "DirectML.dll", "onnxruntime.dll", "DirectML_LICENSE.txt"]
NVIDIA_TOOLS = ["aji-runtime.exe", "packs-windows-x64.json"]
LEGACY_BATS = [
    ROOT / "setup.bat",
    ROOT / "check_env.bat",
    ROOT / "install_python.bat",
    ROOT / "start_kira.bat",
    ROOT / "server" / "start_server.bat",
    ROOT / "server" / "stop_server.bat",
]

dry_run = False
removed = []
skipped = []


def human_size(n: int) -> str:
    if n >= 1024 * 1024:
        return f"{n / 1024 / 1024:.1f} MB"
    if n >= 1024:
        return f"{n / 1024:.1f} KB"
    return f"{n} B"


def _rel(path: Path) -> str:
    try:
        return str(path.relative_to(ROOT))
    except ValueError:
        return str(path)


def remove_file(path: Path, reason: str = ""):
    if not path.is_file():
        return
    size = 0
    try:
        size = path.stat().st_size
    except OSError:
        pass
    if dry_run:
        removed.append((_rel(path), size, reason))
        return
    try:
        path.unlink()
        removed.append((_rel(path), size, reason))
    except FileNotFoundError:
        return
    except OSError as ex:
        skipped.append((_rel(path), str(ex)))


def remove_tree(path: Path, reason: str = ""):
    if not path.exists():
        return
    if path.is_file():
        remove_file(path, reason)
        return
    for dirpath, dirnames, filenames in os.walk(path, topdown=False):
        base = Path(dirpath)
        for name in filenames:
            remove_file(base / name, reason)
        for name in dirnames:
            try:
                (base / name).rmdir()
            except OSError:
                pass
    try:
        if not dry_run:
            path.rmdir()
    except OSError:
        pass


def _norm_asset(name: str) -> str:
    return name.replace("/", os.sep).lower()


def detect_mode(force: str | None) -> tuple[str, list[str], str]:
    if force:
        return force, [], "命令行指定"
    names = rt.detect_gpus()
    vendor = rt.classify_gpus(names)
    if vendor["nvidia"]:
        sm = rt._detect_sm()
        cc = rt._sm_cc(sm)
        if cc is not None and not rt._is_trt_cc(cc):
            return "directml", names, f"NVIDIA 计算能力 {cc[0]}.{cc[1]} 低于 7.5，使用 DirectML"
        if cc is None:
            return "keep", names, "NVIDIA 显卡但未识别计算能力，保留全部运行库"
        return "nvidia", names, f"NVIDIA 计算能力 {cc[0]}.{cc[1]}，使用 CUDA/TensorRT"
    if vendor["amd"] or vendor["intel"]:
        label = "AMD" if vendor["amd"] else "Intel"
        return "directml", names, f"{label} 显卡，使用 DirectML"
    return "keep", names, "未识别到 AMD / NVIDIA 显卡，保留全部运行库"


def cleanup_directml():
    for name in NVIDIA_DLLS:
        remove_file(INFERENCE / name, "NVIDIA 专用运行库")
    remove_tree(RUNTIME_PACKS, "NVIDIA TensorRT 运行库包")
    remove_tree(RUNTIME, "NVIDIA TensorRT 解压目录")
    remove_file(INFERENCE / "aji-runtime.json", "NVIDIA TensorRT 配置")
    for name in NVIDIA_TOOLS:
        remove_file(TOOLS / name, "NVIDIA TensorRT 安装工具")


def cleanup_nvidia(sm: str | None):
    st = rt.runtime_status()
    cc = rt._sm_cc(sm)
    trt_ready = st["trt_installed"] and st["trtrtx_installed"] and st["builder_installed"]
    # NVIDIA 后端已可用时不再需要 DirectML 回退运行库。
    if st["nvidia_dlls_ok"] and (rt._is_native_cc(cc) or trt_ready):
        for name in DIRECTML_DLLS:
            remove_file(INFERENCE / name, "DirectML 专用运行库")
    if trt_ready:
        remove_tree(RUNTIME_PACKS, "TensorRT 已解压，源压缩包不再需要")
        return
    packs = rt._load_pack_index()
    keep_names = {"trt-runtime", "trtrtx-runtime"}
    if sm:
        keep_names.add("trt-" + sm)
    keep_names.add("trt-ptx")
    keep_assets = set()
    for name in keep_names:
        pack = packs.get(name)
        if pack and pack.get("asset"):
            keep_assets.add(_norm_asset(str(pack["asset"])))
    if RUNTIME_PACKS.is_dir():
        for archive in RUNTIME_PACKS.iterdir():
            if archive.is_file() and _norm_asset(archive.name) not in keep_assets:
                remove_file(archive, "其他显卡架构的 TensorRT 包")


def cleanup_common():
    dedicated = (ROOT / "models").resolve()
    if MODELS.is_dir():
        if MODELS.resolve() == dedicated:
            for onnx in MODELS.rglob("*.onnx"):
                if not onnx.name.lower().startswith("2x_"):
                    remove_file(onnx, "推理未使用的 4x 模型")
        else:
            print(f"跳过共享模型目录中的非 2x 模型（MangaJaNaiConverterGui 仍在使用）：{MODELS}")
    for bat in LEGACY_BATS:
        remove_file(bat, "旧脚本，功能已整合进 超分管理器")
    for base in (TOOLS, ROOT / "server"):
        if not base.is_dir():
            continue
        for dirpath, dirnames, _ in os.walk(base):
            for name in list(dirnames):
                if name == "__pycache__":
                    remove_tree(Path(dirpath) / name, "Python 缓存")
                    dirnames.remove(name)


def main() -> int:
    global dry_run
    ap = argparse.ArgumentParser()
    ap.add_argument("--dry-run", action="store_true", help="只显示将删除的文件，不实际删除")
    ap.add_argument("--gpu", choices=["directml", "nvidia", "keep"], default=None,
                    help="强制清理模式（默认自动检测显卡）")
    args = ap.parse_args()
    dry_run = args.dry_run

    mode, names, desc = detect_mode(args.gpu)
    print("=== 清理无用文件 ===")
    for name in names:
        print("检测到显卡:", name)
    print("清理模式:", desc)

    if mode == "directml":
        cleanup_directml()
    elif mode == "nvidia":
        cleanup_nvidia(rt._detect_sm())
    else:
        print("跳过运行库清理。")
    cleanup_common()

    total = sum(item[1] for item in removed)
    verb = "将删除" if dry_run else "已删除"
    for rel_path, size, reason in removed:
        label = f"（{reason}）" if reason else ""
        print(f"[{verb}] {rel_path}  {human_size(size)}{label}")
    print(f"{verb} {len(removed)} 个文件，{'可释放' if dry_run else '释放'} {human_size(total)}。")
    if skipped:
        print("以下文件被占用或无法删除，已跳过：")
        for rel_path, err in skipped:
            print(f"  跳过 {rel_path}: {err}")
    if dry_run:
        print("（dry-run 未实际删除任何文件）")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
