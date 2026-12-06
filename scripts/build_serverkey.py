#!/usr/bin/env python3
"""
Packages serverkey/ + optional compiled serverkey_core binary into dist/serverkey/
without deleting existing dist/DEPLOY_KEYS.txt, dist/public_html, or serverkey/data/.
"""

import argparse
import base64
import json
import shutil
import zlib
from pathlib import Path


def pack_php_loader(src_php: Path, dst_php: Path) -> None:
    raw = src_php.read_text(encoding="utf-8")
    stripped = raw.lstrip()
    if stripped.startswith("<?php"):
        stripped = stripped[5:]
    compressed = zlib.compress(stripped.encode("utf-8"), level=9)
    b64 = base64.b64encode(compressed).decode("ascii")
    loader = f"<?php\neval(zlib_decode(base64_decode('{b64}')));\n"
    dst_php.write_text(loader, encoding="utf-8")


def main() -> int:
    parser = argparse.ArgumentParser(description="Package hardened serverkey distribution")
    parser.add_argument("--src", type=Path, default=Path("serverkey"))
    parser.add_argument("--out", type=Path, default=Path("dist/serverkey"))
    parser.add_argument("--core-bin", type=Path, default=None)
    args = parser.parse_args()

    out = args.out
    if out.exists():
        shutil.rmtree(out)
    out.mkdir(parents=True, exist_ok=True)

    for item in args.src.iterdir():
        if item.name in (".env", "data", ".DS_Store"):
            continue
        dst = out / item.name
        if item.is_dir():
            shutil.copytree(item, dst)
        else:
            shutil.copy2(item, dst)

    core_engine_dst = out / "lib/CoreEngine.php"
    if core_engine_dst.exists():
        pack_php_loader(core_engine_dst, core_engine_dst)

    if args.core_bin and args.core_bin.is_file():
        bin_dir = out / "bin"
        bin_dir.mkdir(parents=True, exist_ok=True)
        shutil.copy2(args.core_bin, bin_dir / args.core_bin.name)

    data_out = out / "data"
    data_out.mkdir(parents=True, exist_ok=True)
    for empty_list_name in (
        "banned_devices.json",
        "build_manifests.json",
        "keys.json",
        "logs.json",
        "users.json",
    ):
        (data_out / empty_list_name).write_text("[]\n", encoding="utf-8")

    settings_src = args.src / "data/settings.json"
    if settings_src.is_file():
        settings = json.loads(settings_src.read_text(encoding="utf-8"))
    else:
        settings = {}
    settings["admin_pass_hash"] = ""
    (data_out / "settings.json").write_text(
        json.dumps(settings, indent=2, ensure_ascii=False) + "\n", encoding="utf-8"
    )

    print(f"Packaged clean serverkey bundle into {out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
