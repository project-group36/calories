"""產生 Android 桌面圖示：白底、綠色 "cal"（字型 Arial Rounded MT Bold，顏色 #6DAA1E）。

輸出到 mobile/android/app/src/main/res：
- mipmap-*/ic_launcher_foreground.png：Android 8 以上的 adaptive icon 前景（108dp、透明底），
  白色背景在 values/colors.xml，組合方式在 mipmap-anydpi-v26/ic_launcher.xml。
- mipmap-*/ic_launcher.png：Android 8 以前用的舊式圖示（48dp 白色圓形）。

用法（repo 根目錄，需要 Pillow）：python tools/app_icon/make_icon.py [字型檔]
"""
from __future__ import annotations

import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

TEXT = "cal"
GREEN = (0x6D, 0xAA, 0x1E)
FONT = sys.argv[1] if len(sys.argv) > 1 else "C:/Windows/Fonts/ARLRDBD.TTF"
RES = Path(__file__).resolve().parents[2] / "mobile/android/app/src/main/res"
DENSITIES = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}
SUPERSAMPLE = 4  # 先畫大圖再縮小，字的邊緣比較平滑


def render(size: int, width_ratio: float, bg: tuple[int, int, int, int]) -> Image.Image:
    """size×size 的圖，文字寬度約為 width_ratio×size，依字的實際外框置中。"""
    big = size * SUPERSAMPLE
    im = Image.new("RGBA", (big, big), bg)
    draw = ImageDraw.Draw(im)
    probe = ImageFont.truetype(FONT, 100)
    font = ImageFont.truetype(FONT, int(100 * width_ratio * big / draw.textbbox((0, 0), TEXT, font=probe)[2]))
    x0, y0, x1, y1 = draw.textbbox((0, 0), TEXT, font=font)
    draw.text(((big - (x1 - x0)) / 2 - x0, (big - (y1 - y0)) / 2 - y0), TEXT, font=font, fill=GREEN + (255,))
    return im.resize((size, size), Image.LANCZOS)


def main() -> None:
    for name, scale in DENSITIES.items():
        folder = RES / f"mipmap-{name}"
        # 前景 108dp；桌面裁成圓形後看得到的大約是中間 72dp，字寬 0.37×108 ≈ 0.55×72
        render(round(108 * scale), 0.37, GREEN + (0,)).save(folder / "ic_launcher_foreground.png")
        n = round(48 * scale)
        square = render(n * SUPERSAMPLE, 0.55, (255, 255, 255, 255))
        mask = Image.new("L", square.size, 0)
        ImageDraw.Draw(mask).ellipse((0, 0, square.width - 1, square.height - 1), fill=255)
        legacy = Image.new("RGBA", square.size, (255, 255, 255, 0))
        legacy.paste(square, (0, 0), mask)
        legacy.resize((n, n), Image.LANCZOS).save(folder / "ic_launcher.png")
    print(f"已更新 {RES}")


if __name__ == "__main__":
    main()
