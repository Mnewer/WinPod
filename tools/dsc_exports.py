#!/usr/bin/env python3
"""List images and exported symbols in a dyld_v1 shared cache (iOS 4.x armv6).

Xcode's dsc_extractor rejects dyld_v1 caches, so this reads the format directly.
Only what link-time stubs need: install path, versions, re-exports, exported names.

Usage:
  dsc_exports.py CACHE --list                 # one image path per line
  dsc_exports.py CACHE --image PATH --json    # exports of one image as JSON
"""
import json
import struct
import sys

LC_SEGMENT = 0x1
LC_SYMTAB = 0x2
LC_ID_DYLIB = 0xD
LC_REEXPORT_DYLIB = 0x8000001F
N_EXT = 0x01
N_TYPE = 0x0E
N_SECT = 0x0E
N_INDR = 0x0A


class Cache:
    def __init__(self, path):
        with open(path, "rb") as f:
            self.data = f.read()
        d = self.data
        if not d.startswith(b"dyld_v1"):
            raise SystemExit("not a dyld_v1 cache")
        # dyld_cache_header (v1): magic[16], mappingOffset, mappingCount, imagesOffset, imagesCount, ...
        self.map_off, self.map_cnt, self.img_off, self.img_cnt = struct.unpack_from("<IIII", d, 16)
        self.mappings = []
        for i in range(self.map_cnt):
            # dyld_cache_mapping_info: address u64, size u64, fileOffset u64, maxProt u32, initProt u32
            addr, size, foff, _, _ = struct.unpack_from("<QQQII", d, self.map_off + i * 32)
            self.mappings.append((addr, size, foff))
        self.images = []
        for i in range(self.img_cnt):
            # dyld_cache_image_info: address u64, modTime u64, inode u64, pathFileOffset u32, pad u32
            addr, _, _, path_off, _ = struct.unpack_from("<QQQII", d, self.img_off + i * 32)
            self.images.append((self.cstr(path_off), addr))

    def cstr(self, off):
        end = self.data.index(b"\0", off)
        return self.data[off:end].decode()

    def addr_to_off(self, addr):
        for a, size, foff in self.mappings:
            if a <= addr < a + size:
                return foff + (addr - a)
        raise ValueError(hex(addr))

    def image(self, path):
        for p, addr in self.images:
            if p == path:
                return self.parse(addr)
        raise SystemExit("image not in cache: " + path)

    def parse(self, addr):
        d = self.data
        mh = self.addr_to_off(addr)
        magic, _, _, _, ncmds, _, _ = struct.unpack_from("<7I", d, mh)
        if magic != 0xFEEDFACE:
            raise ValueError("expected 32-bit Mach-O at " + hex(addr))
        out = {"install_name": None, "current": 0, "compat": 0, "reexports": [], "exports": []}
        symtab = None
        lc = mh + 28
        for _ in range(ncmds):
            cmd, size = struct.unpack_from("<II", d, lc)
            if cmd == LC_ID_DYLIB:
                name_off, _, cur, compat = struct.unpack_from("<IIII", d, lc + 8)
                out["install_name"] = self.cstr(lc + name_off)
                out["current"], out["compat"] = cur, compat
            elif cmd == LC_REEXPORT_DYLIB:
                name_off = struct.unpack_from("<I", d, lc + 8)[0]
                out["reexports"].append(self.cstr(lc + name_off))
            elif cmd == LC_SYMTAB:
                symtab = struct.unpack_from("<IIII", d, lc + 8)
            lc += size
        if symtab:
            # In a v1 cache, symoff/stroff are file offsets into the cache's shared __LINKEDIT.
            symoff, nsyms, stroff, _ = symtab
            names = set()
            for i in range(nsyms):
                strx, ntype, _, _, _ = struct.unpack_from("<IBBhI", d, symoff + i * 12)
                if ntype & N_EXT and (ntype & N_TYPE) in (N_SECT, N_INDR):
                    names.add(self.cstr(stroff + strx))
            out["exports"] = sorted(names)
        return out


def main():
    if len(sys.argv) < 3:
        raise SystemExit(__doc__)
    cache = Cache(sys.argv[1])
    if sys.argv[2] == "--list":
        for p, _ in cache.images:
            print(p)
    elif sys.argv[2] == "--image":
        print(json.dumps(cache.image(sys.argv[3]), indent=1))
    else:
        raise SystemExit(__doc__)


if __name__ == "__main__":
    main()
