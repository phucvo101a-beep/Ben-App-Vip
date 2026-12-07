#!/usr/bin/env python3
"""
CI staging-copy obfuscator & secret splitter for sec_core + Swift security layer.
Run ONLY against an isolated staging copy of the repository.
"""

import argparse
import os
import re
import secrets
import sys
from pathlib import Path


def rand_sym(prefix: str = "_x") -> str:
    return prefix + secrets.token_hex(6)


def rand_swift_id(prefix: str = "_K") -> str:
    return prefix + secrets.token_hex(6)


def xor_split_32(raw: bytes) -> tuple[list[int], list[int]]:
    assert len(raw) == 32
    a = list(os.urandom(32))
    b = [raw[i] ^ a[i] for i in range(32)]
    return a, b


def xor_mask_bytes(raw: bytes) -> tuple[int, list[int]]:
    mask = secrets.randbelow(254) + 1
    enc = [b ^ mask for b in raw]
    return mask, enc


def fmt_u8_array(arr: list[int]) -> str:
    return "[" + ", ".join(f"0x{b:02X}" for b in arr) + "]"


def parse_hex_32(value: str, label: str, allow_empty: bool) -> tuple[bytes, bool]:
    clean = (value or "").strip()
    if not clean:
        if allow_empty:
            return b"\x00" * 32, False
        raise SystemExit(f"Missing required secret: {label}")
    raw = bytes.fromhex(clean)
    if len(raw) != 32:
        raise SystemExit(f"{label} must be 64 hex characters (32 bytes)")
    return raw, True


def xor_split_bytes(raw: bytes, pad_to: int = 64) -> tuple[list[int], list[int]]:
    if len(raw) > pad_to:
        raise SystemExit(f"Secret length {len(raw)} exceeds max {pad_to} bytes")
    a = list(os.urandom(pad_to))
    b = list(a)
    for i, byte in enumerate(raw):
        b[i] = byte ^ a[i]
    for i in range(len(raw), pad_to):
        b[i] = secrets.randbelow(256)
    return a, b


def parse_utf8_secret(value: str, label: str, allow_empty: bool, max_len: int = 64) -> tuple[bytes, bool]:
    clean = (value or "").strip()
    if not clean:
        if allow_empty:
            return b"\x00" * 32, False
        raise SystemExit(f"Missing required secret: {label}")
    raw = clean.encode("utf-8")
    if len(raw) > max_len:
        raise SystemExit(f"{label} exceeds max {max_len} UTF-8 bytes")
    return raw, True


def generate_sec_core_secrets(
    root: Path,
    x25519_pub: bytes,
    ed25519_pub: bytes,
    pepper: bytes,
    spki_primary: bytes,
    spki_backup: bytes,
    require_spki_pin: bool,
    api_host: str,
    api_path: str,
    opaque_seed: int,
    v4_tag: bytes,
) -> None:
    xa, xb = xor_split_32(x25519_pub)
    ea, eb = xor_split_32(ed25519_pub)
    pa, pb = xor_split_bytes(pepper, pad_to=64)
    sa, sb = xor_split_32(spki_primary)
    ba, bb = xor_split_32(spki_backup)
    host_mask, host_enc = xor_mask_bytes(api_host.encode("utf-8"))
    path_mask, path_enc = xor_mask_bytes(api_path.encode("utf-8"))

    content = f"""// Auto-generated per-build secrets by scripts/obfuscate_build.py

pub const SEAL_REQUIRED: bool = true;
pub const REQUIRE_SPKI_PIN: bool = {"true" if require_spki_pin else "false"};
pub const OPAQUE_SEED: u64 = 0x{opaque_seed:016X};

pub const X25519_SHARE_A: [u8; 32] = {fmt_u8_array(xa)};
pub const X25519_SHARE_B: [u8; 32] = {fmt_u8_array(xb)};

pub const ED25519_SHARE_A: [u8; 32] = {fmt_u8_array(ea)};
pub const ED25519_SHARE_B: [u8; 32] = {fmt_u8_array(eb)};

pub const PEPPER_LEN: usize = {len(pepper)};
pub const PEPPER_SHARE_A: [u8; 64] = {fmt_u8_array(pa)};
pub const PEPPER_SHARE_B: [u8; 64] = {fmt_u8_array(pb)};

pub const SPKI_PRIMARY_A: [u8; 32] = {fmt_u8_array(sa)};
pub const SPKI_PRIMARY_B: [u8; 32] = {fmt_u8_array(sb)};

pub const SPKI_BACKUP_A: [u8; 32] = {fmt_u8_array(ba)};
pub const SPKI_BACKUP_B: [u8; 32] = {fmt_u8_array(bb)};

pub const V4_FORMAT_TAG: [u8; 4] = {fmt_u8_array(list(v4_tag))};

pub const API_HOST_MASK: u8 = 0x{host_mask:02X};
pub const API_HOST_ENC: &[u8] = &{fmt_u8_array(host_enc)};

pub const API_PATH_MASK: u8 = 0x{path_mask:02X};
pub const API_PATH_ENC: &[u8] = &{fmt_u8_array(path_enc)};

#[used]
#[cfg_attr(target_vendor = "apple", link_section = "__DATA,__sechash")]
pub static mut SEC_SELF_SEAL: [u8; 80] = [
    0x33, 0x31, 0x30, 0x35, 0x53, 0x45, 0x41, 0x4C,
    0x54, 0x41, 0x47, 0x5F, 0x54, 0x45, 0x4D, 0x50,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
];
"""
    (root / "sec_core/src/generated_secrets.rs").write_text(content, encoding="utf-8")


def rewrite_sec_core_exports(root: Path, sym_map: dict[str, str]) -> None:
    lib_path = root / "sec_core/src/lib.rs"
    text = lib_path.read_text(encoding="utf-8")
    for orig, new_name in sym_map.items():
        # Replace #[no_mangle] immediately before pub [unsafe] extern "C" fn <orig>
        pattern = re.compile(
            rf"#\[no_mangle\]\s*(\r?\n\s*pub\s+(?:unsafe\s+)?extern\s+\"C\"\s+fn\s+{re.escape(orig)}\b)"
        )
        updated, count = pattern.subn(rf'#[export_name = "{new_name}"]\1', text, count=1)
        if count != 1:
            raise SystemExit(f"Failed to rewrite C-ABI export for {orig} in sec_core/src/lib.rs")
        text = updated
    lib_path.write_text(text, encoding="utf-8")


def generate_swift_config(
    root: Path,
    enforce_strict: bool,
    opaque_seed: int,
    ed25519_pub: bytes,
    v4_tag: bytes,
    api_host: str,
    sym_map: dict[str, str],
) -> None:
    ea, eb = xor_split_32(ed25519_pub)
    ta = list(os.urandom(4))
    tb = [v4_tag[i] ^ ta[i] for i in range(4)]

    host_mask, host_enc = xor_mask_bytes(api_host.encode("utf-8"))
    swift_defs = {}
    for k, v in sym_map.items():
        m, enc = xor_mask_bytes(v.encode("utf-8"))
        swift_defs[k] = f"_d({fmt_u8_array(enc)}, mask: 0x{m:02X})"

    content = f"""import Foundation

enum GeneratedSecurityConfig {{
    static let enforceStrictCrypto: Bool = {"true" if enforce_strict else "false"}
    static let opaqueSeed: UInt64 = 0x{opaque_seed:016X}
    static let apiHost: String = _d({fmt_u8_array(host_enc)}, mask: 0x{host_mask:02X})

    static let ed25519ShareA: [UInt8] = {fmt_u8_array(ea)}
    static let ed25519ShareB: [UInt8] = {fmt_u8_array(eb)}

    static let v4TagA: [UInt8] = {fmt_u8_array(ta)}
    static let v4TagB: [UInt8] = {fmt_u8_array(tb)}

    static let symPreflight: String = {swift_defs["sec_core_preflight"]}
    static let symActivate: String = {swift_defs["sec_core_activate"]}
    static let symHeartbeat: String = {swift_defs["sec_core_heartbeat"]}
    static let symDecryptV4: String = {swift_defs["sec_core_decrypt_v4"]}
    static let symVerifyTicket: String = {swift_defs["sec_core_verify_ticket"]}
    static let symWipeSession: String = {swift_defs["sec_core_wipe_session"]}
    static let symDeviceFP: String = {swift_defs["sec_core_device_fp"]}
    static let symTamperDetected: String = {swift_defs["sec_core_tamper_detected"]}
    static let symFreeString: String = {swift_defs["sec_core_free_string"]}
    static let symFreeBytes: String = {swift_defs["sec_core_free_bytes"]}
    static let symMenuActivate: String = {swift_defs["sec_core_menu_activate"]}
    static let symMenuHeartbeat: String = {swift_defs["sec_core_menu_heartbeat"]}
    static let symMenuVerifyTicket: String = {swift_defs["sec_core_menu_verify_ticket"]}
    static let symMenuDecryptV4: String = {swift_defs["sec_core_menu_decrypt_v4"]}
    static let symMenuWipeSession: String = {swift_defs["sec_core_menu_wipe_session"]}

    @inline(never)
    static func _d(_ encoded: [UInt8], mask: UInt8) -> String {{
        var decoded = encoded.map {{ $0 ^ mask }}
        defer {{
            decoded.withUnsafeMutableBytes {{ buf in
                p3105_secure_zero(buf.baseAddress, buf.count)
            }}
        }}
        return String(bytes: decoded, encoding: .utf8) ?? ""
    }}
}}
"""
    (root / "ThreeOneOSFive/security/GeneratedSecurityConfig.swift").write_text(
        content, encoding="utf-8"
    )


SENSITIVE_LITERALS = [
    "@executable_path/Frameworks/libsec_core.dylib",
    "Frameworks/libsec_core.dylib",
    "libsec_core.dylib",
    "com.apple.mobile.MobileHouseArrest.license-vault",
    "active_license_key",
    "active_menu_phucvn_exe_key",
    "ROLE_MISMATCH",
    "TAMPER_DETECTED",
    "DEVICE_BANNED",
    "SERVER_CLOSED",
    "FORCE_UPDATE",
    "NO_SESSION",
    "EMPTY_RESPONSE",
    "BAD_JSON",
    "Security core library unavailable.",
    "Runtime environment integrity check failed.",
    "Server response signature verification failed.",
    "Server signature forgery detected.",
    "Heartbeat signature verification failed.",
]


def obfuscate_swift_security_files(root: Path) -> None:
    rename_map = {
        "GeneratedSecurityConfig": rand_swift_id("_GSC"),
        "KeychainLicenseVault": rand_swift_id("_KLV"),
        "SecurityGatePhase": rand_swift_id("_SGP"),
        "SecCoreBridge": rand_swift_id("_SCB"),
        "KeyAuthManager": rand_swift_id("_KAM"),
        "MenuAuthManager": rand_swift_id("_MAM"),
        "KeyGatekeeperView": rand_swift_id("_KGV"),
        "SecAuthResponse": rand_swift_id("_SAR"),
        "SecLicenseInfo": rand_swift_id("_SLI"),
        "SecPresetStatus": rand_swift_id("_SPS"),
        "SecureBytes": rand_swift_id("_SBY"),
    }

    target_swift_files = [
        root / "ThreeOneOSFive/security/GeneratedSecurityConfig.swift",
        root / "ThreeOneOSFive/security/SecureMemory.swift",
        root / "ThreeOneOSFive/security/SecCoreBridge.swift",
        root / "ThreeOneOSFive/views/KeyGatekeeperView.swift",
        root / "ThreeOneOSFive/views/SettingsView.swift",
        root / "ThreeOneOSFive/views/HomeDashboardView.swift",
        root / "ThreeOneOSFive/views/PatchProjectsView.swift",
        root / "ThreeOneOSFive/App.swift",
        root / "ThreeOneOSFive/ContentView.swift",
    ]

    config_ident = rename_map["GeneratedSecurityConfig"]

    for fpath in target_swift_files:
        if not fpath.exists():
            continue
        text = fpath.read_text(encoding="utf-8")

        if fpath.name != "GeneratedSecurityConfig.swift":
            for lit in SENSITIVE_LITERALS:
                quoted = f'"{lit}"'
                if quoted in text:
                    m, enc = xor_mask_bytes(lit.encode("utf-8"))
                    expr = f"{config_ident}._d({fmt_u8_array(enc)}, mask: 0x{m:02X})"
                    text = text.replace(quoted, expr)

        for old_id, new_id in rename_map.items():
            text = re.sub(rf"\b{re.escape(old_id)}\b", new_id, text)

        fpath.write_text(text, encoding="utf-8")


def main() -> int:
    parser = argparse.ArgumentParser(description="Per-build staging obfuscator")
    parser.add_argument("--root", type=Path, default=Path("."))
    parser.add_argument("--non-strict", action="store_true")
    args = parser.parse_args()

    root = args.root.resolve()
    allow_empty = args.non_strict

    x25519_pub, has_x = parse_hex_32(
        os.environ.get("SEC_SERVER_X25519_PUB", ""), "SEC_SERVER_X25519_PUB", allow_empty
    )
    ed25519_pub, has_ed = parse_hex_32(
        os.environ.get("SEC_SERVER_ED25519_PUB", ""), "SEC_SERVER_ED25519_PUB", allow_empty
    )
    pepper, has_pep = parse_utf8_secret(
        os.environ.get("SEC_PEPPER", ""), "SEC_PEPPER", allow_empty, max_len=64
    )

    if allow_empty:
        if not has_x:
            x25519_pub = os.urandom(32)
        if not has_pep:
            pepper = os.urandom(32)

    spki_primary, has_spki = parse_hex_32(
        os.environ.get("SEC_SPKI_PIN_PRIMARY", ""), "SEC_SPKI_PIN_PRIMARY", True
    )
    spki_backup, _ = parse_hex_32(
        os.environ.get("SEC_SPKI_PIN_BACKUP", ""), "SEC_SPKI_PIN_BACKUP", True
    )

    api_host = os.environ.get("SEC_API_HOST", "").strip() or "zypherle.shop"
    api_path = os.environ.get("SEC_API_PATH", "").strip() or "/api/v3"

    # Keep opaque seed even: (seed * seed + seed) & 1 == 0 holds for any u64
    opaque_seed = secrets.randbits(63) | 1
    v4_tag = bytes([0x9D, 0x7A, 0x41, 0xE3])

    sym_names = [
        "sec_core_preflight",
        "sec_core_activate",
        "sec_core_heartbeat",
        "sec_core_decrypt_v4",
        "sec_core_verify_ticket",
        "sec_core_wipe_session",
        "sec_core_device_fp",
        "sec_core_tamper_detected",
        "sec_core_free_string",
        "sec_core_free_bytes",
        "sec_core_menu_activate",
        "sec_core_menu_heartbeat",
        "sec_core_menu_verify_ticket",
        "sec_core_menu_decrypt_v4",
        "sec_core_menu_wipe_session",
    ]
    sym_map = {name: rand_sym("_x") for name in sym_names}

    generate_sec_core_secrets(
        root=root,
        x25519_pub=x25519_pub,
        ed25519_pub=ed25519_pub,
        pepper=pepper,
        spki_primary=spki_primary,
        spki_backup=spki_backup,
        require_spki_pin=(has_spki and not args.non_strict),
        api_host=api_host,
        api_path=api_path,
        opaque_seed=opaque_seed,
        v4_tag=v4_tag,
    )
    rewrite_sec_core_exports(root, sym_map)
    generate_swift_config(
        root=root,
        enforce_strict=(has_ed and not args.non_strict),
        opaque_seed=opaque_seed,
        ed25519_pub=ed25519_pub,
        v4_tag=v4_tag,
        api_host=api_host,
        sym_map=sym_map,
    )
    obfuscate_swift_security_files(root)
    print(
        f"Obfuscated staging build in {root} "
        f"(strict_ed25519={has_ed and not args.non_strict}, spki_pin={has_spki and not args.non_strict}, host={api_host})"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
