"""校園食物資料庫查詢與匯入。

辨識結果先查這裡，查到就用資料庫的熱量（一人份標準值 × 份量比例），查不到才用 Gemini 的估計。
"""
from __future__ import annotations

import csv
import re
import unicodedata
from pathlib import Path

from sqlalchemy import delete, select
from sqlalchemy.orm import Session

from ..models import CampusFood

CSV_FIELDS = ["campus", "store", "item", "kcal", "aliases"]


def normalize(text: str | None) -> str:
    """全形轉半形、去空白與標點、轉小寫，讓「麥當勞 大麥克」和「麥當勞大麥克」可以比對。"""
    if not text:
        return ""
    text = unicodedata.normalize("NFKC", text).lower()
    return re.sub(r"[\s\-_·・,，.。()（）]", "", text)


def _names(row: CampusFood) -> set[str]:
    names = {normalize(row.item)}
    names.update(normalize(a) for a in row.aliases.split("|") if a.strip())
    return names


CAMPUS_PREFIXES = ("國立陽明交通大學", "陽明交通大學", "國立清華大學", "清華大學", "陽明交大", "交大", "清大", "清華", "nthu", "nycu")


def _store_query(store: str) -> str:
    """使用者／AI 給的店家：去掉學校名稱前綴（「清大麥當勞」→「麥當勞」）。"""
    s = normalize(store)
    for p in CAMPUS_PREFIXES:
        if s.startswith(p) and len(s) > len(p):
            return s[len(p):]
    return s


def _store_matches(query: str, row: CampusFood) -> bool:
    """店家名稱互相包含；資料庫的「餐廳 攤位」也拿攤位名單獨比，所以「麥當勞」「清大麥當勞」都對得到。

    只寫餐廳名（「小吃部」）要完全相同才算，避免校外的「○○小吃部」被當成校內。
    """
    if len(query) < 2:
        return False
    venue, _, stall = row.store.partition(" ")
    v, st = normalize(venue), normalize(stall)
    if st and query == v:
        return True
    queries = {query}
    for p in {v, v.removesuffix("餐廳")} - {""}:  # 「水木 利諍」→ 比「利諍」
        if st and query.startswith(p) and len(query) - len(p) >= 2:
            queries.add(query[len(p):])
    keys = {normalize(row.store), st} - {""}
    return any(q in k or k in q for q in queries for k in keys)


def find(db: Session, item: str, store: str | None = None) -> CampusFood | None:
    """依品名（含別名）與店家找一筆。

    有店家時：只在相符的校內店家裡找；店家不在校內（例如路邊飲料店）或該店沒有這個品項就回傳 None，
    交給 AI 估算（甜度等選項才會生效），不拿別家校內店的熱量來套。
    沒有店家時：只有在全資料庫中恰好一筆品名相符才回傳，避免張冠李戴。
    """
    key = normalize(item)
    if not key:
        return None
    rows = [r for r in db.scalars(select(CampusFood)) if key in _names(r)]
    if store and normalize(store):
        q = _store_query(store)
        return next((r for r in rows if _store_matches(q, r)), None)
    return rows[0] if len(rows) == 1 else None


def load_csv(path: Path) -> list[dict]:
    with path.open(encoding="utf-8-sig", newline="") as f:
        reader = csv.DictReader(f)
        missing = set(CSV_FIELDS[:4]) - set(reader.fieldnames or [])
        if missing:
            raise ValueError(f"CSV 缺少欄位：{', '.join(sorted(missing))}")
        rows = []
        for n, raw in enumerate(reader, start=2):
            try:
                kcal = float(raw["kcal"])
            except (TypeError, ValueError) as exc:
                raise ValueError(f"第 {n} 行 kcal 不是數字：{raw.get('kcal')!r}") from exc
            if raw["campus"] not in {"NTHU", "NYCU"}:
                raise ValueError(f"第 {n} 行 campus 只能是 NTHU 或 NYCU：{raw['campus']!r}")
            rows.append(
                {
                    "campus": raw["campus"],
                    "store": raw["store"].strip(),
                    "item": raw["item"].strip(),
                    "kcal": kcal,
                    "aliases": (raw.get("aliases") or "").strip(),
                }
            )
        return rows


def replace_all(db: Session, rows: list[dict]) -> int:
    """清空後整批匯入（資料來源以 CSV 為準）。"""
    db.execute(delete(CampusFood))
    db.add_all(CampusFood(**r) for r in rows)
    db.commit()
    return len(rows)
