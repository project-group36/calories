from datetime import date

import pytest

from app.services import calc


def test_age_before_and_after_birthday():
    assert calc.age_from_birthday(date(2005, 3, 18), date(2026, 3, 17)) == 20
    assert calc.age_from_birthday(date(2005, 3, 18), date(2026, 3, 18)) == 21


def test_bmr_mifflin_hand_calculated():
    # 女 52kg 160cm 21歲：520 + 1000 - 105 - 161 = 1254
    assert calc.bmr_mifflin("female", 52, 160, 21) == pytest.approx(1254)
    # 男 70kg 175cm 20歲：700 + 1093.75 - 100 + 5 = 1698.75
    assert calc.bmr_mifflin("male", 70, 175, 20) == pytest.approx(1698.75)


def test_bmi_and_category():
    assert calc.bmi(52, 160) == pytest.approx(20.3125)
    assert calc.bmi_category(18.4) == "過輕"
    assert calc.bmi_category(20.3) == "正常範圍"
    assert calc.bmi_category(24.0) == "過重"
    assert calc.bmi_category(27.0) == "肥胖"


def test_steps_kcal():
    # 10000 步 × 0.6608 m = 6.608 km；0.5 × 52 × 6.608 = 171.8
    assert calc.walking_kcal_from_steps(10000, "female", 160, 52) == pytest.approx(171.808)
    assert calc.walking_kcal_from_steps(-5, "female", 160, 52) == 0


def test_acsm_flat_and_uphill():
    # 跑步 200 m/min 平地 10 分鐘 60 kg：VO2 = 40 → 40×60/1000×5×10 = 120
    assert calc.acsm_kcal(200, 0, 10, 60, running=True) == pytest.approx(120)
    # 同速度 5% 坡：VO2 = 40 + 9 = 49 → 147
    assert calc.acsm_kcal(200, 0.05, 10, 60, running=True) == pytest.approx(147)
    # 下坡不算負值，和平地相同
    assert calc.acsm_kcal(200, -0.1, 10, 60, running=True) == pytest.approx(120)


def test_walking_formula_grade_weight_is_higher():
    flat = calc.acsm_kcal(80, 0, 10, 60, running=False)
    hill = calc.acsm_kcal(80, 0.1, 10, 60, running=False)
    assert hill / flat == pytest.approx((8 + 14.4) / 8)


def test_run_kcal_per_km_is_about_body_weight():
    assert calc.run_kcal_per_km(52) == pytest.approx(52, rel=0.01)


def test_equivalent_run_km():
    assert calc.equivalent_run_km(396, 52) == pytest.approx(7.6, abs=0.05)
    assert calc.equivalent_run_km(-100, 52) == 0
    assert calc.equivalent_run_km(100, 0) == 0


@pytest.mark.parametrize(
    ("sweetness", "expected"),
    [("無糖", 200), ("微糖", 260), ("半糖", 300), ("少糖", 340), ("全糖", 400), (None, 400), ("不明", 400)],
)
def test_drink_kcal(sweetness, expected):
    assert calc.drink_kcal(200, 200, sweetness) == pytest.approx(expected)
