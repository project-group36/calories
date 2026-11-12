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


def find(db: Session, item: str, store: str | None = None) -> CampusFood | None:
    """依品名（含別名）與店家找一筆。

    有店家時：店家名稱互相包含 + 品名相符。
    沒有店家時：只有在全資料庫中恰好一筆品名相符才回傳，避免張冠李戴。
    """
    key = normalize(item)
    if not key:
        return None
    rows = [r for r in db.scalars(select(CampusFood)) if key in _names(r)]
    if store:
        s = normalize(store)
        by_store = [r for r in rows if s and (s in normalize(r.store) or normalize(r.store) in s)]
        if by_store:
            return by_store[0]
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
