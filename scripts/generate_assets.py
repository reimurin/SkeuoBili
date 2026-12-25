#!/usr/bin/env python3
"""
Pure-stdlib iOS 6 skeuomorphic PNG asset generator for SkeuoBili.
Guarantees exact left-right pixel symmetry (asym_vals=0) on all app icons
per iOS6开发手册 pitfall 5.5.

Generates @1x and @2x assets into app/Resources/:
  - Icon.png (57x57), Icon@2x.png (114x114)
  - Icon-72.png (72x72), Icon-72@2x.png (144x144)
  - Icon-Small.png (29x29), Icon-Small@2x.png (58x58)
  - Default.png (320x480), Default@2x.png (640x960)
  - Default-568h@2x.png (640x1136)
  - Default-Portrait~ipad.png (768x1024)
  - Default-Portrait@2x~ipad.png (1536x2048)
  - Default-Landscape~ipad.png (1024x768)
  - nav_bar_bg.png (1x44), nav_bar_bg@2x.png (2x88)
  - tab_home.png/@2x, tab_search.png/@2x, tab_cache.png/@2x, tab_history.png/@2x, tab_me.png/@2x
  - cover_placeholder.png/@2x (160x100 / 320x200)
"""

import math
import os
import struct
import zlib

OUT_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "app", "Resources")


def write_png(path, width, height, pixels):
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    raw = bytearray()
    stride = width * 4
    for y in range(height):
        raw.append(0)
        raw.extend(pixels[y * stride:(y + 1) * stride])
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)


def clamp(v, lo=0.0, hi=255.0):
    return int(max(lo, min(hi, round(v))))


def lerp(a, b, t):
    return a + (b - a) * t


def smoothstep(edge0, edge1, x):
    t = max(0.0, min(1.0, (x - edge0) / max(1e-9, edge1 - edge0)))
    return t * t * (3.0 - 2.0 * t)


def downsample_2x(width, height, hi_pixels):
    out = bytearray(width * height * 4)
    hi_stride = (width * 2) * 4
    o_idx = 0
    for y in range(height):
        y0 = (y * 2) * hi_stride
        y1 = y0 + hi_stride
        for x in range(width):
            x0 = x * 8
            for c in range(4):
                total = (
                    hi_pixels[y0 + x0 + c]
                    + hi_pixels[y0 + x0 + 4 + c]
                    + hi_pixels[y1 + x0 + c]
                    + hi_pixels[y1 + x0 + 4 + c]
                )
                out[o_idx + c] = total >> 2
            o_idx += 4
    return bytes(out)


def sd_rounded_box(px, py, bx, by, r):
    dx = max(abs(px) - (bx - r), 0.0)
    dy = max(abs(py) - (by - r), 0.0)
    return math.hypot(dx, dy) - r


def sd_segment(px, py, ax, ay, bx, by):
    pax, pay = px - ax, py - ay
    bax, bay = bx - ax, by - ay
    h = max(0.0, min(1.0, (pax * bax + pay * bay) / max(1e-9, bax * bax + bay * bay)))
    return math.hypot(pax - bax * h, pay - bay * h)


def render_app_icon(size):
    """Retro glossy iOS 6 rounded-rect CRT TV icon with exact horizontal symmetry."""
    hi = size * 2
    buf = bytearray(hi * hi * 4)
    cx = (hi - 1) * 0.5
    cy = (hi - 1) * 0.5
    corner_r = hi * 0.175
    bevel = max(1.5, hi * 0.012)

    idx = 0
    for y in range(hi):
        # Symmetric coordinates prevent IEEE-754 left/right edge asymmetry
        sym_x_row = None
        vy = (y - cy) / (hi * 0.5)
        for x in range(hi):
            sx = min(x, hi - 1 - x)
            sy = min(y, hi - 1 - y)
            # Distance inside rounded icon silhouette
            dx = max(corner_r - sx - 0.5, 0.0)
            dy = max(corner_r - sy - 0.5, 0.0)
            corner_d = math.hypot(dx, dy)
            edge_dist = corner_r - corner_d if (sx < corner_r and sy < corner_r) else float(min(sx, sy))
            alpha = smoothstep(-0.7, 0.7, edge_dist)
            if alpha <= 0.0:
                buf[idx + 3] = 0
                idx += 4
                continue

            # Classic Bilibili retro warm sakura-pink / coral gradient with subtle vertical sheen
            t = y / max(1, hi - 1)
            r = lerp(250, 214, t)
            g = lerp(128, 72, t)
            b = lerp(164, 118, t)

            # Subtle inner shadow near bottom/edge
            inner_sh = 1.0 - 0.18 * (1.0 - smoothstep(0.0, hi * 0.06, edge_dist))
            r, g, b = r * inner_sh, g * inner_sh, b * inner_sh

            # Draw cute symmetric retro TV emblem in normalized [-1, 1] coords
            nx = (sx - cx) / (hi * 0.5)  # always <= 0 (symmetric!)
            ny = vy

            # Antennas
            ant_d = sd_segment(nx, ny, -0.34, -0.58, -0.14, -0.34)
            ant_cov = 1.0 - smoothstep(0.036, 0.048, ant_d)
            if ant_cov > 0.0:
                r = lerp(r, 255, ant_cov)
                g = lerp(g, 248, ant_cov)
                b = lerp(b, 250, ant_cov)

            # TV outer drop shadow
            tv_sh_d = sd_rounded_box(nx, ny - 0.075, 0.62, 0.42, 0.15)
            tv_sh = (1.0 - smoothstep(-0.02, 0.06, tv_sh_d)) * 0.28
            r, g, b = r * (1.0 - tv_sh), g * (1.0 - tv_sh), b * (1.0 - tv_sh)

            # TV body (cream/silver glossy bezel)
            tv_d = sd_rounded_box(nx, ny - 0.04, 0.61, 0.41, 0.14)
            tv_cov = 1.0 - smoothstep(-0.01, 0.012, tv_d)
            if tv_cov > 0.0:
                bt = max(0.0, min(1.0, (ny - (-0.37)) / 0.82))
                br = lerp(255, 224, bt)
                bg = lerp(253, 228, bt)
                bb = lerp(254, 236, bt)
                r = lerp(r, br, tv_cov)
                g = lerp(g, bg, tv_cov)
                b = lerp(b, bb, tv_cov)

            # TV CRT inner dark screen
            scr_d = sd_rounded_box(nx, ny - 0.045, 0.49, 0.295, 0.085)
            scr_cov = 1.0 - smoothstep(-0.01, 0.012, scr_d)
            if scr_cov > 0.0:
                st = max(0.0, min(1.0, (ny - (-0.25)) / 0.59))
                sr = lerp(52, 26, st)
                sg = lerp(64, 34, st)
                sb = lerp(84, 48, st)
                # Subtle CRT scanline
                if (y % 6) < 2:
                    sr, sg, sb = sr * 0.90, sg * 0.90, sb * 0.90
                # Expressive glowing white eyes (symmetric)
                eye_d = sd_segment(nx, ny, -0.25, -0.02, -0.15, 0.06)
                eye_cov = 1.0 - smoothstep(0.032, 0.046, eye_d)
                sr = lerp(sr, 250, eye_cov)
                sg = lerp(sg, 240, eye_cov)
                sb = lerp(sb, 246, eye_cov)
                # Cute small mouth curve near center bottom (x in [-0.11, 0])
                mx_d = sd_segment(nx, ny, -0.10, 0.14, 0.0, 0.19)
                m_cov = 1.0 - smoothstep(0.020, 0.032, mx_d)
                sr = lerp(sr, 245, m_cov)
                sg = lerp(sg, 145, m_cov)
                sb = lerp(sb, 175, m_cov)
                # Screen glass sheen (symmetric top half arc)
                sheen_y = -0.02 - 0.14 * (nx * nx)
                if ny < sheen_y:
                    sh_a = smoothstep(0.0, -0.18, ny - sheen_y) * 0.18
                    sr, sg, sb = lerp(sr, 255, sh_a), lerp(sg, 255, sh_a), lerp(sb, 255, sh_a)

                r = lerp(r, sr, scr_cov)
                g = lerp(g, sg, scr_cov)
                b = lerp(b, sb, scr_cov)

            # Iconic iOS 6 top curved glass highlight (symmetric!)
            arc_y = 0.44 * hi - 0.10 * hi * ((nx * 1.1) ** 2)
            if y < arc_y + hi * 0.04:
                g_mask = 1.0 - smoothstep(arc_y - hi * 0.02, arc_y + hi * 0.02, y)
                g_fade = lerp(0.32, 0.09, max(0.0, min(1.0, y / max(1.0, arc_y))))
                ga = g_mask * g_fade
                r, g, b = lerp(r, 255, ga), lerp(g, 255, ga), lerp(b, 255, ga)

            # Crisp 1px symmetric inner bevel highlight
            if 0.0 <= edge_dist <= bevel:
                ba = (1.0 - edge_dist / bevel) * (0.48 if y < hi * 0.5 else 0.18)
                r, g, b = lerp(r, 255, ba), lerp(g, 255, ba), lerp(b, 255, ba)

            buf[idx] = clamp(r)
            buf[idx + 1] = clamp(g)
            buf[idx + 2] = clamp(b)
            buf[idx + 3] = clamp(alpha * 255.0)
            idx += 4

    return downsample_2x(size, size, buf)


def verify_icon_symmetry(name, size, rgba):
    asym = 0
    max_diff = 0
    stride = size * 4
    for y in range(size):
        row = y * stride
        for x in range(size // 2):
            mx = size - 1 - x
            for c in range(4):
                d = abs(rgba[row + x * 4 + c] - rgba[row + mx * 4 + c])
                if d > 0:
                    asym += 1
                    if d > max_diff:
                        max_diff = d
    assert asym == 0, f"{name}: asymmetry detected! asym_vals={asym} max_diff={max_diff}"
    print(f"  OK symmetry {name} ({size}x{size}): asym_vals=0 max_diff=0")


def render_nav_bar(width, height):
    """Authentic glossy dark-rose/slate iOS 6 navigation bar."""
    buf = bytearray(width * height * 4)
    idx = 0
    for y in range(height):
        t = y / max(1, height - 1)
        if t < 0.49:
            u = t / 0.49
            r, g, b = lerp(196, 152, u), lerp(96, 62, u), lerp(128, 92, u)
        else:
            u = (t - 0.49) / 0.51
            r, g, b = lerp(126, 98, u), lerp(44, 30, u), lerp(74, 54, u)
        if y == 0:
            r, g, b = lerp(r, 255, 0.32), lerp(g, 255, 0.32), lerp(b, 255, 0.32)
        elif y == height - 1:
            r, g, b = 56, 18, 34
        for _ in range(width):
            buf[idx] = clamp(r)
            buf[idx + 1] = clamp(g)
            buf[idx + 2] = clamp(b)
            buf[idx + 3] = 255
            idx += 4
    return bytes(buf)


def render_launch(width, height, scale=1):
    buf = bytearray(width * height * 4)
    nav_h = 64 * scale
    tab_h = 49 * scale
    stripe_w = max(1, 2 * scale)
    period = 4 * scale
    idx = 0
    for y in range(height):
        for x in range(width):
            if y < nav_h:
                t = y / max(1, nav_h - 1)
                if t < 0.31:
                    r, g, b = 22, 24, 28
                else:
                    u = (t - 0.31) / 0.69
                    r, g, b = lerp(188, 102, u), lerp(88, 34, u), lerp(120, 58, u)
            elif y >= height - tab_h:
                u = (y - (height - tab_h)) / max(1, tab_h - 1)
                r, g, b = lerp(48, 22, u), lerp(50, 24, u), lerp(54, 26, u)
            else:
                if (x % period) < stripe_w:
                    r, g, b = 224, 226, 232
                else:
                    r, g, b = 212, 216, 222
            buf[idx] = clamp(r)
            buf[idx + 1] = clamp(g)
            buf[idx + 2] = clamp(b)
            buf[idx + 3] = 255
            idx += 4
    return bytes(buf)


def render_tab_icon(size, kind):
    """Crisp white alpha-mask icons (iOS 6 UITabBarItem tints them automatically)."""
    hi = size * 2
    buf = bytearray(hi * hi * 4)
    idx = 0
    for y in range(hi):
        ny = (y / (hi - 1) - 0.5) * 2.0
        for x in range(hi):
            nx = (x / (hi - 1) - 0.5) * 2.0
            a = 0.0
            if kind == "home":
                # Retro TV / play icon
                box = sd_rounded_box(nx, ny - 0.10, 0.72, 0.50, 0.14)
                ant_l = sd_segment(nx, ny, -0.34, -0.74, -0.10, -0.40)
                ant_r = sd_segment(nx, ny, 0.34, -0.74, 0.10, -0.40)
                body = 1.0 - smoothstep(-0.04, 0.04, box)
                inner = 1.0 - smoothstep(-0.04, 0.04, sd_rounded_box(nx, ny - 0.10, 0.54, 0.33, 0.06))
                # Play triangle cutout inside
                tri = (nx > -0.18 and nx < 0.24 and abs(ny - 0.10) < (0.24 - nx) * 0.55)
                a = max(body - inner * (0.0 if tri else 1.0), 1.0 - smoothstep(0.06, 0.10, min(ant_l, ant_r)))
            elif kind == "search":
                ring_d = abs(math.hypot(nx + 0.10, ny + 0.10) - 0.44)
                handle_d = sd_segment(nx, ny, 0.22, 0.22, 0.68, 0.68)
                a = 1.0 - smoothstep(0.09, 0.15, min(ring_d, handle_d))
            elif kind == "cache":
                shaft = sd_segment(nx, ny, 0.0, -0.68, 0.0, 0.28)
                l_ar = sd_segment(nx, ny, -0.36, -0.04, 0.0, 0.30)
                r_ar = sd_segment(nx, ny, 0.36, -0.04, 0.0, 0.30)
                tray_b = sd_segment(nx, ny, -0.66, 0.62, 0.66, 0.62)
                tray_l = sd_segment(nx, ny, -0.66, 0.34, -0.66, 0.62)
                tray_r = sd_segment(nx, ny, 0.66, 0.34, 0.66, 0.62)
                d = min(shaft, l_ar, r_ar, tray_b, tray_l, tray_r)
                a = 1.0 - smoothstep(0.08, 0.14, d)
            elif kind == "history":
                ring = abs(math.hypot(nx, ny) - 0.62)
                h1 = sd_segment(nx, ny, 0.0, 0.0, 0.0, -0.36)
                h2 = sd_segment(nx, ny, 0.0, 0.0, 0.30, 0.16)
                a = 1.0 - smoothstep(0.07, 0.13, min(ring, h1, h2))
            elif kind == "me":
                head = math.hypot(nx, ny + 0.30) - 0.32
                shld = sd_rounded_box(nx, ny - 0.52, 0.58, 0.36, 0.34)
                a = 1.0 - smoothstep(-0.04, 0.04, min(head, shld))
            buf[idx] = 255
            buf[idx + 1] = 255
            buf[idx + 2] = 255
            buf[idx + 3] = clamp(a * 255.0)
            idx += 4
    return downsample_2x(size, size, buf)


def render_placeholder(width, height):
    buf = bytearray(width * height * 4)
    idx = 0
    cx, cy = width * 0.5, height * 0.5
    s = min(width, height)
    for y in range(height):
        t = y / max(1, height - 1)
        for x in range(width):
            r = lerp(228, 200, t)
            g = lerp(224, 198, t)
            b = lerp(230, 208, t)
            nx = (x - cx) / (s * 0.45)
            ny = (y - cy) / (s * 0.45)
            d = sd_rounded_box(nx, ny, 0.62, 0.42, 0.14)
            cov = 1.0 - smoothstep(-0.04, 0.04, d)
            if cov > 0.0:
                r = lerp(r, 178, cov * 0.45)
                g = lerp(g, 168, cov * 0.45)
                b = lerp(b, 176, cov * 0.45)
            buf[idx] = clamp(r)
            buf[idx + 1] = clamp(g)
            buf[idx + 2] = clamp(b)
            buf[idx + 3] = 255
            idx += 4
    return bytes(buf)


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    print("Generating SkeuoBili iOS 6 skeuomorphic assets...")

    for name, sz in [
        ("Icon-Small.png", 29), ("Icon-Small@2x.png", 58),
        ("Icon.png", 57), ("Icon@2x.png", 114),
        ("Icon-72.png", 72), ("Icon-72@2x.png", 144),
    ]:
        px = render_app_icon(sz)
        verify_icon_symmetry(name, sz, px)
        write_png(os.path.join(OUT_DIR, name), sz, sz, px)

    write_png(os.path.join(OUT_DIR, "nav_bar_bg.png"), 1, 44, render_nav_bar(1, 44))
    write_png(os.path.join(OUT_DIR, "nav_bar_bg@2x.png"), 2, 88, render_nav_bar(2, 88))

    for name, w, h, sc in [
        ("Default.png", 320, 480, 1),
        ("Default@2x.png", 640, 960, 2),
        ("Default-568h@2x.png", 640, 1136, 2),
        ("Default-Portrait~ipad.png", 768, 1024, 1),
        ("Default-Portrait@2x~ipad.png", 1536, 2048, 2),
        ("Default-Landscape~ipad.png", 1024, 768, 1),
    ]:
        write_png(os.path.join(OUT_DIR, name), w, h, render_launch(w, h, sc))

    for kind in ("home", "search", "cache", "history", "me"):
        write_png(os.path.join(OUT_DIR, f"tab_{kind}.png"), 30, 30, render_tab_icon(30, kind))
        write_png(os.path.join(OUT_DIR, f"tab_{kind}@2x.png"), 60, 60, render_tab_icon(60, kind))

    write_png(os.path.join(OUT_DIR, "cover_placeholder.png"), 160, 100, render_placeholder(160, 100))
    write_png(os.path.join(OUT_DIR, "cover_placeholder@2x.png"), 320, 200, render_placeholder(320, 200))
    print(f"All assets written to {OUT_DIR}")


if __name__ == "__main__":
    main()
