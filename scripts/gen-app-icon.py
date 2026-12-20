#!/usr/bin/env python3
"""Generate the Our Download Manager app icon (Android + desktop shells).

Pure Python (no Pillow): every layer is rendered from signed-distance
functions at 1024x1024 and downsampled with an area filter, so the output is
crisp at every launcher density.

Usage:
    python3 scripts/gen-app-icon.py            # write all icons
    python3 scripts/gen-app-icon.py --preview  # also write build/icon-preview.png
"""

from __future__ import annotations

import math
import os
import struct
import sys
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APP = os.path.join(ROOT, "mobile", "flutter_app")

MASTER = 1024

# Palette (Liquid Glass / aurora)
BG_TOP = (5, 8, 22)
BG_BOTTOM = (16, 27, 74)
GLOW_TEAL = (25, 227, 209)
GLOW_VIOLET = (109, 74, 255)
GLOW_PINK = (255, 79, 163)
GLYPH_TOP = (255, 255, 255)
GLYPH_BOTTOM = (150, 232, 255)


def clamp(v: float, lo: float = 0.0, hi: float = 1.0) -> float:
    return lo if v < lo else hi if v > hi else v


def smoothstep(edge0: float, edge1: float, x: float) -> float:
    t = clamp((x - edge0) / (edge1 - edge0))
    return t * t * (3.0 - 2.0 * t)


def mix(a, b, t):
    return tuple(a[i] + (b[i] - a[i]) * t for i in range(3))


def sd_round_box(px, py, cx, cy, hx, hy, r):
    dx = abs(px - cx) - hx + r
    dy = abs(py - cy) - hy + r
    outside = math.hypot(max(dx, 0.0), max(dy, 0.0))
    inside = min(max(dx, dy), 0.0)
    return outside + inside - r


def sd_segment(px, py, ax, ay, bx, by):
    vx, vy = bx - ax, by - ay
    wx, wy = px - ax, py - ay
    t = clamp((wx * vx + wy * vy) / (vx * vx + vy * vy))
    return math.hypot(wx - vx * t, wy - vy * t)


def glyph_sdf(x, y, scale=1.0, cx=0.5, cy=0.5):
    """Signed distance (negative inside) of the download glyph.

    The glyph is drawn in a unit box centred at (0.5, 0.5) and scaled around
    (cx, cy) so the adaptive foreground can shrink it into the safe zone.
    """
    gx = (x - cx) / scale + 0.5
    gy = (y - cy) / scale + 0.5

    # Arrow stem (rounded capsule)
    d = sd_segment(gx, gy, 0.5, 0.235, 0.5, 0.585) - 0.056
    # Arrow head: two capsules meeting at the tip
    d = min(d, sd_segment(gx, gy, 0.315, 0.44, 0.5, 0.625) - 0.055)
    d = min(d, sd_segment(gx, gy, 0.685, 0.44, 0.5, 0.625) - 0.055)
    # Tray: open rounded U under the arrow
    d = min(d, sd_segment(gx, gy, 0.275, 0.62, 0.275, 0.71) - 0.048)
    d = min(d, sd_segment(gx, gy, 0.725, 0.62, 0.725, 0.71) - 0.048)
    d = min(d, sd_segment(gx, gy, 0.29, 0.755, 0.71, 0.755) - 0.048)
    return d * scale


def render(size: int, kind: str) -> bytes:
    """Return raw RGBA bytes for one icon layer at `size`x`size`."""
    px = 1.0 / size
    buf = bytearray(size * size * 4)

    # Glyph placement per layer kind.
    if kind == "foreground":
        gscale, gcx, gcy = 0.80, 0.5, 0.5
    elif kind == "mono":
        gscale, gcx, gcy = 0.86, 0.5, 0.5
    else:
        gscale, gcx, gcy = 0.92, 0.5, 0.5

    # Outer mask for legacy/round/desktop icons (adaptive layers stay full-bleed
    # or transparent).
    if kind in ("legacy", "macos"):
        corner = 0.225
    elif kind == "round":
        corner = 0.5
    else:
        corner = None

    for j in range(size):
        y = (j + 0.5) * px
        row = j * size * 4
        for i in range(size):
            x = (i + 0.5) * px
            idx = row + i * 4

            if kind in ("foreground", "mono"):
                # Transparent layer, only the glyph (+ soft glow).
                if kind == "mono":
                    d = glyph_sdf(x, y, gscale, gcx, gcy)
                    a = clamp(0.5 - d / px)
                    if a > 0.0:
                        buf[idx : idx + 4] = bytes((255, 255, 255, int(round(a * 255))))
                    continue
                d = glyph_sdf(x, y, gscale, gcx, gcy)
                a = clamp(0.5 - d / px)
                glow = math.exp(-((max(d, 0.0) / 0.16) ** 2)) * 0.35
                if a <= 0.0 and glow < 0.01:
                    continue
                r, g, b = mix(GLYPH_TOP, GLYPH_BOTTOM, smoothstep(0.25, 0.78, y))
                # Soft cyan halo outside the glyph
                ga = glow * (1.0 - a)
                rr = r * a + 120 * ga
                gg = g * a + 220 * ga
                bb = b * a + 255 * ga
                alpha = clamp(a + ga * 0.55)
                if alpha <= 0.0:
                    continue
                rr = rr / max(a + ga, 1e-6)
                gg = gg / max(a + ga, 1e-6)
                bb = bb / max(a + ga, 1e-6)
                buf[idx : idx + 4] = bytes(
                    (int(clamp(rr, 0, 255)), int(clamp(gg, 0, 255)), int(clamp(bb, 0, 255)), int(alpha * 255))
                )
                continue

            # ---- background layers ----
            # Diagonal base gradient
            t = clamp((x * 0.55 + y * 0.85) / 1.4)
            col = mix(BG_TOP, BG_BOTTOM, t)

            # Aurora glows (additive, soft)
            for gx, gy, rad, color, strength in (
                (0.14, 0.12, 0.62, GLOW_TEAL, 0.62),
                (0.88, 0.20, 0.66, GLOW_VIOLET, 0.58),
                (0.74, 0.94, 0.55, GLOW_PINK, 0.34),
                (0.12, 0.86, 0.42, GLOW_TEAL, 0.22),
            ):
                dd = math.hypot(x - gx, y - gy) / rad
                w = math.exp(-(dd * dd) * 2.1) * strength
                col = (
                    col[0] + color[0] * w,
                    col[1] + color[1] * w,
                    col[2] + color[2] * w,
                )

            # Subtle glass sheen from the top-left
            sheen = math.exp(-(((x - 0.25) ** 2 + (y - 0.05) ** 2) / 0.18)) * 0.10
            col = (col[0] + 255 * sheen, col[1] + 255 * sheen, col[2] + 255 * sheen)

            # Mask coverage (rounded square / circle)
            if corner is not None:
                if kind == "round":
                    md = math.hypot(x - 0.5, y - 0.5) - 0.5
                else:
                    md = sd_round_box(x, y, 0.5, 0.5, 0.5, 0.5, corner)
                mask = clamp(0.5 - md / px)
                if mask <= 0.0:
                    continue
            else:
                mask = 1.0

            # Glass rim highlight near the border
            if corner is not None:
                edge = abs(md)
                rim = math.exp(-((edge / 0.012) ** 2)) * 0.35
                col = (col[0] + 255 * rim, col[1] + 255 * rim, col[2] + 255 * rim)

            # Glyph over the background
            if kind in ("legacy", "round", "macos"):
                d = glyph_sdf(x, y, gscale, gcx, gcy)
                a = clamp(0.5 - d / px)
                if a > 0.0:
                    r, g, b = mix(GLYPH_TOP, GLYPH_BOTTOM, smoothstep(0.25, 0.78, y))
                    # Soft drop shadow under the glyph
                    col = (col[0] * (1.0 - a * 0.22), col[1] * (1.0 - a * 0.22), col[2] * (1.0 - a * 0.22))
                    col = (col[0] * (1 - a) + r * a, col[1] * (1 - a) + g * a, col[2] * (1 - a) + b * a)
                elif d < 0.09:
                    glow = math.exp(-((d / 0.05) ** 2)) * 0.22
                    col = (col[0] + 80 * glow, col[1] + 200 * glow, col[2] + 255 * glow)

            r = int(clamp(col[0], 0, 255))
            g = int(clamp(col[1], 0, 255))
            b = int(clamp(col[2], 0, 255))
            buf[idx : idx + 4] = bytes((r, g, b, int(round(mask * 255))))

    return bytes(buf)


def render_rgba(size: int, kind: str) -> bytearray:
    """Render at MASTER and area-downsample to `size` (RGBA, straight alpha)."""
    if size == MASTER:
        return bytearray(render(MASTER, kind))
    master = render(MASTER, kind)
    return downsample(master, MASTER, size)


def downsample(src: bytes, src_size: int, dst_size: int) -> bytearray:
    out = bytearray(dst_size * dst_size * 4)
    scale = src_size / dst_size
    for j in range(dst_size):
        y0 = int(j * scale)
        y1 = max(y0 + 1, int((j + 1) * scale))
        for i in range(dst_size):
            x0 = int(i * scale)
            x1 = max(x0 + 1, int((i + 1) * scale))
            r = g = b = a = 0.0
            n = 0
            for yy in range(y0, y1):
                base = yy * src_size * 4
                for xx in range(x0, x1):
                    p = base + xx * 4
                    pa = src[p + 3] / 255.0
                    r += src[p] * pa
                    g += src[p + 1] * pa
                    b += src[p + 2] * pa
                    a += pa
                    n += 1
            if a <= 1e-6:
                continue
            o = (j * dst_size + i) * 4
            out[o] = int(clamp(r / a, 0, 255))
            out[o + 1] = int(clamp(g / a, 0, 255))
            out[o + 2] = int(clamp(b / a, 0, 255))
            out[o + 3] = int(clamp((a / n) * 255.0, 0, 255))
    return out


def png_bytes(rgba: bytes | bytearray, size: int) -> bytes:
    raw = bytearray()
    stride = size * 4
    for j in range(size):
        raw.append(0)  # filter: None
        raw += rgba[j * stride : (j + 1) * stride]

    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0)
    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", ihdr)
        + chunk(b"IDAT", zlib.compress(bytes(raw), 9))
        + chunk(b"IEND", b"")
    )


def write_png(path: str, rgba: bytes | bytearray, size: int) -> None:
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(png_bytes(rgba, size))


def write_ico(path: str, pngs: list[tuple[int, bytes]]) -> None:
    """Write a multi-resolution ICO with PNG-compressed entries."""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    count = len(pngs)
    header = struct.pack("<HHH", 0, 1, count)
    offset = 6 + 16 * count
    entries = bytearray()
    blobs = bytearray()
    for size, data in pngs:
        w = 0 if size >= 256 else size
        h = 0 if size >= 256 else size
        entries += struct.pack("<BBBBHHII", w, h, 0, 0, 1, 32, len(data), offset)
        blobs += data
        offset += len(data)
    with open(path, "wb") as f:
        f.write(header + entries + blobs)


def main() -> int:
    preview = "--preview" in sys.argv

    # Render each layer once at master resolution, then downsample.
    masters = {
        kind: render(MASTER, kind)
        for kind in ("legacy", "round", "foreground", "background", "mono", "macos")
    }

    def layer(kind: str, size: int) -> bytes:
        if size == MASTER:
            return masters[kind]
        return bytes(downsample(masters[kind], MASTER, size))

    # Android launcher densities
    densities = {
        "mdpi": 48,
        "hdpi": 72,
        "xhdpi": 96,
        "xxhdpi": 144,
        "xxxhdpi": 192,
    }
    res = os.path.join(APP, "android", "app", "src", "main", "res")
    for name, legacy_px in densities.items():
        folder = os.path.join(res, f"mipmap-{name}")
        write_png(os.path.join(folder, "ic_launcher.png"), layer("legacy", legacy_px), legacy_px)
        write_png(os.path.join(folder, "ic_launcher_round.png"), layer("round", legacy_px), legacy_px)
        # Adaptive layers are 108dp; the launcher masks them.
        adaptive_px = round(legacy_px * 108 / 48)
        write_png(os.path.join(folder, "ic_launcher_foreground.png"), layer("foreground", adaptive_px), adaptive_px)
        write_png(os.path.join(folder, "ic_launcher_background.png"), layer("background", adaptive_px), adaptive_px)
        write_png(os.path.join(folder, "ic_launcher_monochrome.png"), layer("mono", adaptive_px), adaptive_px)

    # Windows .ico (16..256)
    ico_sizes = [16, 24, 32, 48, 64, 128, 256]
    write_ico(
        os.path.join(APP, "windows", "runner", "resources", "app_icon.ico"),
        [(s, png_bytes(layer("legacy", s), s)) for s in ico_sizes],
    )

    # macOS AppIcon set
    macos_dir = os.path.join(APP, "macos", "Runner", "Assets.xcassets", "AppIcon.appiconset")
    for s in (16, 32, 64, 128, 256, 512, 1024):
        write_png(os.path.join(macos_dir, f"app_icon_{s}.png"), layer("macos", s), s)

    # Linux / generic app icon
    write_png(os.path.join(APP, "linux", "runner", "resources", "app_icon.png"), layer("legacy", 512), 512)

    if preview:
        write_png(os.path.join(ROOT, "build", "icon-preview.png"), layer("legacy", 512), 512)
    print("OK: app icons generated")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
