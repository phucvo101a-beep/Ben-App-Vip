#!/usr/bin/env python3
"""
Generate a fresh Zero-Trust V3/V4 keypair set (X25519 + Ed25519 + Pepper +
Bundle Master Key + CI Sync Secret + Rust Core IPC Secret).
Does not overwrite existing dist/DEPLOY_KEYS.txt unless --out is explicitly passed.
"""

import argparse
import secrets
import sys
from pathlib import Path


def generate_keys() -> dict[str, str]:
    try:
        from cryptography.hazmat.primitives.asymmetric import ed25519, x25519
        from cryptography.hazmat.primitives.serialization import (
            Encoding,
            NoEncryption,
            PrivateFormat,
            PublicFormat,
        )
    except ImportError as exc:
        raise SystemExit(
            "Missing dependency: install 'cryptography' (pip install cryptography)"
        ) from exc

    x_priv = x25519.X25519PrivateKey.generate()
    x_pub = x_priv.public_key()
    x_priv_hex = x_priv.private_bytes(
        Encoding.Raw, PrivateFormat.Raw, NoEncryption()
    ).hex()
    x_pub_hex = x_pub.public_bytes(Encoding.Raw, PublicFormat.Raw).hex()

    ed_priv = ed25519.Ed25519PrivateKey.generate()
    ed_pub = ed_priv.public_key()
    ed_priv_hex = ed_priv.private_bytes(
        Encoding.Raw, PrivateFormat.Raw, NoEncryption()
    ).hex()
    ed_pub_hex = ed_pub.public_bytes(Encoding.Raw, PublicFormat.Raw).hex()

    return {
        "SERVER_X25519_PRIV_HEX": x_priv_hex,
        "SERVER_X25519_PUB_HEX": x_pub_hex,
        "SERVER_ED25519_PRIV_HEX": ed_priv_hex,
        "SERVER_ED25519_PUB_HEX": ed_pub_hex,
        "PRE_SHARED_PEPPER": secrets.token_hex(32),
        "BUNDLE_PATCH_MASTER_KEY_HEX": secrets.token_hex(32),
        "CI_SYNC_SECRET": secrets.token_hex(32),
        "RUST_CORE_IPC_SECRET": secrets.token_hex(32),
    }


def format_output(keys: dict[str, str]) -> str:
    return "\n".join(
        [
            "# ================= SERVER .env (DAT NGOAI THU MUC WEB) =================",
            f"SERVER_X25519_PRIV_HEX={keys['SERVER_X25519_PRIV_HEX']}",
            f"SERVER_ED25519_PRIV_HEX={keys['SERVER_ED25519_PRIV_HEX']}",
            f"PRE_SHARED_PEPPER={keys['PRE_SHARED_PEPPER']}",
            f"BUNDLE_PATCH_MASTER_KEY_HEX={keys['BUNDLE_PATCH_MASTER_KEY_HEX']}",
            f"CI_SYNC_SECRET={keys['CI_SYNC_SECRET']}",
            f"RUST_CORE_IPC_SECRET={keys['RUST_CORE_IPC_SECRET']}",
            "",
            "# ================= GITHUB ACTIONS SECRETS (Settings -> Actions) ======",
            f"SEC_SERVER_X25519_PUB={keys['SERVER_X25519_PUB_HEX']}",
            f"SEC_SERVER_ED25519_PUB={keys['SERVER_ED25519_PUB_HEX']}",
            f"SEC_PEPPER={keys['PRE_SHARED_PEPPER']}",
            f"SEC_BUNDLE_MASTER_KEY={keys['BUNDLE_PATCH_MASTER_KEY_HEX']}",
            f"SEC_CI_SYNC_SECRET={keys['CI_SYNC_SECRET']}",
            "",
        ]
    )


def main() -> int:
    parser = argparse.ArgumentParser(description="Generate Zero-Trust V3/V4 keys")
    parser.add_argument(
        "--out",
        type=Path,
        default=None,
        help="Optional output file path (never overwrites existing files without --force)",
    )
    parser.add_argument("--force", action="store_true", help="Overwrite --out if it exists")
    args = parser.parse_args()

    text = format_output(generate_keys())
    if args.out is not None:
        if args.out.exists() and not args.force:
            print(f"Refusing to overwrite existing file: {args.out}", file=sys.stderr)
            return 1
        args.out.parent.mkdir(parents=True, exist_ok=True)
        args.out.write_text(text, encoding="utf-8")
        print(f"Wrote new keys to {args.out}")
    else:
        print(text)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
