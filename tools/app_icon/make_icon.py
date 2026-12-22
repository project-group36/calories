"""Generate the CalBalance ring and Android launcher icons with Python 3.

Run python tools/app_icon/make_icon.py from any working directory.
The Flutter wordmark uses the same transparent ring as the launcher.
"""

from pathlib import Path
from struct import pack
from zlib import compress, crc32

MOBILE = Path(__file__).resolve().parents[2] / "mobile"
RES = MOBILE / "android/app/src/main/res"
DENSITIES = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}
CREAM = "FAF8EF"
GREEN = (99, 132, 97)
ORANGE = (219, 112, 74)
SAMPLES = 4


def pixel(x, y, radius, background_radius):
    """Sample a pixel on the poster ring, including both circular edges."""
    red = green = blue = alpha = 0
    inner = (radius * 19 / 33) ** 2
    for row in range(SAMPLES):
        dy = y + (row + 0.5) / SAMPLES
        for col in range(SAMPLES):
            dx = x + (col + 0.5) / SAMPLES
            distance = dx * dx + dy * dy
            if inner <= distance <= radius * radius:
                # The poster rotates the top quarter counterclockwise.
                color = ORANGE if dx < 0 and dy < 0 else GREEN
            elif distance < background_radius * background_radius:
                color = bytes.fromhex(CREAM)
            else:
                continue
            r, g, b = color
            red += r
            green += g
            blue += b
            alpha += 1
    if not alpha:
        return bytes(4)
    return bytes((red // alpha, green // alpha, blue // alpha,
                  round(255 * alpha / SAMPLES ** 2)))


def chunk(tag, data):
    return pack(">I", len(data)) + tag + data + pack(">I", crc32(tag + data))


def write_icon(path, size, diameter, *, legacy=False):
    """Write an RGBA PNG with unfiltered scanlines and no external dependencies."""
    path.parent.mkdir(parents=True, exist_ok=True)
    half = size / 2
    pixels = bytearray()
    for y in range(size):
        pixels.append(0)
        for x in range(size):
            pixels.extend(pixel(x - half, y - half, diameter / 2, half if legacy else 0))
    header = pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0)
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header)
                     + chunk(b"IDAT", compress(pixels, 9)) + chunk(b"IEND", b""))


def main():
    write_icon(MOBILE / "assets/calbalance.png", 192, 192)
    for density, scale in DENSITIES.items():
        folder = RES / f"mipmap-{density}"
        # A 54dp mark fills three quarters of the visible 72dp adaptive viewport.
        write_icon(folder / "ic_launcher_foreground.png", round(108 * scale), 54 * scale)
        write_icon(folder / "ic_launcher.png", round(48 * scale), 36 * scale, legacy=True)
    (RES / "values/colors.xml").write_bytes(
        ('<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
         f'    <color name="ic_launcher_background">#{CREAM}</color>\n'
         '</resources>\n').encode()
    )


if __name__ == "__main__":
    main()
