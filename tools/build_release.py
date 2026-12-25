#!/usr/bin/env python3
"""组装 GitHub Release 的两个 zip 包：

    dist/CounterTools-v<版本>.zip          纯脚本包（供已安装 UE4SS 的玩家）
    dist/CounterTools-v<版本>-OneClick.zip 一键包（自带 UE4SS 实验构建）

用法：
    python tools/build_release.py --ue4ss-zip <UE4SS_v3.0.1-998-g32d8a381.zip>

UE4SS 实验构建下载地址（MIT 许可）：
    https://github.com/UE4SS-RE/RE-UE4SS/releases/download/experimental/UE4SS_v3.0.1-998-g32d8a381.zip
"""

import argparse
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

UE4SS_FILES = [
    ("dwmapi.dll", "loader/dwmapi.dll"),
    ("ue4ss/UE4SS.dll", "loader/ue4ss/UE4SS.dll"),
    ("ue4ss/UE4SS-settings.ini", "loader/ue4ss/UE4SS-settings.ini"),
    ("ue4ss/LICENSE", "loader/ue4ss/LICENSE"),
]


def version():
    return (ROOT / "VERSION").read_text(encoding="utf-8").strip()


def add_file(zf, src, arcname):
    zf.write(src, arcname)


def add_mod(zf):
    base = ROOT / "Mods" / "CounterTools"
    add_file(zf, base / "enabled.txt", "CounterTools/enabled.txt")
    for name in ("main.lua", "panel.lua", "outfit.lua", "loupe.lua", "polish.lua", "surface.lua", "tools.lua", "precision.lua", "saw.lua", "shop.lua", "crusher.lua", "facet_ghost.lua"):
        add_file(zf, base / "Scripts" / name, f"CounterTools/Scripts/{name}")


def add_common_docs(zf):
    add_file(zf, ROOT / "使用说明.txt", "使用说明.txt")
    add_file(zf, ROOT / "README.md", "README.md")
    add_file(zf, ROOT / "LICENSE", "LICENSE")


def build_scripts_only(ver, out):
    path = out / f"CounterTools-v{ver}.zip"
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
        add_mod(zf)
        add_common_docs(zf)
    return path


def build_oneclick(ver, ue4ss_zip, out):
    path = out / f"CounterTools-v{ver}-OneClick.zip"
    with zipfile.ZipFile(ue4ss_zip) as src:
        names = set(src.namelist())
        missing = [n for n, _ in UE4SS_FILES if n not in names]
        if missing:
            raise SystemExit(f"UE4SS 压缩包缺少文件：{', '.join(missing)}")

        with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
            add_mod(zf)
            add_common_docs(zf)

            add_file(zf, ROOT / "tools" / "Install.cmd", "Install.cmd")
            add_file(zf, ROOT / "tools" / "Uninstall.cmd", "Uninstall.cmd")
            for name in ("common.ps1", "install.ps1", "uninstall.ps1"):
                add_file(zf, ROOT / "tools" / name, f"tools/{name}")

            for src_name, arcname in UE4SS_FILES:
                zf.writestr(arcname, src.read(src_name))
    return path


def describe(path):
    with zipfile.ZipFile(path) as zf:
        entries = zf.infolist()
    print(f"{path.name}: {path.stat().st_size} bytes, {len(entries)} entries")
    for info in entries:
        if info.file_size > 100000:
            print(f"  {info.file_size:>10}  {info.filename}")


def main():
    parser = argparse.ArgumentParser(description="构建 CounterTools Release 压缩包")
    parser.add_argument("--ue4ss-zip", required=True, help="UE4SS_v3.0.1-998-g32d8a381.zip 的本地路径")
    parser.add_argument("--out", default=str(ROOT / "dist"), help="输出目录（默认 dist）")
    args = parser.parse_args()

    ue4ss_zip = Path(args.ue4ss_zip)
    if not ue4ss_zip.is_file():
        raise SystemExit(f"找不到 UE4SS 压缩包：{ue4ss_zip}")

    ver = version()
    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)

    scripts_zip = build_scripts_only(ver, out)
    oneclick_zip = build_oneclick(ver, ue4ss_zip, out)
    describe(scripts_zip)
    describe(oneclick_zip)
    return 0


if __name__ == "__main__":
    sys.exit(main())
