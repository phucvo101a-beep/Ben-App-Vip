#!/usr/bin/env python3
"""
64-bit / FAT Mach-O parser for computing __TEXT,__text SHA-256 and sealing
the 80-byte SEC_SELF_SEAL slot in __DATA,__sechash after stripping symbols.
"""

import argparse
import hashlib
import os
import struct
import sys
from pathlib import Path

MH_MAGIC_64 = 0xFEEDFACF
FAT_MAGIC = 0xCAFEBABE
FAT_CIGAM = 0xBEBAFECA
FAT_MAGIC_64 = 0xCAFEBABF
FAT_CIGAM_64 = 0xBFBAFECA
CPU_TYPE_ARM64 = 0x0100000C
LC_SEGMENT_64 = 0x19

SEAL_MARKER = b"3105SEALTAG_TEMP"  # 16 bytes matching generated_secrets.rs


def select_arm64_slice(blob: bytes) -> tuple[int, int]:
    if len(blob) < 32:
        raise ValueError("File too small to be Mach-O")
    magic_be = struct.unpack_from(">I", blob, 0)[0]
    magic_le = struct.unpack_from("<I", blob, 0)[0]

    if magic_le == MH_MAGIC_64:
        return 0, len(blob)

    if magic_be in (FAT_MAGIC, FAT_MAGIC_64):
        nfat = struct.unpack_from(">I", blob, 4)[0]
        is_64 = magic_be == FAT_MAGIC_64
        entry_sz = 32 if is_64 else 20
        chosen = None
        for i in range(nfat):
            base = 8 + i * entry_sz
            cputype = struct.unpack_from(">i", blob, base)[0]
            if is_64:
                off, size = struct.unpack_from(">QQ", blob, base + 8)
            else:
                off, size = struct.unpack_from(">II", blob, base + 8)
            if i == 0:
                chosen = (off, size)
            if cputype == CPU_TYPE_ARM64:
                return off, size
        if chosen:
            return chosen

    raise ValueError(f"Unsupported Mach-O magic: be=0x{magic_be:08x} le=0x{magic_le:08x}")


def find_sections(slice_bytes: bytes) -> dict[tuple[str, str], tuple[int, int]]:
    magic, _cpu, _sub, _ft, ncmds, sizeofcmds, _flags, _res = struct.unpack_from(
        "<IiiIIIII", slice_bytes, 0
    )
    if magic != MH_MAGIC_64:
        raise ValueError(f"Expected 64-bit LE Mach-O slice, got 0x{magic:08x}")

    sections: dict[tuple[str, str], tuple[int, int]] = {}
    cursor = 32
    end_cmds = cursor + sizeofcmds
    for _ in range(ncmds):
        if cursor + 8 > len(slice_bytes) or cursor >= end_cmds:
            break
        cmd, cmdsize = struct.unpack_from("<II", slice_bytes, cursor)
        if cmd == LC_SEGMENT_64 and cmdsize >= 72:
            segname_raw, _vmaddr, _vmsize, _fileoff, _filesize, _maxp, _initp, nsects, _sflags = struct.unpack_from(
                "<16sQQQQiiII", slice_bytes, cursor + 8
            )
            segname = segname_raw.split(b"\x00", 1)[0].decode("ascii", "replace")
            sect_cursor = cursor + 72
            for _ in range(nsects):
                if sect_cursor + 80 > cursor + cmdsize:
                    break
                sectname_raw, s_seg_raw, _addr, size, offset = struct.unpack_from(
                    "<16s16sQQI", slice_bytes, sect_cursor
                )
                sectname = sectname_raw.split(b"\x00", 1)[0].decode("ascii", "replace")
                s_seg = s_seg_raw.split(b"\x00", 1)[0].decode("ascii", "replace")
                sections[(s_seg or segname, sectname)] = (offset, size)
                sect_cursor += 80
        if cmdsize == 0:
            break
        cursor += cmdsize
    return sections


def compute_text_sha256(path: Path) -> str:
    blob = path.read_bytes()
    slice_off, slice_sz = select_arm64_slice(blob)
    sl = blob[slice_off : slice_off + slice_sz]
    sections = find_sections(sl)
    if ("__TEXT", "__text") not in sections:
        raise ValueError(f"__TEXT,__text section not found in {path}")
    off, size = sections[("__TEXT", "__text")]
    return hashlib.sha256(sl[off : off + size]).hexdigest()


def seal_binary(path: Path) -> str:
    blob = bytearray(path.read_bytes())
    slice_off, slice_sz = select_arm64_slice(blob)
    sl = blob[slice_off : slice_off + slice_sz]
    sections = find_sections(sl)

    if ("__TEXT", "__text") not in sections:
        raise ValueError(f"__TEXT,__text section missing in {path}")
    if ("__DATA", "__sechash") not in sections:
        raise ValueError(f"__DATA,__sechash section missing in {path}")

    t_off, t_size = sections[("__TEXT", "__text")]
    text_digest = hashlib.sha256(sl[t_off : t_off + t_size]).digest()

    s_off, s_size = sections[("__DATA", "__sechash")]
    sec_abs_off = slice_off + s_off
    sec_region = bytes(blob[sec_abs_off : sec_abs_off + s_size])
    marker_idx = sec_region.find(SEAL_MARKER)
    if marker_idx < 0:
        raise ValueError("SEAL_MARKER not found inside __DATA,__sechash")
    if marker_idx + 80 > len(sec_region):
        raise ValueError("Not enough room for 80-byte seal slot in __DATA,__sechash")

    mask = os.urandom(32)
    masked_digest = bytes(a ^ b for a, b in zip(text_digest, mask))
    sealed_slot = b"\x00" * 16 + mask + masked_digest

    slot_abs = sec_abs_off + marker_idx
    blob[slot_abs : slot_abs + 80] = sealed_slot
    path.write_bytes(blob)
    return text_digest.hex()


def verify_seal(path: Path) -> tuple[bool, str]:
    blob = path.read_bytes()
    slice_off, slice_sz = select_arm64_slice(blob)
    sl = blob[slice_off : slice_off + slice_sz]
    sections = find_sections(sl)

    if ("__TEXT", "__text") not in sections or ("__DATA", "__sechash") not in sections:
        return False, "Missing __TEXT,__text or __DATA,__sechash"

    t_off, t_size = sections[("__TEXT", "__text")]
    actual = hashlib.sha256(sl[t_off : t_off + t_size]).digest()

    s_off, s_size = sections[("__DATA", "__sechash")]
    sec_region = sl[s_off : s_off + s_size]
    for offset in range(0, max(0, len(sec_region) - 80 + 1), 8):
        tag = sec_region[offset : offset + 16]
        mask = sec_region[offset + 16 : offset + 48]
        masked = sec_region[offset + 48 : offset + 80]
        if tag == b"\x00" * 16:
            unmasked = bytes(a ^ b for a, b in zip(mask, masked))
            if unmasked == actual:
                return True, actual.hex()
    return False, f"Seal mismatch (actual __text={actual.hex()})"


def main() -> int:
    parser = argparse.ArgumentParser(description="Mach-O __TEXT,__text hash & self-seal tool")
    parser.add_argument("command", choices=["hash", "seal", "verify-seal"])
    parser.add_argument("binary", type=Path)
    args = parser.parse_args()

    if args.command == "hash":
        print(compute_text_sha256(args.binary))
        return 0
    if args.command == "seal":
        digest = seal_binary(args.binary)
        print(f"Sealed {args.binary} (__text={digest})")
        return 0
    ok, info = verify_seal(args.binary)
    if ok:
        print(f"Verified seal OK ({info})")
        return 0
    print(f"Seal verification FAILED: {info}", file=sys.stderr)
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
