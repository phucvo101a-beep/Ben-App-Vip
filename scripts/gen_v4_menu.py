#!/usr/bin/env python3
"""
Builds the Zero-Trust V4 encrypted container for the BEN APP VIP Menu (`PHUCVN_EXE.v4`).
Format matches `sec_core::sabotage::decrypt_v4_asset_in_ram_in` and `CoreEngine::deriveBundleKeys` byte-for-byte.
Uses Python standard library only (no third-party packages required on CI runners).
"""

import argparse
import hashlib
import hmac
import json
import os
import struct
import sys
from pathlib import Path

V4_FORMAT_TAG = bytes([0x9D, 0x7A, 0x41, 0xE3])
PRESET_FILENAME = "BEN APP VIP.v4"


def _rotl32(v: int, c: int) -> int:
    return ((v << c) | (v >> (32 - c))) & 0xFFFFFFFF


def _quarter_round(x: list[int], a: int, b: int, c: int, d: int) -> None:
    x[a] = (x[a] + x[b]) & 0xFFFFFFFF; x[d] = _rotl32(x[d] ^ x[a], 16)
    x[c] = (x[c] + x[d]) & 0xFFFFFFFF; x[b] = _rotl32(x[b] ^ x[c], 12)
    x[a] = (x[a] + x[b]) & 0xFFFFFFFF; x[d] = _rotl32(x[d] ^ x[a], 8)
    x[c] = (x[c] + x[d]) & 0xFFFFFFFF; x[b] = _rotl32(x[b] ^ x[c], 7)


def _chacha_permute(state: list[int]) -> list[int]:
    w = list(state)
    for _ in range(10):
        _quarter_round(w, 0, 4, 8, 12)
        _quarter_round(w, 1, 5, 9, 13)
        _quarter_round(w, 2, 6, 10, 14)
        _quarter_round(w, 3, 7, 11, 15)
        _quarter_round(w, 0, 5, 10, 15)
        _quarter_round(w, 1, 6, 11, 12)
        _quarter_round(w, 2, 7, 8, 13)
        _quarter_round(w, 3, 4, 9, 14)
    return w


def _hchacha20(key: bytes, nonce16: bytes) -> bytes:
    state = list(struct.unpack("<4I8I4I", b"expand 32-byte k" + key + nonce16))
    w = _chacha_permute(state)
    return struct.pack("<8I", *(w[0:4] + w[12:16]))


def _chacha20_block(key: bytes, counter: int, nonce12: bytes) -> bytes:
    state = list(struct.unpack("<4I8II3I", b"expand 32-byte k" + key + struct.pack("<I", counter) + nonce12))
    w = _chacha_permute(state)
    out = [(w[i] + state[i]) & 0xFFFFFFFF for i in range(16)]
    return struct.pack("<16I", *out)


def _chacha20_xor(key: bytes, counter: int, nonce12: bytes, data: bytes) -> bytes:
    out = bytearray()
    for off in range(0, len(data), 64):
        ks = _chacha20_block(key, counter, nonce12)
        chunk = data[off : off + 64]
        out.extend(bytes(a ^ b for a, b in zip(chunk, ks)))
        counter = (counter + 1) & 0xFFFFFFFF
    return bytes(out)


def _poly1305_mac(msg: bytes, one_time_key: bytes) -> bytes:
    r = int.from_bytes(one_time_key[:16], "little") & 0x0FFFFFFC0FFFFFFC0FFFFFFC0FFFFFFF
    s = int.from_bytes(one_time_key[16:32], "little")
    p = (1 << 130) - 5
    acc = 0
    for i in range(0, len(msg), 16):
        block = msg[i : i + 16]
        n = int.from_bytes(block + b"\x01", "little")
        acc = ((acc + n) * r) % p
    return ((acc + s) & ((1 << 128) - 1)).to_bytes(16, "little")


def xchacha20_poly1305_encrypt(key: bytes, nonce24: bytes, plaintext: bytes, aad: bytes) -> bytes:
    subkey = _hchacha20(key, nonce24[:16])
    nonce12 = b"\x00\x00\x00\x00" + nonce24[16:24]
    otk = _chacha20_block(subkey, 0, nonce12)[:32]
    ct = _chacha20_xor(subkey, 1, nonce12, plaintext)
    pad_aad = b"\x00" * ((16 - (len(aad) % 16)) % 16)
    pad_ct = b"\x00" * ((16 - (len(ct) % 16)) % 16)
    mac_data = aad + pad_aad + ct + pad_ct + struct.pack("<QQ", len(aad), len(ct))
    tag = _poly1305_mac(mac_data, otk)
    return ct + tag


def hkdf_sha256_32(salt: bytes, ikm: bytes, info: bytes) -> bytes:
    prk = hmac.new(salt, ikm, hashlib.sha256).digest()
    okm = hmac.new(prk, info + b"\x01", hashlib.sha256).digest()
    return okm[:32]


def build_menu_payload_bytes() -> bytes:
    payload = {
        "schema": 1,
        "menu_name": "BEN APP VIP",
        "preset_file": PRESET_FILENAME,
        "target_game": "com.garena.ffvn",
        "version": "2.0",
        "modules": [
            {
                "id": "exe_aim_lock",
                "title": "BEN APP VIP · Aim Engine",
                "detail": "Tối ưu độ bám tâm & ổn định đường đạn trong bộ nhớ phiên.",
                "category": "AIM",
                "default_enabled": True,
            },
            {
                "id": "exe_esp_radar",
                "title": "BEN APP VIP · ESP Visuals",
                "detail": "Hiển thị khung vị trí, khoảng cách & cảnh báo mục tiêu.",
                "category": "ESP",
                "default_enabled": True,
            },
            {
                "id": "exe_antiban_shield",
                "title": "BEN APP VIP · Zero-Trust Shield",
                "detail": "Bảo vệ phiên chạy trên RAM & ẩn chữ ký tệp khỏi trình quét.",
                "category": "CORE",
                "default_enabled": True,
            },
            {
                "id": "exe_fps_boost",
                "title": "BEN APP VIP · Frame Stabilizer",
                "detail": "Giảm giật khung hình khi bật đồng thời nhiều preset .3105.",
                "category": "SYSTEM",
                "default_enabled": False,
            },
        ],
    }
    return json.dumps(payload, ensure_ascii=False, separators=(",", ":")).encode("utf-8")


def seal_v4_menu(master_key_hex: str) -> bytes:
    clean_hex = master_key_hex.strip()
    if len(clean_hex) != 64:
        raise SystemExit("SEC_BUNDLE_MASTER_KEY must be 64 hex chars (32 bytes)")
    master_key = bytes.fromhex(clean_hex)
    bundle_id = hashlib.sha256(b"BUNDLE|" + PRESET_FILENAME.encode("utf-8")).digest()[:16]
    bundle_key = hkdf_sha256_32(b"3105-V4-BUNDLE", master_key, bundle_id)

    plaintext = build_menu_payload_bytes()
    base_nonce = os.urandom(24)
    c_nonce = bytearray(base_nonce)
    idx = 0
    c_nonce[20] ^= idx & 0xFF
    c_nonce[21] ^= (idx >> 8) & 0xFF
    c_nonce[22] ^= (idx >> 16) & 0xFF
    c_nonce[23] ^= (idx >> 24) & 0xFF

    aad = f"V4C|{bundle_id.hex()}|{idx}|{V4_FORMAT_TAG.hex()}".encode("utf-8")
    ct_chunk = xchacha20_poly1305_encrypt(bundle_key, bytes(c_nonce), plaintext, aad)

    header = V4_FORMAT_TAG + bundle_id + struct.pack("<I", 1) + base_nonce
    return header + struct.pack("<I", len(ct_chunk)) + ct_chunk


def main() -> int:
    parser = argparse.ArgumentParser(description="Generate V4 encrypted PHUCVN_EXE.v4 menu container")
    parser.add_argument(
        "--out",
        type=Path,
        default=Path("ThreeOneOSFive/BundledMenus/PHUCVN_EXE.v4"),
    )
    parser.add_argument("--non-strict", action="store_true")
    args = parser.parse_args()

    master_hex = os.environ.get("SEC_BUNDLE_MASTER_KEY", "").strip()
    if not master_hex:
        if args.non_strict:
            master_hex = os.urandom(32).hex()
        else:
            raise SystemExit("Missing SEC_BUNDLE_MASTER_KEY")

    blob = seal_v4_menu(master_hex)
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_bytes(blob)
    print(f"Sealed V4 menu container: {args.out} ({len(blob)} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
