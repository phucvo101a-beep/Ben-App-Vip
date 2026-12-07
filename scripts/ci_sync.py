#!/usr/bin/env python3
"""
Registers a freshly sealed CI build (app_hash + sec_hash) with the Server Key gateway
so older builds can be revoked individually from serverkey/admin.php.
"""

import argparse
import hashlib
import hmac
import json
import os
import secrets
import sys
import time
import urllib.error
import urllib.request


def main() -> int:
    parser = argparse.ArgumentParser(description="Register CI build hashes with serverkey")
    parser.add_argument("--pkg", required=True)
    parser.add_argument("--ver", required=True)
    parser.add_argument("--bld", required=True)
    parser.add_argument("--app-hash", required=True)
    parser.add_argument("--sec-hash", required=True)
    parser.add_argument("--note", default="")
    parser.add_argument("--auto-latest", action="store_true")
    args = parser.parse_args()

    ci_secret = os.environ.get("SEC_CI_SYNC_SECRET", "").strip()
    if not ci_secret:
        print("SEC_CI_SYNC_SECRET not set; skipping ci_register_build.", file=sys.stderr)
        return 0

    host = os.environ.get("SEC_API_HOST", "").strip() or "zypherle.shop"
    path = os.environ.get("SEC_API_PATH", "").strip() or "/api/v3"
    sep = "&" if "?" in path else "?"
    url = f"https://{host}{path}{sep}action=ci_register_build"

    nonce = secrets.token_hex(16)
    ts = int(time.time())
    app_hash = args.app_hash.strip().lower()
    sec_hash = args.sec_hash.strip().lower()
    sign_input = f"CIREG|{args.pkg}|{args.ver}|{args.bld}|{app_hash}|{sec_hash}|{nonce}|{ts}"
    sig = hmac.new(ci_secret.encode("utf-8"), sign_input.encode("utf-8"), hashlib.sha256).hexdigest()

    body = json.dumps(
        {
            "package_id": args.pkg,
            "version": args.ver,
            "build": args.bld,
            "app_hash": app_hash,
            "sec_hash": sec_hash,
            "nonce": nonce,
            "ts": ts,
            "sig": sig,
            "note": args.note,
            "auto_update_latest": bool(args.auto_latest),
        }
    ).encode("utf-8")

    req = urllib.request.Request(
        url,
        data=body,
        headers={
            "Content-Type": "application/json",
            "User-Agent": "3105-CI-Sync/3.0",
        },
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=20) as resp:
            resp_text = resp.read().decode("utf-8", "replace")
            print(f"CI sync HTTP {resp.status}: {resp_text}")
            return 0 if 200 <= resp.status < 300 else 1
    except urllib.error.HTTPError as err:
        detail = err.read().decode("utf-8", "replace")
        print(f"CI sync failed HTTP {err.code}: {detail}", file=sys.stderr)
        return 1
    except Exception as exc:
        print(f"CI sync error: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
