#!/usr/bin/env python3
"""Mark arm64e slices with CPU_SUBTYPE_PTRAUTH_ABI (version 0) when cross-compiling on Linux."""
import struct
import sys

FAT_MAGIC = 0xCAFEBABE
MH_MAGIC_64 = 0xFEEDFACF
CPU_ARM64 = 0x0100000C
ARM64E = 2
NEW = 0x80000000 | ARM64E


def patch_thin(buf, off):
    magic, cputype, subtype = struct.unpack_from("<III", buf, off)
    if magic != MH_MAGIC_64:
        return False
    if cputype == CPU_ARM64 and (subtype & 0xFF) == ARM64E:
        struct.pack_into("<I", buf, off + 8, NEW)
        return True
    return False


def main(path):
    with open(path, "rb") as f:
        buf = bytearray(f.read())
    patched = 0
    if len(buf) >= 8 and struct.unpack_from(">I", buf, 0)[0] == FAT_MAGIC:
        n = struct.unpack_from(">I", buf, 4)[0]
        for i in range(n):
            base = 8 + i * 20
            cputype, subtype, offset, size, align = struct.unpack_from(">iIIII", buf, base)
            if cputype == CPU_ARM64 and (subtype & 0xFF) == ARM64E:
                struct.pack_into(">I", buf, base + 4, NEW)
                if patch_thin(buf, offset):
                    patched += 1
    else:
        if patch_thin(buf, 0):
            patched += 1
    with open(path, "wb") as f:
        f.write(buf)
    print(f"{path}: patched {patched} arm64e slice(s)")


if __name__ == "__main__":
    for p in sys.argv[1:]:
        main(p)
