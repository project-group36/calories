"""把校園食物 CSV 匯入資料庫（整批取代）。

CSV 欄位：campus（NTHU 或 NYCU）, store, item, kcal, aliases（別名，用 | 分隔，可留空）
kcal 填「一人份」熱量，資料來源請記在 sources.md。

用法（在 repo 根目錄）：
  backend\\.venv\\Scripts\\python tools\\campus_food\\import_campus_food.py tools\\campus_food\\campus_foods.csv
  backend\\.venv\\Scripts\\python tools\\campus_food\\import_campus_food.py 檔案.csv --check   # 只檢查不匯入
匯入雲端資料庫時，先設定環境變數 DATABASE_URL。
"""
from __future__ import annotations

import argparse
import sys
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "backend"))

from app.db import SessionLocal, init_db  # noqa: E402
from app.services.campus_food import load_csv, normalize, replace_all  # noqa: E402


def check(rows: list[dict]) -> list[str]:
    problems = []
    keys = Counter((normalize(r["store"]), normalize(r["item"])) for r in rows)
    problems += [f"重複：{s} / {i}" for (s, i), n in keys.items() if n > 1]
    problems += [f"熱量可疑（{r['kcal']} kcal）：{r['store']} / {r['item']}" for r in rows if not 0 <= r["kcal"] < 3000]
    return problems


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("csv", type=Path)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()

    try:
        rows = load_csv(args.csv)
    except ValueError as exc:
        sys.exit(f"CSV 格式錯誤：{exc}")
    problems = check(rows)
    by_campus = Counter(r["campus"] for r in rows)
    print(f"讀到 {len(rows)} 筆（清大 {by_campus['NTHU']}、交大 {by_campus['NYCU']}）")
    for p in problems:
        print("  ⚠", p)
    if args.check:
        return
    if problems:
        sys.exit("請先修正上面的問題再匯入")
    init_db()
    with SessionLocal() as db:
        print(f"已匯入 {replace_all(db, rows)} 筆")


if __name__ == "__main__":
    main()
