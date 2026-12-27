#!/usr/bin/env python3
"""Build LUOBO Read v1.0.0 release packages.

Outputs (under dist/v1.0.0/):
  - LUOBO_Read-v1.0.0-windows-x64-DirectML-portable.zip
  - LUOBO_Read-v1.0.0-windows-x64-NVIDIA-portable.zip
  - LUOBO_Read-v1.0.0-windows-x64-DirectML-setup.exe   (when Inno Setup is available)
  - LUOBO_Read-v1.0.0-windows-x64-NVIDIA-setup.exe     (when Inno Setup is available)
  - LUOBO_Read-v1.0.0-android-arm64.apk
  - SHA256SUMS.txt

Prerequisites:
  - `flutter build windows --release`
  - `flutter build apk --release --target-platform android-arm64`
  - NVIDIA backend DLLs (aji_cuda.dll / aji_trt.dll / aji_trtrtx.dll) available in
    E:\\MangaJaNaiConverterGui\\inference (override with --nvidia-inference-dir).
  - Inno Setup 6 (ISCC.exe) installed to compile setup.exe files.

The script never deletes or modifies project source `models/` or
`inference/` directories, nor the shared MangaJaNaiConverterGui files.
"""

from __future__ import annotations

import argparse
import hashlib
import os
import shutil
import subprocess
import sys
import zipfile
from pathlib import Path

VERSION = "2.0.0"
APP_NAME = "LUOBO Read"
PROJECT_ROOT = Path(__file__).resolve().parent.parent
RELEASE_DIR = PROJECT_ROOT / "build" / "windows" / "x64" / "runner" / "Release"
STAGING_ROOT = PROJECT_ROOT / "build" / "release_staging"
DEFAULT_NVIDIA_INFERENCE = Path(r"E:\MangaJaNaiConverterGui\inference")
EXPECTED_MODEL_COUNT = 11
MAX_RELEASE_FILE_BYTES = 2 * 1024 * 1024 * 1024  # GitHub Releases 2 GB limit

BASE_INFERENCE_FILES = [
    "aji.dll",
    "aji_dml.dll",
    "DirectML.dll",
    "DirectML_LICENSE.txt",
    "onnxruntime.dll",
    "concrt140.dll",
    "msvcp140.dll",
    "msvcp140_1.dll",
    "msvcp140_2.dll",
    "msvcp140_atomic_wait.dll",
    "msvcp140_codecvt_ids.dll",
    "vccorlib140.dll",
    "vcruntime140.dll",
    "vcruntime140_1.dll",
    "vcruntime140_threads.dll",
    "THIRD_PARTY_NOTICES.txt",
]
DIRECTML_ONLY_EXTRA = ["aji_dml.dll", "DirectML.dll", "DirectML_LICENSE.txt"]
NVIDIA_DLLS = ["aji_cuda.dll", "aji_trt.dll", "aji_trtrtx.dll"]
OTHER_GPU_BACKENDS = ["aji_cuda.dll", "aji_trt.dll", "aji_trtrtx.dll", "aji_vk.dll"]

EXPECTED_BASE_SHA256 = {
    "aji.dll": "20b439b2a1181fa5ae60d747c1b90ab356c9883a762ddd42523db55160d7e078",
    "onnxruntime.dll": "e7eedec6a6f26dc39dc948276a75ef6d2bee3fff944d874ceed0bbd3b97bff40",
    "DirectML.dll": "9c9e6d822561c6c41b90e6994b3e8857cf1d66dbfb1e0c4c799c7c89b4e92da1",
    "aji_dml.dll": "a101ed5dd53d08fe22e23f86f4769dd90ae2e877bf3e78f755d3cf78ecbeca6a",
}


def sha256_of(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def sha1_of(path: Path) -> str:
    h = hashlib.sha1()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def human_size(n: int) -> str:
    return f"{n / (1024 * 1024):.2f} MB"


def fail(message: str) -> None:
    print(f"[ERROR] {message}", file=sys.stderr)
    raise SystemExit(1)


def copy_release_tree(dst: Path) -> None:
    def ignore(dirpath: str, names: list[str]) -> set[str]:
        ignored: set[str] = set()
        is_top = Path(dirpath).resolve() == RELEASE_DIR.resolve()
        for name in names:
            if name in {"__pycache__"}:
                ignored.add(name)
            elif name.endswith((".pyc", ".log")):
                ignored.add(name)
            elif is_top and name == "logs":
                ignored.add(name)
        return ignored

    shutil.copytree(RELEASE_DIR, dst, ignore=ignore, dirs_exist_ok=True)


def ensure_models(staging: Path) -> None:
    project_models = PROJECT_ROOT / "models"
    bundled_models = staging / "models"
    expected = sorted(
        p.relative_to(project_models) for p in project_models.rglob("*.onnx")
    )
    if len(expected) != EXPECTED_MODEL_COUNT:
        fail(
            f"项目 models/ 下应有 {EXPECTED_MODEL_COUNT} 个 .onnx 模型，"
            f"实际找到 {len(expected)} 个"
        )
    for rel in expected:
        src = project_models / rel
        dst = bundled_models / rel
        if not dst.is_file():
            dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(src, dst)
    bundled = sorted(p.relative_to(bundled_models) for p in bundled_models.rglob("*.onnx"))
    if bundled != expected:
        fail(
            "打包后的 models 目录与项目 models 不一致："
            f"打包 {len(bundled)} 个，期望 {len(expected)} 个"
        )
    print(f"  [models] 已校验 {len(bundled)} 个 2x ONNX 模型")


def ensure_inference_base(staging: Path) -> None:
    target = staging / "inference"
    target.mkdir(parents=True, exist_ok=True)
    source_dirs = [PROJECT_ROOT / "inference", RELEASE_DIR / "inference"]
    for name in BASE_INFERENCE_FILES:
        dst = target / name
        if dst.is_file():
            continue
        for src_dir in source_dirs:
            src = src_dir / name
            if src.is_file():
                shutil.copy2(src, dst)
                break
        else:
            fail(f"缺少基础推理运行库文件：{name}")
    for name, expected_hash in EXPECTED_BASE_SHA256.items():
        actual = sha256_of(target / name)
        if actual != expected_hash:
            fail(
                f"基础运行库 {name} 校验失败：期望 {expected_hash}，实际 {actual}"
            )
    # 公共文件校验通过后，移除与当前变体无关的后端（由各变体按需添加）。
    for name in OTHER_GPU_BACKENDS:
        stray = target / name
        if stray.is_file():
            stray.unlink()


def ensure_tools(staging: Path) -> None:
    target = staging / "tools"
    target.mkdir(parents=True, exist_ok=True)
    for name in ["aji-runtime.exe", "packs-windows-x64.json", "7za.exe"]:
        src = PROJECT_ROOT / "tools" / name
        if src.is_file():
            shutil.copy2(src, target / name)
    for required in ["install_runtime.py", "cleanup_unused.py", "setup.py"]:
        if not (target / required).is_file():
            src = PROJECT_ROOT / "tools" / required
            if src.is_file():
                shutil.copy2(src, target / required)


def ensure_docs(staging: Path) -> None:
    for name in ["使用说明.md", "README.md", "LICENSE"]:
        src = PROJECT_ROOT / name
        if src.is_file():
            shutil.copy2(src, staging / name)
        elif name != "README.md":
            fail(f"打包缺少文档：{name}")


def stage_variant(variant: str, nvidia_dir: Path | None) -> Path:
    print(f"[stage] 准备 {variant} 版本...")
    staging = STAGING_ROOT / variant
    if staging.exists():
        shutil.rmtree(staging)
    staging.mkdir(parents=True, exist_ok=True)
    copy_release_tree(staging)
    ensure_models(staging)
    ensure_inference_base(staging)
    ensure_tools(staging)
    ensure_docs(staging)

    if variant == "DirectML":
        # DirectML 通用版：仅保留 DirectML 后端。
        for name in OTHER_GPU_BACKENDS:
            p = staging / "inference" / name
            if p.is_file():
                p.unlink()
        print("  [inference] DirectML 运行库：" + ", ".join(sorted(
            p.name for p in (staging / "inference").glob("aji*.dll")
        )))
    elif variant == "NVIDIA":
        if nvidia_dir is None or not nvidia_dir.is_dir():
            fail(
                "找不到 NVIDIA 运行库目录；请通过 --nvidia-inference-dir 指定"
            )
        copied = []
        for name in NVIDIA_DLLS:
            src = nvidia_dir / name
            if not src.is_file():
                fail(f"NVIDIA 运行库缺失：{src}")
            if src.stat().st_size < 1_000_000:
                fail(f"NVIDIA 运行库体积异常：{src} ({src.stat().st_size} bytes)")
            dst = staging / "inference" / name
            shutil.copy2(src, dst)
            copied.append((name, src, dst))
        print("  [inference] 已打入 NVIDIA 运行库（来源：%s）：" % nvidia_dir)
        for name, src, dst in copied:
            print(
                f"    - {name}: {human_size(dst.stat().st_size)} "
                f"sha256={sha256_of(dst)}"
            )
        # 保留 DirectML 文件作为旧卡 / 缺少 TensorRT 运行时时的回退后端。
        print("  [inference] 同时保留 DirectML 回退运行库")
    else:
        fail(f"未知变体：{variant}")

    if not (staging / "luobo_read.exe").is_file():
        fail("打包缺少 luobo_read.exe")
    if not (staging / "server" / "server.py").is_file():
        fail("打包缺少 server/server.py")
    print(
        f"  [stage] {variant} 准备完成：{staging} "
        f"({human_size(sum(p.stat().st_size for p in staging.rglob('*') if p.is_file()))})"
    )
    return staging


def build_portable_zip(variant: str, staging: Path, dist_dir: Path) -> Path:
    name = f"LUOBO_Read-v{VERSION}-windows-x64-{variant}-portable.zip"
    out = dist_dir / name
    print(f"[zip] 正在压缩 {variant} 便携包（可能需要几十秒）...")
    root_name = f"LUOBO_Read-v{VERSION}-windows-x64-{variant}"
    files = sorted(p for p in staging.rglob("*") if p.is_file())
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED, compresslevel=6) as zf:
        for path in files:
            arcname = f"{root_name}/{path.relative_to(staging).as_posix()}"
            zf.write(path, arcname)
    print(f"  [zip] {out.name}: {human_size(out.stat().st_size)}")
    return out


def find_iscc() -> Path | None:
    found = shutil.which("ISCC.exe") or shutil.which("iscc")
    if found:
        return Path(found)
    candidates = []
    for env_key in ("ProgramFiles(x86)", "ProgramFiles"):
        base = os.environ.get(env_key)
        if base:
            candidates.append(Path(base) / "Inno Setup 6" / "ISCC.exe")
    local = os.environ.get("LOCALAPPDATA")
    if local:
        candidates.append(Path(local) / "Programs" / "Inno Setup 6" / "ISCC.exe")
    candidates.append(Path(r"C:\Program Files (x86)\Inno Setup 6\ISCC.exe"))
    candidates.append(Path(r"C:\Program Files\Inno Setup 6\ISCC.exe"))
    for c in candidates:
        if c.is_file():
            return c
    return None


def build_setup(variant: str, staging: Path, dist_dir: Path, iscc: Path | None) -> Path | None:
    base = f"LUOBO_Read-v{VERSION}-windows-x64-{variant}-setup"
    out = dist_dir / f"{base}.exe"
    if iscc is None or not iscc.is_file():
        print(
            "[inno] 未找到 Inno Setup 编译器（ISCC.exe），跳过 setup.exe 生成。\n"
            "       安装 Inno Setup 6 后执行：\n"
            f'       ISCC.exe /DSourceDir="{staging}" /DOutputDir="{dist_dir}" '
            f"/DOutputBaseFilename={base} /DAppVariant={variant} "
            f'tools\\installer.iss'
        )
        return None
    iss = PROJECT_ROOT / "tools" / "installer.iss"
    cmd = [
        str(iscc),
        f"/DAppVersion={VERSION}",
        f"/DSourceDir={staging}",
        f"/DOutputDir={dist_dir}",
        f"/DOutputBaseFilename={base}",
        f"/DAppVariant={variant}",
    ]
    chinese_isl = PROJECT_ROOT / "tools" / "ChineseSimplified.isl"
    if chinese_isl.is_file():
        cmd.append("/DUseChineseIsl=1")
    else:
        print("  [inno] 未找到 tools/ChineseSimplified.isl，安装向导将使用默认英文语言")
    cmd.append(str(iss))
    print(f"[inno] 编译 {variant} 安装程序...")
    result = subprocess.run(cmd, cwd=str(PROJECT_ROOT), capture_output=True, text=True)
    if result.stdout.strip():
        print(result.stdout.strip())
    if result.stderr.strip():
        print(result.stderr.strip(), file=sys.stderr)
    if result.returncode != 0 or not out.is_file():
        fail(f"Inno Setup 编译失败（退出码 {result.returncode}）")
    print(f"  [inno] {out.name}: {human_size(out.stat().st_size)}")
    return out


def copy_android_apk(dist_dir: Path) -> Path:
    candidates = [
        PROJECT_ROOT / "build" / "app" / "outputs" / "flutter-apk" / "app-release.apk",
        PROJECT_ROOT / "build" / "app" / "outputs" / "apk" / "release" / "app-release.apk",
    ]
    src = next((p for p in candidates if p.is_file()), None)
    if src is None:
        fail("未找到 Android Release APK，请先执行 flutter build apk --release --target-platform android-arm64")
    out = dist_dir / f"LUOBO_Read-v{VERSION}-android-arm64.apk"
    shutil.copy2(src, out)
    print(f"[apk] {out.name}: {human_size(out.stat().st_size)} sha1={sha1_of(out)}")
    return out


def write_checksums(dist_dir: Path) -> Path:
    out = dist_dir / "SHA256SUMS.txt"
    lines = [
        f"# LUOBO Read v{VERSION} release artifacts",
        "# format: <sha256>  <size_bytes>  <filename>",
    ]
    artifacts = sorted(
        p for p in dist_dir.iterdir() if p.is_file() and p.name != out.name
    )
    for path in artifacts:
        size = path.stat().st_size
        if size >= MAX_RELEASE_FILE_BYTES:
            fail(f"产物超过 GitHub Releases 2GB 限制：{path.name} ({human_size(size)})")
        lines.append(f"{sha256_of(path)}  {size}  {path.name}")
    out.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return out


def main() -> int:
    parser = argparse.ArgumentParser(description="Build LUOBO Read release packages")
    parser.add_argument(
        "--nvidia-inference-dir",
        default=os.environ.get(
            "LUOBO_NVIDIA_INFERENCE_DIR", str(DEFAULT_NVIDIA_INFERENCE)
        ),
        help="包含 aji_cuda.dll / aji_trt.dll / aji_trtrtx.dll 的目录",
    )
    parser.add_argument(
        "--keep-staging",
        action="store_true",
        help="打包后保留 build/release_staging 以便排查",
    )
    parser.add_argument(
        "--skip-zip",
        action="store_true",
        help="跳过 portable.zip，仅生成 setup.exe 与 APK",
    )
    args = parser.parse_args()

    nvidia_dir = Path(args.nvidia_inference_dir)
    dist_dir = PROJECT_ROOT / "dist" / f"v{VERSION}"

    print(f"== LUOBO Read v{VERSION} 发布打包 ==")
    if not (RELEASE_DIR / "luobo_read.exe").is_file():
        fail(
            f"未找到 Windows Release：{RELEASE_DIR / 'luobo_read.exe'}\n"
            "请先执行 flutter build windows --release"
        )
    print(f"[ok] Windows Release: {RELEASE_DIR}")

    if dist_dir.exists():
        shutil.rmtree(dist_dir)
    dist_dir.mkdir(parents=True, exist_ok=True)

    iscc = find_iscc()
    print(f"[inno] ISCC: {iscc if iscc else '未安装'}")

    outputs: list[Path] = []
    for variant in ("DirectML", "NVIDIA"):
        staging = stage_variant(variant, nvidia_dir if variant == "NVIDIA" else None)
        if not args.skip_zip:
            outputs.append(build_portable_zip(variant, staging, dist_dir))
        setup = build_setup(variant, staging, dist_dir, iscc)
        if setup is not None:
            outputs.append(setup)

    outputs.append(copy_android_apk(dist_dir))
    checksums = write_checksums(dist_dir)

    print("\n== 发布产物 ==")
    for path in sorted(dist_dir.iterdir()):
        if path.is_file():
            size = path.stat().st_size
            print(
                f"- {path} | {human_size(size)} | {size} bytes | "
                f"{'OK < 2GB' if size < MAX_RELEASE_FILE_BYTES else 'OVER 2GB'}"
            )
    print(f"\nAPK SHA1: {sha1_of(dist_dir / f'LUOBO_Read-v{VERSION}-android-arm64.apk')}")
    print(f"SHA256 校验清单: {checksums}")

    if not args.keep_staging and STAGING_ROOT.exists():
        shutil.rmtree(STAGING_ROOT, ignore_errors=True)
        print("已清理 build/release_staging（使用 --keep-staging 可保留）")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
