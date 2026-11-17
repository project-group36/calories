"""從陽明交大總務處「餐廳賣場」頁面下載各商家的「營養分析資訊」PDF，解析出每個品項的熱量。

資料來源：https://ga.nycu.edu.tw/ga/ch/app/artwebsite/view?module=artwebsite&id=33820
每個商家一份 PDF，表格為「品項 → 各食材 → 總計」，總計列的熱量就是一份的熱量。

用法（在 repo 根目錄）：
  backend\\.venv\\Scripts\\pip install pypdf
  backend\\.venv\\Scripts\\python tools\\campus_food\\fetch_nycu.py --out tools\\campus_food\\nycu_raw.csv
解析結果會再經過人工核對才合併進 campus_foods.csv（見 sources.md）。
"""
from __future__ import annotations

import argparse
import csv
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path
from urllib.parse import urljoin

import httpx

BASE = "https://ga.nycu.edu.tw"
PAGE = f"{BASE}/ga/ch/app/artwebsite/view?module=artwebsite&id=33820&serno=40c8c4ad-544e-4a9f-8a78-bf731bc5f07c"

# 商家 → 所在餐廳。頁面上的連結文字就是商家名稱。
STALLS = {
    "比司多": "研三舍餐廳", "御膳堂鴨肉飯": "研三舍餐廳", "李記小館": "研三舍餐廳", "義早早午餐": "研三舍餐廳",
    "細鳳果茶": "研三舍餐廳", "漢堡王": "研三舍餐廳",
    "SUBWAY": "第二餐廳", "茶壜": "第二餐廳", "拉亞漢堡": "第二餐廳", "強尼兄弟健康廚房": "第二餐廳",
    "太祖魷魚羹": "第二餐廳", "藤村屋滷味": "第二餐廳", "阿嬤的飯桶": "第二餐廳", "這家咖啡": "第二餐廳",
    "和食軒丼飯": "第二餐廳", "素怡園": "第二餐廳", "HERE SPACE(第二餐廳3樓輕食區)": "第二餐廳",
    "飲料類": "計中戶外餐亭", "點心類": "計中戶外餐亭", "鬆餅類": "計中戶外餐亭",
}
# 小木屋鬆餅的三份 PDF 連結文字只寫類別
DISPLAY = {"飲料類": "小木屋鬆餅", "點心類": "小木屋鬆餅", "鬆餅類": "小木屋鬆餅",
           "HERE SPACE(第二餐廳3樓輕食區)": "HERE SPACE"}

NUM = r"-?\d+(?:\.\d+)?"
# 類別 項次 其餘欄位。有些表漏印項次（只有「06  香蒜薄片吐司」），所以項次可省略；
# 漏印時若不認得這一列，它的總計會被算到上一個品項，造成錯誤。
ITEM_RE = re.compile(r"^\s*(\d{1,2})(?:\s+(\d{1,2}))?\s+(\S.*)$")


def is_item_line(m: re.Match, current_cat: int | None) -> bool:
    """有「類別 項次」就是品項列；只有類別時，必須和目前類別相同、且不是類別標題或數字開頭，才算品項（避免把價格、標題當成品項）。"""
    rest = m.group(3)
    if any(w in rest[:6] for w in TOTAL_WORDS) or "品項" in rest:
        return False
    if m.group(2):
        return True
    return current_cat is not None and int(m.group(1)) == current_cat and not re.match(r"[\d.$]", rest)
TOTAL_WORDS = ("總計", "統計")


def has_price_column(text: str) -> bool:
    return any(("售價" in line or "售項" in line) for line in text.splitlines()[:15])


def split_item_line(rest: str, with_price: bool) -> tuple[str, int | None, str]:
    """把「品名  售價  食材  數字…」拆開，回傳（品名, 售價, 品名之後的其餘文字）。欄位之間至少兩個空白。"""
    fields = re.split(r"\s{2,}", rest.strip())
    name = fields[0]
    price = None
    tail = fields[1:]
    if with_price:
        m = re.match(r"^(\S*?)\s*\$?(\d{1,4})$", name)  # 品名和售價只隔一個空白
        if m and m.group(1):
            name, price = m.group(1), int(m.group(2))
        elif tail and re.fullmatch(r"\$?\d{1,4}", tail[0]):
            price, tail = int(tail[0].lstrip("$")), tail[1:]
    return re.sub(r"\s+", "", name), price, "  ".join(tail)


@dataclass
class Item:
    code: str
    name: str
    price: int | None
    kcal: float | None = None
    row_kcal: float | None = None  # 品項那一列自己就帶數字（單一食材或廠商直接提供總值）
    notes: list[str] = field(default_factory=list)


def kcal_index(text: str) -> int:
    """依表頭判斷「熱量」是第幾個數字欄。多數表是 份量,蛋白質,脂肪,醣類,熱量；少數是 份量,熱量,蛋白質…"""
    for line in text.splitlines():
        if "熱量" in line and ("蛋白" in line or "脂肪" in line):
            return 1 if line.index("熱量") < line.index("蛋白" if "蛋白" in line else "脂肪") else 4
    return 4


def numbers_after(line: str, start: int = 0) -> list[float]:
    """取出一列中的數字欄。份量可能寫成「350cc」「60ml」；數字也可能直接黏著中文（「1033.4漢堡王提供」）。
    食藥署編號（如 J3500401、A0550601）是英文字母開頭，不會被當成數字。"""
    pat = rf"(?<![0-9A-Za-z.])({NUM})(?:cc|c\.c\.|ml|g)?(?![0-9A-Za-z.])"
    return [float(x) for x in re.findall(pat, line[start:], flags=re.I)]


def parse_coded(text: str) -> list[Item]:
    """有「類別 項次」編號的表格（大部分商家）。"""
    k = kcal_index(text)
    with_price = has_price_column(text)
    items: dict[str, Item] = {}
    current: Item | None = None
    current_cat: int | None = None
    for line in text.splitlines():
        m = ITEM_RE.match(line)
        if m and is_item_line(m, current_cat):
            current_cat = int(m.group(1))
            code = f"{int(m.group(1)):02d}-" + (f"{int(m.group(2)):02d}" if m.group(2) else "??")
            name, price, tail = split_item_line(m.group(3), with_price)
            if not name or re.fullmatch(r"[\d.$]+", name):
                name = ""  # 品名印在別列（例如下一頁），之後人工補上
            # 以「編號＋品名」當鍵：有些表的編號打錯或重複（例如兩個 03-01），
            # 同一品項跨頁時則編號與品名都相同，會合併回同一筆
            key = f"{code}|{name}"
            item = items.get(key) or Item(code, name, price)
            items[key] = item
            nums = numbers_after(tail)
            if len(nums) > k and item.row_kcal is None:
                item.row_kcal = nums[k]
            current = item
            continue
        if current and any(w in line for w in TOTAL_WORDS):
            word = next(w for w in TOTAL_WORDS if w in line)
            nums = numbers_after(line, line.index(word) + len(word))
            if len(nums) > k:
                current.kcal = nums[k]  # 同一品項若有多個總計（例如先算湯底），取最後一個
    for it in items.values():
        if it.kcal is None and it.row_kcal is not None:
            it.kcal = it.row_kcal
            it.notes.append("單列數值")
    return list(items.values())


def parse_uncoded(text: str) -> list[Item]:
    """沒有編號的表格（小木屋鬆餅、義早早午餐）：品名寫在食材左邊，下方接總計。"""
    k = kcal_index(text)
    out: list[Item] = []
    pending: list[str] = []
    for line in text.splitlines():
        if not line.strip() or "熱量" in line or "品項" in line and "(" in line:
            continue
        word = next((w for w in TOTAL_WORDS if w in line), None)
        if word:
            nums = numbers_after(line, line.index(word) + len(word))
            if len(nums) > k and pending:
                out.append(Item(f"{len(out) + 1:02d}", pending[-1], None, nums[k]))
            pending = []
            continue
        # 品名：行首到第一個大空白之前、且後面還有食材欄
        m = re.match(r"^\s{0,8}(\S[^\d\s]*?)\s{2,}\S", line)
        if m and not re.fullmatch(NUM, m.group(1)):
            pending.append(m.group(1).strip())
    return out


def fetch(dest: Path) -> dict[str, Path]:
    dest.mkdir(parents=True, exist_ok=True)
    with httpx.Client(timeout=60, follow_redirects=True) as c:
        html = c.get(PAGE).text
        links = dict(
            (re.sub(r"<[^>]+>", "", t).strip(), urljoin(BASE, h))
            for h, t in re.findall(r'<a[^>]+href="([^"]+\.pdf)"[^>]*>(.*?)</a>', html, re.S)
        )
        files = {}
        for label in STALLS:
            url = links.get(label)
            if not url:
                print(f"  找不到 {label} 的連結", file=sys.stderr)
                continue
            path = dest / f"{label}.pdf"
            if not path.exists():
                path.write_bytes(c.get(url).content)
            files[label] = path
    return files


def extract(path: Path) -> str:
    from pypdf import PdfReader

    return "\n".join(p.extract_text(extraction_mode="layout") or "" for p in PdfReader(path).pages)


def declared_count(text: str) -> int | None:
    m = re.search(r"合計\s*(\d+)\s*品項", text)
    return int(m.group(1)) if m else None


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--pdf-dir", type=Path, default=Path("tools/campus_food/nycu_pdf"))
    ap.add_argument("--out", type=Path, default=Path("tools/campus_food/nycu_raw.csv"))
    args = ap.parse_args()

    rows = []
    for label, path in fetch(args.pdf_dir).items():
        text = extract(path)
        uncoded = not any((m := ITEM_RE.match(line)) and m.group(2) for line in text.splitlines())
        items = parse_uncoded(text) if uncoded else parse_coded(text)
        store = f"{STALLS[label]} {DISPLAY.get(label, label)}"
        got, want = len(items), declared_count(text)
        missing = sum(1 for i in items if i.kcal is None)
        print(f"{store:<26} 解析 {got:>3} 項  表上註明 {want if want else '—':>3}  缺熱量 {missing}")
        for it in items:
            rows.append({"campus": "NYCU", "store": store, "code": it.code, "item": it.name,
                         "price": it.price or "", "kcal": "" if it.kcal is None else f"{it.kcal:g}",
                         "notes": "；".join(it.notes), "source_pdf": path.name})
    args.out.parent.mkdir(parents=True, exist_ok=True)
    with args.out.open("w", encoding="utf-8-sig", newline="") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0]))
        w.writeheader()
        w.writerows(rows)
    print(f"共 {len(rows)} 項 → {args.out}")


if __name__ == "__main__":
    main()
