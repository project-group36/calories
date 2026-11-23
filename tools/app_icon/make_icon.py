"""產生 Android 桌面圖示：淺綠底（#E7F3CF）、綠色手繪風 "cal"（配色同 App 設定頁的圖示）（Arial Rounded MT Bold，邊緣微微不規則、帶一點顆粒）。

輸出到 mobile/android/app/src/main/res：
- mipmap-*/ic_launcher_foreground.png：Android 8 以上的 adaptive icon 前景（108dp、透明底），
  背景色在 values/colors.xml（改 BG 時兩邊要一起改），組合方式在 mipmap-anydpi-v26/ic_launcher.xml。
- mipmap-*/ic_launcher.png：Android 8 以前用的舊式圖示（48dp 圓形）。

先畫一張大的母圖再縮成各尺寸，所以每個尺寸的筆觸都一樣；亂數有固定種子，重跑結果相同。
用法（repo 根目錄，需要 Pillow）：python tools/app_icon/make_icon.py [字型檔]
"""
from __future__ import annotations

import random
import sys
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

TEXT = "cal"
INK = (0x4E, 0x8B, 0x12)  # App 的 limeInk（和設定頁圖示同色）
BG = (0xE7, 0xF3, 0xCF)  # App 的 limeSoft
FG_RATIO = 0.46  # 前景圖中字寬佔整張的比例；桌面裁成圓形後看得到中間約 72dp，約佔 0.69（仍在 66dp 安全區內）
STROKE = 0.02  # 字的外框加粗，佔字型大小的比例（0 = 字型原本粗細）
WOBBLE = 34  # 邊緣不規則的程度（0 = 平滑）
SPECKS = 70  # 字裡面小斑點的數量
SEED = 36
FONT = sys.argv[1] if len(sys.argv) > 1 else "C:/Windows/Fonts/ARLRDBD.TTF"
RES = Path(__file__).resolve().parents[2] / "mobile/android/app/src/main/res"
DENSITIES = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}
MASTER = 108 * 4 * 4  # 母圖：xxxhdpi 前景的 4 倍


def _noise(size: int, cells: int, amp: int, rnd: random.Random) -> Image.Image:
    """以 128 為中心、±amp 的平滑雜訊（低解析度亂數放大），用來讓邊緣微微起伏。"""
    small = Image.frombytes("L", (cells, cells), bytes(128 + rnd.randint(-amp, amp) for _ in range(cells * cells)))
    return small.resize((size, size), Image.BICUBIC)


def text_mask() -> Image.Image:
    """MASTER×MASTER 的字形遮罩（255 = 字）。"""
    rnd = random.Random(SEED)
    mask = Image.new("L", (MASTER, MASTER), 0)
    draw = ImageDraw.Draw(mask)
    probe = ImageFont.truetype(FONT, 100)
    probe_w = draw.textbbox((0, 0), TEXT, font=probe, stroke_width=round(100 * STROKE))[2]
    size_pt = int(100 * FG_RATIO * MASTER / probe_w)
    font, stroke = ImageFont.truetype(FONT, size_pt), round(size_pt * STROKE)
    x0, y0, x1, y1 = draw.textbbox((0, 0), TEXT, font=font, stroke_width=stroke)
    draw.text(((MASTER - (x1 - x0)) / 2 - x0, (MASTER - (y1 - y0)) / 2 - y0), TEXT, font=font, fill=255,
              stroke_width=stroke, stroke_fill=255)
    if WOBBLE:
        # 模糊後加上兩種尺度的雜訊再取門檻：邊緣變成手繪般的輕微起伏，粗細平均不變
        soft = mask.filter(ImageFilter.GaussianBlur(MASTER / 180))
        for cells, amp in ((MASTER // 40, WOBBLE), (MASTER // 12, WOBBLE // 2)):
            soft = ImageChops.add(soft, _noise(MASTER, cells, amp, rnd), offset=-128)
        mask = soft.point(lambda v: 255 if v >= 128 else 0)
    # 字裡面零星的小斑點，像粉筆或印刷的顆粒
    holes = ImageDraw.Draw(mask)
    for _ in range(SPECKS * 20):
        x, y = rnd.randrange(MASTER), rnd.randrange(MASTER)
        if mask.getpixel((x, y)) and SPECKS:
            r = rnd.uniform(MASTER / 900, MASTER / 450)
            holes.ellipse((x - r, y - r, x + r, y + r), fill=rnd.choice((0, 0, 90)))
    return mask.filter(ImageFilter.GaussianBlur(MASTER / 1400))


def main() -> None:
    mask = text_mask()
    fg = Image.new("RGBA", mask.size, INK + (0,))
    fg.putalpha(mask)
    # 舊式圖示：48dp 的圓，看得到的範圍相當於前景中間 72dp
    crop = round(MASTER * 18 / 108)
    legacy_master = Image.new("RGBA", mask.size, BG + (255,))
    legacy_master.alpha_composite(fg)
    legacy_master = legacy_master.crop((crop, crop, MASTER - crop, MASTER - crop))
    circle = Image.new("L", legacy_master.size, 0)
    ImageDraw.Draw(circle).ellipse((0, 0, circle.width - 1, circle.height - 1), fill=255)
    legacy_master.putalpha(circle)
    for name, scale in DENSITIES.items():
        folder = RES / f"mipmap-{name}"
        fg.resize((round(108 * scale),) * 2, Image.LANCZOS).save(folder / "ic_launcher_foreground.png")
        legacy_master.resize((round(48 * scale),) * 2, Image.LANCZOS).save(folder / "ic_launcher.png")
    print(f"done: {RES}")


if __name__ == "__main__":
    main()
