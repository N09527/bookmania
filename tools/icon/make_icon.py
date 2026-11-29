#!/usr/bin/env python3
"""Bookmania's app icon (2026-11-29 design): an open book of frosted glass on a deep teal gradient, the left page
with lines of text, the right page with comic panels, a page fanned out behind each, and a soft glow. Drawn after the
reference image the owner supplied; every shape is defined here, in the reference's coordinates (a 1932 px square,
the spine at x = 966), and scaled for each output.

Writes SVG files into OUT (default: ./build-icon):
  ios-1024.svg              the iOS app icon (opaque square; iOS rounds the corners)
  android-foreground.svg    the adaptive icon's foreground, 108 x 108 dp (transparent; render at 108/162/216/324/432 px)
  readme-logo.svg           the README's logo (rounded square)
and prints the Android vector drawables for the background and the monochrome (themed icon) layers when asked:
  make_icon.py OUT          SVG files
  make_icon.py --android-background
  make_icon.py --android-monochrome
render.js turns the SVG files into PNG files with the preinstalled Chromium (Playwright).
"""
import math
import sys

SPINE_X = 966.0
CENTER = (966.0, 956.0)  # the centre of the book's bounding box (x 389..1543, y 454..1458)
BOOK_WIDTH = 1154.0

# Pages, in the reference's coordinates: (outer top, spine top, spine bottom, outer bottom).
LEFT_FRONT = [(466, 454), (962, 634), (960, 1454), (466, 1232)]
LEFT_BACK = [(389, 536), (956, 702), (952, 1458), (389, 1300)]


def mirror(points):
    return [(2 * SPINE_X - x, y) for x, y in points]


RIGHT_FRONT = mirror(LEFT_FRONT)
RIGHT_BACK = mirror(LEFT_BACK)

# Lines of text on the left page: (v, [(u0, u1), ...]); u runs from the outer edge (0) to the spine (1), v from the
# top (0) to the bottom (1).
ROWS = [0.128 + k * 0.092 for k in range(9)]
TEXT = [
    (ROWS[0], [(0.117, 0.885)]),
    (ROWS[1], [(0.117, 0.62)]),
    (ROWS[2], [(0.117, 0.47)]),
    (ROWS[3], [(0.117, 0.47)]),
    (ROWS[4], [(0.117, 0.885)]),
    (ROWS[5], [(0.117, 0.35), (0.41, 0.885)]),
    (ROWS[6], [(0.117, 0.885)]),
    (ROWS[7], [(0.117, 0.62)]),
    (ROWS[8], [(0.117, 0.35), (0.41, 0.885)]),
]
TEXT_BLOCK = ((0.55, 0.885), (ROWS[2] - 0.035, ROWS[3] + 0.035))  # an illustration among the lines
BAR = 27.0  # thickness of a line of text

# Comic panels on the right page: ((s0, s1), (v0, v1)); s runs from the spine (0) to the outer edge (1).
PANELS = [
    ((0.11, 0.48), (0.085, 0.335)),
    ((0.53, 0.885), (0.085, 0.335)),
    ((0.11, 0.885), (0.385, 0.615)),
    ((0.11, 0.48), (0.665, 0.905)),
    ((0.53, 0.885), (0.665, 0.905)),
]


def bilinear(quad, u, v):
    """The point at (u, v) of a page: u across from the quad's first/fourth corner to its second/third, v down."""
    (ax, ay), (bx, by), (cx, cy), (dx, dy) = quad
    tx, ty = ax + (bx - ax) * u, ay + (by - ay) * u
    bx2, by2 = dx + (cx - dx) * u, dy + (cy - dy) * u
    return tx + (bx2 - tx) * v, ty + (by2 - ty) * v


def right_point(quad, s, v):
    """The right page's point at (s, v): s from the spine (0) to the outer edge (1)."""
    outer_top, spine_top, spine_bottom, outer_bottom = quad
    return bilinear([spine_top, outer_top, outer_bottom, spine_bottom], s, v)


class Canvas:
    """Maps the reference's coordinates to an output canvas: the book scaled to `book_width` and centred on
    (cx, cy)."""

    def __init__(self, size, book_width, cx, cy):
        self.size = size
        self.k = book_width / BOOK_WIDTH
        self.cx, self.cy = cx, cy

    def p(self, point):
        x, y = point
        return ((x - CENTER[0]) * self.k + self.cx, (y - CENTER[1]) * self.k + self.cy)

    def d(self, value):
        return value * self.k


def fmt(value):
    text = f"{value:.2f}".rstrip("0").rstrip(".")
    return "0" if text in ("-0", "") else text


def rounded_path(points, radius):
    """A closed path through `points` with each corner rounded (a quadratic curve over a cut of `radius`)."""
    n = len(points)
    corners = []
    for i in range(n):
        px, py = points[i]
        ax, ay = points[i - 1]
        bx, by = points[(i + 1) % n]
        la = math.hypot(ax - px, ay - py)
        lb = math.hypot(bx - px, by - py)
        r = min(radius, la * 0.45, lb * 0.45)
        a = (px + (ax - px) * r / la, py + (ay - py) * r / la)
        b = (px + (bx - px) * r / lb, py + (by - py) * r / lb)
        corners.append((a, (px, py), b))
    out = [f"M{fmt(corners[0][2][0])},{fmt(corners[0][2][1])}"]
    for i in list(range(1, n)) + [0]:
        a, p, b = corners[i]
        out.append(f"L{fmt(a[0])},{fmt(a[1])}Q{fmt(p[0])},{fmt(p[1])} {fmt(b[0])},{fmt(b[1])}")
    out.append("Z")
    return "".join(out)


def bar_polygon(p0, p1, thickness):
    """A line of text from p0 to p1 as a quadrilateral (for the monochrome layer, where it is cut out)."""
    dx, dy = p1[0] - p0[0], p1[1] - p0[1]
    length = math.hypot(dx, dy)
    nx, ny = -dy / length * thickness / 2, dx / length * thickness / 2
    return [(p0[0] + nx, p0[1] + ny), (p1[0] + nx, p1[1] + ny), (p1[0] - nx, p1[1] - ny), (p0[0] - nx, p0[1] - ny)]


def text_segments(canvas):
    """The lines of text as (start, end) in the canvas, their round caps inside the given range."""
    cap = (BAR / 2) / (LEFT_FRONT[1][0] - LEFT_FRONT[0][0])
    for v, parts in TEXT:
        for u0, u1 in parts:
            yield canvas.p(bilinear(LEFT_FRONT, u0 + cap, v)), canvas.p(bilinear(LEFT_FRONT, u1 - cap, v))


def text_block(canvas):
    (u0, u1), (v0, v1) = TEXT_BLOCK
    return [canvas.p(bilinear(LEFT_FRONT, u, v)) for u, v in ((u0, v0), (u1, v0), (u1, v1), (u0, v1))]


def panel_quads(canvas):
    for (s0, s1), (v0, v1) in PANELS:
        yield [canvas.p(right_point(RIGHT_FRONT, s, v)) for s, v in ((s0, v0), (s1, v0), (s1, v1), (s0, v1))]


def page(canvas, quad):
    return rounded_path([canvas.p(point) for point in quad], canvas.d(30))


def book_svg(canvas):
    """The book: glows, the pages behind, the pages, their contents."""
    k = canvas.d
    lb, rb, lf, rf = (page(canvas, q) for q in (LEFT_BACK, RIGHT_BACK, LEFT_FRONT, RIGHT_FRONT))
    gradient = lambda quad_a, quad_b: (canvas.p(quad_a), canvas.p(quad_b))
    (l1, l2), (r1, r2) = gradient(LEFT_FRONT[0], LEFT_FRONT[2]), gradient(RIGHT_FRONT[0], RIGHT_FRONT[2])
    (lb1, lb2), (rb1, rb2) = gradient(LEFT_BACK[0], LEFT_BACK[2]), gradient(RIGHT_BACK[0], RIGHT_BACK[2])
    parts = [f"""<defs>
  <filter id="glow" x="-40%" y="-40%" width="180%" height="180%"><feGaussianBlur stdDeviation="{fmt(k(40))}"/></filter>
  <linearGradient id="leftFront" gradientUnits="userSpaceOnUse" x1="{fmt(l1[0])}" y1="{fmt(l1[1])}" x2="{fmt(l2[0])}" y2="{fmt(l2[1])}">
    <stop offset="0" stop-color="#E6F5F0"/><stop offset="0.55" stop-color="#BEDFD4"/><stop offset="1" stop-color="#97C4B6"/>
  </linearGradient>
  <linearGradient id="rightFront" gradientUnits="userSpaceOnUse" x1="{fmt(r1[0])}" y1="{fmt(r1[1])}" x2="{fmt(r2[0])}" y2="{fmt(r2[1])}">
    <stop offset="0" stop-color="#F8C3AB"/><stop offset="0.5" stop-color="#F09C84"/><stop offset="1" stop-color="#DE664E"/>
  </linearGradient>
  <linearGradient id="leftBack" gradientUnits="userSpaceOnUse" x1="{fmt(lb1[0])}" y1="{fmt(lb1[1])}" x2="{fmt(lb2[0])}" y2="{fmt(lb2[1])}">
    <stop offset="0" stop-color="#A9D3C3"/><stop offset="1" stop-color="#7DB3A1"/>
  </linearGradient>
  <linearGradient id="rightBack" gradientUnits="userSpaceOnUse" x1="{fmt(rb1[0])}" y1="{fmt(rb1[1])}" x2="{fmt(rb2[0])}" y2="{fmt(rb2[1])}">
    <stop offset="0" stop-color="#CF8A72"/><stop offset="1" stop-color="#A65A47"/>
  </linearGradient>
</defs>""",
        # The glow around the book: mint on the left, coral on the right.
        f'<g filter="url(#glow)"><path d="{lf}" fill="#DDF7EE" opacity="0.42"/><path d="{rf}" fill="#FF9479" opacity="0.52"/></g>',
        f'<path d="{lb}" fill="url(#leftBack)" opacity="0.88" stroke="#FFFFFF" stroke-opacity="0.22" stroke-width="{fmt(k(3))}"/>',
        f'<path d="{rb}" fill="url(#rightBack)" opacity="0.88" stroke="#FFFFFF" stroke-opacity="0.18" stroke-width="{fmt(k(3))}"/>',
        f'<path d="{lf}" fill="url(#leftFront)" opacity="0.9" stroke="#FFFFFF" stroke-opacity="0.55" stroke-width="{fmt(k(3.5))}"/>',
        f'<path d="{rf}" fill="url(#rightFront)" opacity="0.96" stroke="#FFE3D8" stroke-opacity="0.55" stroke-width="{fmt(k(3.5))}"/>',
    ]
    lines = "".join(f"M{fmt(a[0])},{fmt(a[1])}L{fmt(b[0])},{fmt(b[1])}" for a, b in text_segments(canvas))
    parts.append(f'<path d="{lines}" stroke="#F6FCFA" stroke-opacity="0.9" stroke-width="{fmt(k(BAR))}" stroke-linecap="round" fill="none"/>')
    parts.append(f'<path d="{rounded_path(text_block(canvas), k(14))}" fill="#F6FCFA" opacity="0.78"/>')
    for quad in panel_quads(canvas):
        parts.append(f'<path d="{rounded_path(quad, k(16))}" fill="#FFFFFF" fill-opacity="0.24" stroke="#FFFFFF" stroke-opacity="0.16" stroke-width="{fmt(k(2.5))}"/>')
    return "\n".join(parts)


BACKGROUND_STOPS = [(0, "#15655F"), (0.5, "#075049"), (1, "#012725")]


def background_svg(size, x0=0.0, x1=None):
    """The teal background: a diagonal gradient and a soft light in the upper left."""
    x1 = size if x1 is None else x1
    stops = "".join(f'<stop offset="{o}" stop-color="{c}"/>' for o, c in BACKGROUND_STOPS)
    return (f'<defs><linearGradient id="bg" gradientUnits="userSpaceOnUse" x1="{fmt(x0)}" y1="{fmt(x0)}" x2="{fmt(x1)}" y2="{fmt(x1)}">{stops}</linearGradient>'
            f'<radialGradient id="light" gradientUnits="userSpaceOnUse" cx="{fmt(x0 + (x1 - x0) * 0.12)}" cy="{fmt(x0 + (x1 - x0) * 0.08)}" r="{fmt((x1 - x0) * 0.75)}">'
            f'<stop offset="0" stop-color="#2A8A80" stop-opacity="0.45"/><stop offset="1" stop-color="#2A8A80" stop-opacity="0"/></radialGradient></defs>'
            f'<rect width="{size}" height="{size}" fill="url(#bg)"/><rect width="{size}" height="{size}" fill="url(#light)"/>')


def svg(size, body, extra=""):
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="{size}" height="{size}" viewBox="0 0 {size} {size}"{extra}>\n{body}\n</svg>\n'


# Sizes: the iOS icon's book is 66 % of its width (the reference's: 60 %; the 1.4 icon's: 46 %). Android's adaptive
# icon shows the middle 72 of its 108 dp, and keeps what matters inside a 66 dp circle: the book is 52 dp wide there.
IOS_BOOK = 0.66
ANDROID_BOOK_DP = 52.0


def ios_svg():
    canvas = Canvas(1024, 1024 * IOS_BOOK, 512, 512)
    return svg(1024, background_svg(1024) + "\n" + book_svg(canvas))


def android_foreground_svg():
    canvas = Canvas(108, ANDROID_BOOK_DP, 54, 54)
    return svg(108, book_svg(canvas))


def readme_svg():
    canvas = Canvas(108, 108 * IOS_BOOK, 54, 54)
    body = (f'<defs><clipPath id="r"><rect width="108" height="108" rx="24"/></clipPath></defs>\n'
            f'<g clip-path="url(#r)">{background_svg(108)}\n{book_svg(canvas)}</g>')
    return svg(108, body, ' role="img" aria-label="Bookmania"')


def android_background_xml():
    # The visible part of the 108 dp canvas is the middle 72 dp: the gradient runs across that part.
    items = "\n".join(f'                <item android:offset="{o}" android:color="#FF{c[1:]}" />' for o, c in BACKGROUND_STOPS)
    return f'''<?xml version="1.0" encoding="utf-8"?>
<!-- Bookmania launcher icon background (2026-11-29): a deep teal gradient. Generated by tools/icon/make_icon.py. -->
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    xmlns:aapt="http://schemas.android.com/aapt"
    android:width="108dp"
    android:height="108dp"
    android:viewportWidth="108"
    android:viewportHeight="108">
    <path android:pathData="M0,0h108v108h-108z">
        <aapt:attr name="android:fillColor">
            <gradient
                android:type="linear"
                android:startX="18"
                android:startY="18"
                android:endX="90"
                android:endY="90">
{items}
            </gradient>
        </aapt:attr>
    </path>
    <path android:pathData="M0,0h108v108h-108z">
        <aapt:attr name="android:fillColor">
            <gradient
                android:type="radial"
                android:centerX="26.6"
                android:centerY="23.8"
                android:gradientRadius="54">
                <item android:offset="0" android:color="#732A8A80" />
                <item android:offset="1" android:color="#002A8A80" />
            </gradient>
        </aapt:attr>
    </path>
</vector>
'''


def android_monochrome_xml():
    """The themed icon (Android 13+): the book's shape, the pages behind at half strength, the text and the panels
    cut out of the pages."""
    canvas = Canvas(108, ANDROID_BOOK_DP, 54, 54)
    k = canvas.d
    back = page(canvas, LEFT_BACK) + page(canvas, RIGHT_BACK)
    holes = [rounded_path(bar_polygon(a, b, k(BAR)), k(BAR / 2)) for a, b in text_segments(canvas)]
    holes.append(rounded_path(text_block(canvas), k(14)))
    holes += [rounded_path(quad, k(16)) for quad in panel_quads(canvas)]
    front = page(canvas, LEFT_FRONT) + page(canvas, RIGHT_FRONT) + "".join(holes)
    return f'''<?xml version="1.0" encoding="utf-8"?>
<!-- Bookmania themed launcher icon (2026-11-29): the open book with lines of text and comic panels cut out.
     Generated by tools/icon/make_icon.py. -->
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp"
    android:height="108dp"
    android:viewportWidth="108"
    android:viewportHeight="108">
    <path
        android:fillColor="#FFFFFF"
        android:fillAlpha="0.5"
        android:pathData="{back}" />
    <path
        android:fillColor="#FFFFFF"
        android:fillType="evenOdd"
        android:pathData="{front}" />
</vector>
'''


def main(argv):
    if argv[1:2] == ["--android-background"]:
        sys.stdout.write(android_background_xml())
        return
    if argv[1:2] == ["--android-monochrome"]:
        sys.stdout.write(android_monochrome_xml())
        return
    import os
    out = argv[1] if len(argv) > 1 else "build-icon"
    os.makedirs(out, exist_ok=True)
    for name, text in (("ios-1024.svg", ios_svg()), ("android-foreground.svg", android_foreground_svg()),
                       ("readme-logo.svg", readme_svg())):
        with open(os.path.join(out, name), "w", encoding="utf-8") as f:
            f.write(text)
        print(os.path.join(out, name))


if __name__ == "__main__":
    main(sys.argv)
