"""產生 Demo 帳號與過去幾週的假資料，讓歷史頁（⑩）和運動紀錄（⑬）在報告時有內容。

用法（在 repo 根目錄）：
  backend\\.venv\\Scripts\\python tools\\seed_demo.py                 # 預設 21 天、帳號 demo / demo1234
  backend\\.venv\\Scripts\\python tools\\seed_demo.py --days 28 --reset
匯入雲端資料庫時，先設定環境變數 DATABASE_URL。

所有資料都是隨機產生的示範資料，不代表任何人的真實紀錄。
"""
from __future__ import annotations

import argparse
import math
import random
import sys
from datetime import date, datetime, time, timedelta
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "backend"))

from sqlalchemy import select  # noqa: E402

from app.db import SessionLocal, init_db  # noqa: E402
from app.models import Activity, BurnLog, DailySteps, FoodLog, User  # noqa: E402
from app.security import hash_password  # noqa: E402
from app.services.gps import compute_run  # noqa: E402
from app.timeutil import local_today, to_utc_naive  # noqa: E402

MEALS = {
    "breakfast": [("蛋餅加奶茶", 520), ("麥當勞早餐", 650), ("飯糰", 450), ("三明治加豆漿", 480)],
    "lunch": [("雞腿便當", 850), ("牛肉麵", 800), ("自助餐", 700), ("咖哩飯", 780), ("水餃 10 顆", 600)],
    "dinner": [("滷肉飯加燙青菜", 650), ("義大利麵", 750), ("拉麵", 820), ("鍋燒意麵", 600), ("健康餐盒", 520)],
    "snack": [("珍珠奶茶", 450), ("雞排", 600), ("蛋糕", 350), ("水果", 120)],
}
BURNS = [("羽球", 250), ("游泳", 300), ("重訓", 200), ("騎腳踏車", 180)]
NTHU_LOOP_CENTER = (24.7930, 120.9935)


def loop_route(km: float, start_ts: float, pace_min_per_km: float, seed: int) -> list[dict]:
    """繞清大成功湖一帶的近似圓形路線，每 5 秒一點。"""
    rnd = random.Random(seed)
    radius_m = 350
    laps = km * 1000 / (2 * math.pi * radius_m)
    total_s = km * pace_min_per_km * 60
    n = int(total_s / 5)
    pts = []
    for i in range(n + 1):
        ang = 2 * math.pi * laps * i / n
        lat = NTHU_LOOP_CENTER[0] + radius_m * math.sin(ang) / 110_766 + rnd.gauss(0, 2e-6)
        lng = NTHU_LOOP_CENTER[1] + radius_m * math.cos(ang) / 101_150 + rnd.gauss(0, 2e-6)
        pts.append({"lat": lat, "lng": lng, "acc": 6.0, "t": start_ts + i * 5, "seg": 0})
    return pts


def at(day: date, h: int, m: int) -> datetime:
    return to_utc_naive(datetime.combine(day, time(h, m)))


def seed(days: int, username: str, password: str, reset: bool) -> None:
    init_db()
    rnd = random.Random(36)
    with SessionLocal() as db:
        user = db.scalar(select(User).where(User.username == username))
        if user and reset:
            db.delete(user)  # 資料庫的 ON DELETE CASCADE 會一併刪掉他的所有紀錄
            db.commit()
            db.expunge_all()
            user = None
        if user:
            sys.exit(f"帳號 {username} 已存在，要重建請加 --reset")
        user = User(
            username=username, display_name="Demo 同學", password_hash=hash_password(password),
            gender="female", birthday=date(2005, 3, 18), height_cm=160, weight_kg=52,
        )
        today = local_today()
        # 歷史頁只顯示建立帳號那天以後的資料，所以把建立時間設成第一天示範資料的早上
        user.created_at = at(today - timedelta(days=days), 7, 0)
        db.add(user)
        db.flush()

        for back in range(days, 0, -1):
            day = today - timedelta(days=back)
            for meal, (h, m) in [("breakfast", (8, 10)), ("lunch", (12, 15)), ("dinner", (18, 30))]:
                name, kcal = rnd.choice(MEALS[meal])
                db.add(FoodLog(user_id=user.id, name=name, kcal=kcal + rnd.randint(-60, 60),
                               eaten_at=at(day, h, m + rnd.randint(0, 20)), source="manual"))
            if rnd.random() < 0.5:
                name, kcal = rnd.choice(MEALS["snack"])
                db.add(FoodLog(user_id=user.id, name=name, kcal=kcal, eaten_at=at(day, 15, 40), source="manual"))
            if rnd.random() < 0.2:
                name, kcal = rnd.choice(BURNS)
                db.add(BurnLog(user_id=user.id, name=name, kcal=kcal, logged_at=at(day, 20, 0)))

            run_steps = 0
            if rnd.random() < 0.35:
                km, pace = rnd.uniform(3, 6), rnd.uniform(6, 7.5)
                start = at(day, 17, 0)
                pts = loop_route(km, start.timestamp(), pace, seed=back)
                stats = compute_run(pts, user.weight_kg, provider=None)
                run_steps = int(km * 1000 / 1.0)
                db.add(Activity(
                    user_id=user.id, type="run", status="finished", started_at=start,
                    ended_at=start + timedelta(seconds=stats.duration_s), duration_s=stats.duration_s,
                    distance_m=stats.distance_m, elevation_gain_m=0, kcal=stats.kcal,
                    steps_during=run_steps, points=pts,
                ))
            db.add(DailySteps(user_id=user.id, day=day, steps=rnd.randint(4000, 11000) + run_steps))
        db.commit()
    print(f"已建立 {username} / {password}，共 {days} 天的示範資料")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--days", type=int, default=21)
    parser.add_argument("--username", default="demo")
    parser.add_argument("--password", default="demo1234")
    parser.add_argument("--reset", action="store_true")
    args = parser.parse_args()
    seed(args.days, args.username, args.password, args.reset)


if __name__ == "__main__":
    main()
