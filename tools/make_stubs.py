#!/usr/bin/env python3
"""Build link-time stub dylibs for iOS 4.2.1 armv6 from the device's dyld_v1 cache.

A stub has the real install name, versions and exported symbol names, and no code.
The linker only needs those; on the iPod the real system libraries load instead.

Usage: make_stubs.py CACHE LD OUTDIR IMAGE_PATH...
Output: OUTDIR/<image path>, e.g. OUTDIR/System/Library/Frameworks/UIKit.framework/UIKit
"""
import os
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from dsc_exports import Cache  # noqa: E402


def version(v):
    return "%d.%d.%d" % (v >> 16, (v >> 8) & 0xFF, v & 0xFF)


LIBSYSTEM = "/usr/lib/libSystem.B.dylib"


def build(cache, ld, outdir, path):
    info = cache.image(path)
    out = os.path.join(outdir, path.lstrip("/"))
    os.makedirs(os.path.dirname(out), exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        asm = os.path.join(tmp, "stub.s")
        # ld64 refuses a dylib that does not link libSystem, except when an input object is
        # named exit-asm.o (ld64 InputFiles.cpp "grandfather" case). Only libSystem uses it.
        obj = os.path.join(tmp, "exit-asm.o" if path == LIBSYSTEM else "stub.o")
        with open(asm, "w") as f:
            # Data section: names are only for binding at link time, so no ARM/Thumb code rules.
            f.write(".data\n")
            for name in info["exports"]:
                # Quoted names: ObjC symbols contain '$' and '.'.
                f.write('.globl "%s"\n"%s":\n.long 0\n' % (name, name))
        subprocess.run(["xcrun", "clang", "-target", "armv6-apple-ios4.2", "-c", asm, "-o", obj],
                       check=True, stderr=subprocess.DEVNULL)
        deps = [] if path == LIBSYSTEM else [os.path.join(outdir, LIBSYSTEM.lstrip("/"))]
        subprocess.run([ld, "-arch", "armv6", "-dylib", "-ios_version_min", "4.2",
                        "-install_name", info["install_name"],
                        "-current_version", version(info["current"]),
                        "-compatibility_version", version(info["compat"]),
                        obj, *deps, "-o", out], check=True)
    print("%-70s %5d symbols" % (path, len(info["exports"])))


def main():
    if len(sys.argv) < 5:
        raise SystemExit(__doc__)
    cache_path, ld, outdir = sys.argv[1:4]
    cache = Cache(cache_path)
    paths = sys.argv[4:]
    # libSystem first: every other stub links against it.
    paths.sort(key=lambda p: p != LIBSYSTEM)
    if LIBSYSTEM not in paths and not os.path.exists(os.path.join(outdir, LIBSYSTEM.lstrip("/"))):
        paths.insert(0, LIBSYSTEM)
    for path in paths:
        build(cache, ld, outdir, path)


if __name__ == "__main__":
    main()
