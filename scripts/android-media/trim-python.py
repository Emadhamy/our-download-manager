#!/usr/bin/env python3
"""Trim the Termux Python zip shipped inside youtubedl-android's library AAR.

Usage:
    python3 scripts/android-media/trim-python.py INPUT.zip OUTPUT.zip

INPUT.zip is `jni/arm64-v8a/libpython.zip.so` extracted from
`io.github.junkfood02.youtubedl-android:library:0.18.1` (a plain zip).
The output keeps every runtime library, stdlib module and package needed by
yt-dlp (ssl, sqlite3, ctypes, Cryptodome, mutagen, …) and preserves file
modes + symlinks (ZipUtils.unzip restores them with Os.symlink).
"""
import sys
import zipfile

# Whole subtrees only needed for development / test / legacy tooling.
EXCLUDED_PREFIXES = (
    "usr/lib/python3.12/__phello__/",
    "usr/lib/python3.12/curses/",
    "usr/lib/python3.12/lib2to3/",
    "usr/lib/python3.12/venv/",
    "usr/lib/python3.12/wsgiref/",
    "usr/lib/python3.12/site-packages/mutagen/_tools/",
)
# Single files / CPython test extension modules.
EXCLUDED_FILES = {
    "usr/lib/quickjs/libquickjs.a",
}
EXCLUDED_DYNLOAD_PREFIXES = (
    "_test",
    "_curses",
    "_crypt.",
    "_xx",
    "xxlimited",
    "xxsubtype",
)


def keep(name: str) -> bool:
    if name in EXCLUDED_FILES:
        return False
    if any(name.startswith(p) for p in EXCLUDED_PREFIXES):
        return False
    if name.startswith("usr/lib/python3.12/lib-dynload/"):
        base = name.rsplit("/", 1)[-1]
        if any(base.startswith(p) for p in EXCLUDED_DYNLOAD_PREFIXES):
            return False
    return True


def main() -> int:
    if len(sys.argv) != 3:
        print(__doc__)
        return 2
    src, dst = sys.argv[1], sys.argv[2]
    with zipfile.ZipFile(src) as zin, zipfile.ZipFile(dst, "w") as zout:
        for info in zin.infolist():
            if not keep(info.filename):
                continue
            # Re-use the original ZipInfo so mode, symlink flag and timestamp
            # survive untouched.
            data = zin.read(info.filename)
            zout.writestr(info, data)
    with zipfile.ZipFile(dst) as z:
        print(f"{dst}: {len(z.infolist())} entries")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
