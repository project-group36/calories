"""飲食建議：統計彙整、API 流程（用假的 Gemini，不連網）。"""
from datetime import datetime, time, timedelta

from app import deps
from app.main import app
from app.models import BurnLog, FoodLog
from app.services.diet_advice import DietAdvice, build_stats, generate_advice
from app.timeutil import local_today, to_utc_naive


class FakeAdvisor:
    """假的 Gemini：記下收到的 prompt，回固定建議。"""

    def __init__(self):
        self.prompt = None

    def complete_json(self, prompt, schema):
        self.prompt = prompt
        return DietAdvice(overview="整體均衡", suggestions=["多吃蔬菜", "少喝含糖飲料"], cautions=["注意宵夜"])


def _noon(d):
    return to_utc_naive(datetime.combine(d, time(12, 0)))


def _add_week(db, user, today):
    # 連續 3 天各記一餐
    for back in range(1, 4):
        day = today - timedelta(days=back)
        db.add(FoodLog(user_id=user.id, name="雞腿便當", kcal=800, eaten_at=_noon(day), source="manual"))
    db.add(FoodLog(user_id=user.id, name="珍珠奶茶", kcal=450, eaten_at=_noon(today - timedelta(days=1)), source="manual"))
    db.add(BurnLog(user_id=user.id, name="跑步", kcal=300, logged_at=_noon(today - timedelta(days=1))))
    db.commit()


def test_build_stats_aggregates_last_week(db_session, user):
    today = local_today()
    _add_week(db_session, user, today)
    stats, foods = build_stats(db_session, user, today)
    assert stats.days == 7
    assert stats.logged_days == 3
    assert stats.food_entries == 4
    assert "雞腿便當" in stats.top_foods  # 最常吃
    assert stats.avg_intake > 0


def test_generate_advice_builds_prompt_with_real_foods(db_session, user):
    today = local_today()
    _add_week(db_session, user, today)
    advisor = FakeAdvisor()
    stats, advice = generate_advice(advisor, db_session, user, today)
    assert advice.overview == "整體均衡"
    assert len(advice.suggestions) == 2
    # prompt 帶入實際品項，AI 才能給具體建議
    assert "雞腿便當" in advisor.prompt and "珍珠奶茶" in advisor.prompt


def test_advice_api_returns_advice(client, auth, db_session):
    from app.models import User
    from sqlalchemy import select

    client.put("/users/me", json={"gender": "female", "birthday": "2005-03-18", "height_cm": 160, "weight_kg": 52},
               headers=auth)
    user = db_session.scalar(select(User).where(User.username == "jiachen"))
    _add_week(db_session, user, local_today())

    advisor = FakeAdvisor()
    app.dependency_overrides[deps.recognizer] = lambda: advisor
    try:
        body = client.get("/advice/diet", headers=auth).json()
    finally:
        app.dependency_overrides.pop(deps.recognizer, None)
    assert body["has_data"] is True
    assert body["advice"]["overview"] == "整體均衡"
    assert body["stats"]["logged_days"] == 3


def test_advice_api_no_data(client, auth):
    client.put("/users/me", json={"gender": "female", "birthday": "2005-03-18", "height_cm": 160, "weight_kg": 52},
               headers=auth)
    # recognizer 依賴會先被建立（測試沒有金鑰），用假的頂著；沒資料時本來就不會真的呼叫它
    app.dependency_overrides[deps.recognizer] = lambda: FakeAdvisor()
    try:
        body = client.get("/advice/diet", headers=auth).json()
    finally:
        app.dependency_overrides.pop(deps.recognizer, None)
    assert body["has_data"] is False
    assert "還沒有飲食紀錄" in body["message"]
