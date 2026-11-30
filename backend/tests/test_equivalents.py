"""首頁「還要運動多少才消耗完」：騎車公里、游泳分鐘的換算。"""
import pytest

from app.services import calc


def test_cycle_equivalent_more_km_than_run():
    # 騎車每公里消耗比跑步少，所以同樣熱量要騎比較遠
    net, w = 500, 60
    assert calc.equivalent_cycle_km(net, w) > calc.equivalent_run_km(net, w)


def test_cycle_equivalent_value():
    # 20 km/h（MET 8.0）：每公里 = 8×60÷20 = 24 kcal → 480÷24 = 20 km
    assert calc.equivalent_cycle_km(480, 60) == pytest.approx(20.0)


def test_swim_minutes_by_intensity():
    # 激烈 MET 高 → 需要的時間比輕鬆短
    net, w = 500, 60
    light = calc.equivalent_swim_minutes(net, w, "light")
    vigorous = calc.equivalent_swim_minutes(net, w, "vigorous")
    assert vigorous < light
    # 中等：498 ÷ (8.3×60) × 60 = 60 分
    assert calc.equivalent_swim_minutes(8.3 * 60, 60, "moderate") == pytest.approx(60.0)


def test_equivalents_zero_when_not_surplus():
    assert calc.equivalent_cycle_km(0, 60) == 0
    assert calc.equivalent_cycle_km(-100, 60) == 0
    assert calc.equivalent_swim_minutes(0, 60, "moderate") == 0


def test_summary_includes_equivalents_when_surplus(client, auth):
    client.put("/users/me", json={"gender": "male", "birthday": "2004-01-01", "height_cm": 175, "weight_kg": 70},
               headers=auth)
    # 吃很多，製造淨熱量為正
    client.post("/foods", json={"name": "大餐", "kcal": 3000}, headers=auth)
    s = client.get("/summary/today", headers=auth).json()
    assert s["net"] > 0
    assert s["equivalent_run_km"] > 0
    assert s["equivalent_cycle_km"] > s["equivalent_run_km"]  # 騎車要比較遠
    assert set(s["equivalent_swim_min"]) == {"light", "moderate", "vigorous"}
    assert s["equivalent_swim_min"]["vigorous"] < s["equivalent_swim_min"]["light"]
