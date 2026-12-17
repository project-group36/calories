"""電腦 B（飲食與首頁）的端對端測試：直接打正在執行的後端，包含真的呼叫 Gemini。

對應測試清單「電腦 B：飲食與首頁」中可以從後端驗證的項目；畫面相關的項目（按鈕變灰、
中文鍵盤、左滑刪除）另外在模擬器上測。

用法（在 repo 根目錄，後端要先啟動）：
  backend\\.venv\\Scripts\\python tools\\e2e\\test_b_food.py --images 圖片資料夾
圖片資料夾要有：noodle.jpg（一碗牛肉麵）、tea.jpg（多杯珍奶）、tea_one.jpg（一杯珍奶）、
keyboard.jpg（非食物）。每次執行會註冊一個新的測試帳號，不會動到其他人的資料。
"""
from __future__ import annotations

import argparse
import sys
import time
from pathlib import Path

import httpx

results: list[tuple[str, bool, str]] = []


def check(name: str, ok: bool, detail: str = "") -> bool:
    results.append((name, ok, detail))
    print(f"{'PASS' if ok else 'FAIL'}  {name}" + (f"  — {detail}" if detail else ""), flush=True)
    return ok


class Client:
    def __init__(self, base: str):
        self.http = httpx.Client(base_url=base, timeout=90)
        self.headers: dict[str, str] = {}

    def call(self, method: str, path: str, **kw) -> httpx.Response:
        return self.http.request(method, path, headers=self.headers, **kw)

    def summary(self) -> dict:
        return self.call("GET", "/summary/today").json()


def setup_user(c: Client) -> None:
    username = f"e2e_b_{int(time.time())}"
    r = c.call("POST", "/auth/register", json={"display_name": "B 測試", "username": username, "password": "test1234"})
    r.raise_for_status()
    c.headers = {"Authorization": f"Bearer {r.json()['token']}"}
    c.call("PUT", "/users/me", json={"gender": "female", "birthday": "2005-03-18", "height_cm": 160, "weight_kg": 52}).raise_for_status()
    print(f"測試帳號：{username}\n")


def test_home_and_manual(c: Client) -> None:
    print("── 首頁與手動新增 ──")
    s = c.summary()
    check("空白的一天沒有明細、攝取為 0", s["entries"] == [] and s["intake"] == 0, f"entries={len(s['entries'])} intake={s['intake']}")
    # 註冊當天的基礎代謝從「建立帳號那一刻」才開始累加（見 backend/app/services/ledger.py 的 signup_day），
    # 所以剛註冊的測試帳號一開始接近 0，過一分多鐘後要變多。
    check("全天基礎代謝 > 0，累計值在 0 和全天之間", s["bmr_daily"] > 0 and 0 <= s["bmr"] <= s["bmr_daily"],
          f"bmr={s['bmr']} / 全天 {s['bmr_daily']}")
    check("剛註冊：累計基礎代謝從註冊時開始算（接近 0）", s["bmr"] <= 2, f"實際 {s['bmr']}")
    time.sleep(90)  # 全天約 1250 kcal 時，90 秒約多 1.3 kcal，四捨五入後看得出來
    later = c.summary()["bmr"]
    check("累計基礎代謝隨時間增加", later > s["bmr"], f"{s['bmr']} → {later}")

    c.call("PUT", "/steps/today", json={"steps": 3000}).raise_for_status()
    food = c.call("POST", "/foods", json={"name": "雞腿便當", "kcal": 850}).json()
    burn = c.call("POST", "/burns", json={"name": "羽球", "kcal": 300}).json()
    s = c.summary()
    kinds = {(e["kind"], e["name"]): e["kcal"] for e in s["entries"]}
    check("手動攝取出現在明細（正數）", kinds.get(("food", "雞腿便當")) == 850, str(kinds))
    check("手動消耗出現在明細（負數）", kinds.get(("burn", "羽球")) == -300, str(kinds))
    check("步數 3000 有換算熱量", s["steps"] == 3000 and s["steps_kcal"] > 0, f"steps_kcal={s['steps_kcal']}")
    burn_sum = s["bmr"] + s["steps_kcal"] + s["manual_burn"] + s["run_burn"]
    check("消耗 = 基礎代謝 + 步數 + 手動 + 跑步", abs(s["burn"] - burn_sum) <= 2, f"burn={s['burn']} 加總={burn_sum}")
    check("淨熱量 = 攝取 − 消耗", abs(s["net"] - (s["intake"] - s["burn"])) <= 1, f"net={s['net']}")

    big = c.call("POST", "/foods", json={"name": "吃到飽", "kcal": 3000}).json()
    s = c.summary()
    check("淨熱量為正時有「約要跑步 X km」", s["net"] > 0 and s["equivalent_run_km"] > 0, f"net={s['net']} km={s['equivalent_run_km']}")
    c.call("DELETE", f"/foods/{big['id']}")

    print("\n── 輸入檢查 ──")
    for label, body in [("品名空白", {"name": "", "kcal": 100}), ("熱量空白", {"name": "飯"}),
                        ("熱量超大 99999", {"name": "飯", "kcal": 99999}), ("熱量負數", {"name": "飯", "kcal": -5})]:
        r = c.call("POST", "/foods", json=body)
        check(f"{label} → 拒絕", r.status_code == 422, f"HTTP {r.status_code}")
    before = len(c.summary()["entries"])
    check("被拒絕的輸入沒有存進去", before == 2, f"明細 {before} 筆（應只有便當、羽球 2 筆）")

    print("\n── 修改與刪除 ──")
    r = c.call("PUT", f"/foods/{food['id']}", json={"name": "雞腿便當（少飯）", "kcal": 700})
    s = c.summary()
    names = {e["name"]: e["kcal"] for e in s["entries"]}
    check("修改品名和熱量後首頁跟著更新", r.status_code == 200 and names.get("雞腿便當（少飯）") == 700 and s["intake"] == 700, str(names))
    c.call("PUT", f"/burns/{burn['id']}", json={"kcal": 250})
    check("修改消耗熱量", c.summary()["manual_burn"] == 250)
    r = c.call("DELETE", f"/burns/{burn['id']}")
    s = c.summary()
    check("刪除後從明細消失、數字更新", r.status_code == 204 and s["manual_burn"] == 0 and all(e["kind"] != "burn" for e in s["entries"]))

    a = c.call("POST", "/activities").json()
    c.call("POST", f"/activities/{a['id']}/finish", json={"points": []})
    run = next((e for e in c.summary()["entries"] if e["kind"] == "run"), None)
    check("跑步紀錄出現在明細且不能改（可刪）", run is not None and not run["editable"] and run["deletable"], str(run))
    if run:
        c.call("DELETE", f"/activities/{run['id']}")


def recognize(c: Client, img: Path, refine: dict | None = None) -> tuple[httpx.Response, float]:
    t = time.time()
    path = "/foods/recognize/refine" if refine is not None else "/foods/recognize"
    r = c.call("POST", path, files={"image": (img.name, img.read_bytes(), "image/jpeg")}, data=refine or {})
    return r, time.time() - t


def test_ai(c: Client, images: Path) -> None:
    print("\n── AI 拍照辨識（真的呼叫 Gemini）──")
    r, sec = recognize(c, images / "noodle.jpg")
    if not check("一般餐點可辨識", r.status_code == 200 and r.json()["is_food"], f"HTTP {r.status_code} {r.text[:200]}"):
        return
    body = r.json()
    items = [(i["name"], round(i["kcal"]), i["source"]) for i in body["items"]]
    check("辨識時間在 3–10 秒左右（上限 25 秒）", sec <= 25, f"{sec:.1f} 秒")
    check("有品名、熱量 > 0", all(i["name"] and i["kcal"] > 0 for i in body["items"]), str(items))

    r, sec = recognize(c, images / "tea.jpg")
    n = len(r.json().get("items", [])) if r.status_code == 200 else 0
    check("一張照片多樣食物會分成多項", n >= 2, f"{n} 項：{[i['name'] for i in r.json().get('items', [])]}" if r.status_code == 200 else r.text[:200])

    r, sec = recognize(c, images / "keyboard.jpg")
    b = r.json() if r.status_code == 200 else {}
    check("非食物 → is_food=false 並附提示訊息", r.status_code == 200 and not b.get("is_food") and bool(b.get("message")), str(b)[:200])

    print("\n── 更新評估（中文補充、甜度、校園資料庫）──")
    r, _ = recognize(c, images / "tea_one.jpg")
    first = r.json()["items"] if r.status_code == 200 else []
    drink = first[0] if first else {}
    check("飲料被標成飲料", bool(drink.get("is_drink")), str(drink)[:200])
    kcal = {}
    for s in ("無糖", "全糖"):
        r, _ = recognize(c, images / "tea_one.jpg", {"name": "珍珠奶茶", "store": "路邊飲料店", "portion": "中杯", "sweetness": s, "ice": "少冰", "note": "珍珠多一點"})
        it = r.json()["items"][0] if r.status_code == 200 and r.json()["items"] else {}
        kcal[s] = it.get("kcal", 0)
        if s == "無糖":
            check("中文補充資訊照用（品名、甜度、冰塊）", it.get("name") == "珍珠奶茶" and it.get("sweetness") == "無糖" and it.get("ice") == "少冰", str(it)[:200])
            check("校外店家不套校園資料庫（由 AI 估）", it.get("source") == "ai", f"source={it.get('source')}")
    check("全糖的熱量比無糖高", kcal["全糖"] > kcal["無糖"], f"無糖 {kcal['無糖']:.0f} / 全糖 {kcal['全糖']:.0f}")

    for img, name, store, base in [
        ("tea_one.jpg", "波霸奶茶", "細鳳果茶", 349.5),
        ("noodle.jpg", "紅燒牛肉麵", "蘇記牛肉麵", 670),
        ("noodle.jpg", "大麥克", "麥當勞", 602),
        ("noodle.jpg", "泰式酸辣雞排飯", "紅燒如意坊", 1054),
    ]:
        r, _ = recognize(c, images / img, {"name": name, "store": store, "portion": "一人份"})
        it = r.json()["items"][0] if r.status_code == 200 and r.json()["items"] else {}
        ratio = it.get("kcal", 0) / base
        check(f"校園資料庫：{store} {name} → {base} kcal", it.get("source") == "campus_db" and 0.5 <= ratio <= 2,
              f"source={it.get('source')} kcal={it.get('kcal', 0):.1f}（份量比例 {ratio:.2f}）")

    r = c.call("POST", "/foods", json={"name": "波霸奶茶", "kcal": 349.5, "store": "細鳳果茶", "portion": "中杯",
                                       "sweetness": "半糖", "ice": "少冰", "note": "去冰", "source": "campus_db"})
    s = c.summary()
    check("按「完成」存檔後首頁出現，且使用改過的熱量", r.status_code == 201 and any(e["name"] == "波霸奶茶" and e["kcal"] == 350 for e in s["entries"]),
          f"HTTP {r.status_code}")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--server", default="http://127.0.0.1:8000")
    ap.add_argument("--images", type=Path, required=True)
    args = ap.parse_args()
    c = Client(args.server)
    setup_user(c)
    test_home_and_manual(c)
    test_ai(c, args.images)
    failed = [r for r in results if not r[1]]
    print(f"\n共 {len(results)} 項，通過 {len(results) - len(failed)}，失敗 {len(failed)}")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
