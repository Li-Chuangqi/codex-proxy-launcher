"""Build and verify the macOS release using the installed Apple toolchain."""

import argparse
import hashlib
import os
import platform
import plistlib
from pathlib import Path
import shutil
import subprocess
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "dist"
CACHE = Path(os.environ.get("CLANG_MODULE_CACHE_PATH", ROOT / ".build" / "cache")).resolve()
PLIST = ROOT / "Resources" / "Info.plist"
INFO = plistlib.loads(PLIST.read_bytes())
ARCHS = ["arm64", "x86_64"]
VERSION = INFO["CFBundleShortVersionString"]
SOURCES = sorted((ROOT / "Sources").glob("*.swift"))


def run(*args):
    subprocess.run([str(a) for a in args], cwd=ROOT, check=True)


def compile_for(arch, sources, binary):
    target = f"{arch}-apple-macosx{INFO['LSMinimumSystemVersion']}"
    run("xcrun", "swiftc", "-target", target, "-swift-version", "5",
        "-module-cache-path", CACHE, "-module-name", "CodexProxyLauncher",
        "-file-prefix-map", f"{ROOT}=.", "-O", "-whole-module-optimization",
        *sources, "-o", binary)


def test(folder):
    fixture = folder / "check"
    compile_for(platform.machine(), [ROOT / "Sources/Routes.swift", ROOT / "Tests/main.swift"], fixture)
    run(fixture)


def release(folder):
    payload = folder / "package"
    app = payload / (INFO["CFBundleName"] + ".app")
    contents = app / "Contents"
    resources = contents / "Resources"
    binary = contents / "MacOS" / INFO["CFBundleExecutable"]
    binary.parent.mkdir(parents=True)
    (resources / "Source").mkdir(parents=True)
    shutil.copyfile(PLIST, contents / "Info.plist")
    for src in SOURCES:
        shutil.copyfile(src, resources / "Source" / src.name)
    for name in ["LICENSE", "AUTHORS.md"]:
        shutil.copyfile(ROOT / name, resources / name)
    shutil.copyfile(ROOT / "docs/使用说明.txt", payload / "使用说明.txt")
    iconset = folder / "Launcher.iconset"
    iconset.mkdir()
    run("xcrun", "swift", "-module-cache-path", CACHE, ROOT / "scripts/Icon.swift", iconset)
    run("iconutil", "-c", "icns", iconset, "-o", resources / INFO["CFBundleIconFile"])
    for arch in ARCHS:
        compile_for(arch, SOURCES, folder / arch)
    run("xcrun", "lipo", "-create", *(folder / arch for arch in ARCHS), "-output", binary)
    actual = subprocess.check_output(["xcrun", "lipo", "-archs", str(binary)], text=True).split()
    if set(actual) != set(ARCHS):
        raise RuntimeError(f"Unexpected architectures: {actual}")
    run("codesign", "--force", "--sign", "-", "--timestamp=none", app)
    run("codesign", "--verify", "--deep", "--strict", app)
    OUT.mkdir(exist_ok=True)
    archive = OUT / f"Codex-AutoProxy-{VERSION}-macOS.zip"
    with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as z:
        for f in sorted(payload.rglob("*")):
            if f.is_file() and not f.is_symlink() and f.name != ".DS_Store":
                z.write(f, f.relative_to(payload).as_posix())
    check = folder / "unpacked"
    run("ditto", "-x", "-k", archive, check)
    run("codesign", "--verify", "--deep", "--strict", check / app.name)
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    (OUT / "SHA256SUMS.txt").write_text(f"{digest}  {archive.name}\n")
    print(archive, digest)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("test", "release"))
    args = parser.parse_args()
    CACHE.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="codex-proxy-build-") as temp:
        test(Path(temp))
        if args.command == "release":
            release(Path(temp))
