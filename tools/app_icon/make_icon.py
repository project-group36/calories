"""產生 Android 桌面圖示：淺綠底（#E7F3CF，App 的 limeSoft）、墨綠 "cal"（Arial Rounded MT Bold 再加粗，#2E5A1C）。

輸出到 mobile/android/app/src/main/res：
- mipmap-*/ic_launcher_foreground.png：Android 8 以上的 adaptive icon 前景（108dp、透明底），
  淺綠背景在 values/colors.xml（改 BG 時兩邊要一起改），組合方式在 mipmap-anydpi-v26/ic_launcher.xml。
- mipmap-*/ic_launcher.png：Android 8 以前用的舊式圖示（48dp 淺綠圓形）。

用法（repo 根目錄，需要 Pillow）：python tools/app_icon/make_icon.py [字型檔]
"""
from __future__ import annotations

import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

TEXT = "cal"
GREEN = (0x2E, 0x5A, 0x1C)  # 墨綠
BG = (0xE7, 0xF3, 0xCF)
FG_RATIO, LEGACY_RATIO = 0.46, 0.68  # 字寬佔整張圖的比例
STROKE = 0.035  # 字的外框加粗，佔字型大小的比例（0 = 原本粗細）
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
    probe_w = draw.textbbox((0, 0), TEXT, font=probe, stroke_width=round(100 * STROKE))[2]
    size_pt = int(100 * width_ratio * big / probe_w)
    font, stroke = ImageFont.truetype(FONT, size_pt), round(size_pt * STROKE)
    x0, y0, x1, y1 = draw.textbbox((0, 0), TEXT, font=font, stroke_width=stroke)
    draw.text(((big - (x1 - x0)) / 2 - x0, (big - (y1 - y0)) / 2 - y0), TEXT, font=font, fill=GREEN + (255,),
              stroke_width=stroke, stroke_fill=GREEN + (255,))
    return im.resize((size, size), Image.LANCZOS)


def main() -> None:
    for name, scale in DENSITIES.items():
        folder = RES / f"mipmap-{name}"
        # 前景 108dp；桌面裁成圓形後看得到的大約是中間 72dp，字寬 0.46×108 ≈ 0.69×72（仍在 66dp 安全區內）
        render(round(108 * scale), FG_RATIO, GREEN + (0,)).save(folder / "ic_launcher_foreground.png")
        n = round(48 * scale)
        square = render(n * SUPERSAMPLE, LEGACY_RATIO, BG + (255,))
        mask = Image.new("L", square.size, 0)
        ImageDraw.Draw(mask).ellipse((0, 0, square.width - 1, square.height - 1), fill=255)
        legacy = Image.new("RGBA", square.size, BG + (0,))
        legacy.paste(square, (0, 0), mask)
        legacy.resize((n, n), Image.LANCZOS).save(folder / "ic_launcher.png")
    print(f"已更新 {RES}")


if __name__ == "__main__":
    main()
