"""每日熱量提醒的判斷邏輯（原本在 App 的 Dart 端，改到後端集中計算）。

後端負責：依今天的淨熱量決定「盈餘／赤字／平衡」的標題、是否超出使用者設定的區間，
以及超出時的警示文字。App 端只拿結果顯示，不再自己算。
"""
from __future__ import annotations

from dataclasses import dataclass
from datetime import date, datetime

from ..models import ReminderPreference

# 淨熱量落在的三種狀態。
SURPLUS = "surplus"
DEFICIT = "deficit"
BALANCED = "balanced"

_TITLES = {
    SURPLUS: "今日熱量收支為盈餘",
    DEFICIT: "今日熱量收支為赤字",
    BALANCED: "今日熱量收支平衡",
}

OUT_OF_RANGE_WARNING = "已超出你設定的區間"
# 提醒視窗下方固定說明（截至目前的估算）。
ESTIMATE_NOTE = "這是截至目前的估算。你可以回首頁看看今天的飲食和活動是否已記完整。"


def classify(net_kcal: float) -> str:
    """依淨熱量正負決定狀態：正為盈餘、負為赤字、零為平衡。"""
    if net_kcal > 0:
        return SURPLUS
    if net_kcal < 0:
        return DEFICIT
    return BALANCED


def title_for(net_kcal: float) -> str:
    return _TITLES[classify(net_kcal)]


def is_out_of_range(net_kcal: float, pref: ReminderPreference) -> bool:
    """淨熱量低於 −deficit 或高於 +surplus 就算超出使用者設定的區間。"""
    return net_kcal < -pref.deficit or net_kcal > pref.surplus


def minutes_into_day(now_local: datetime) -> int:
    """台北時間當天已經過了幾分鐘（0..1439）。"""
    return now_local.hour * 60 + now_local.minute


def is_due(pref: ReminderPreference, now_local: datetime) -> bool:
    """今天是否已到使用者設定的提醒時間。"""
    return minutes_into_day(now_local) >= pref.minute


def is_shown_today(pref: ReminderPreference, today: date) -> bool:
    """今天是否已經提醒過（跨裝置去重）。"""
    return pref.last_shown_day is not None and pref.last_shown_day >= today


def is_pending(pref: ReminderPreference, now_local: datetime) -> bool:
    """現在是否該顯示提醒：已到時間、而且今天還沒提醒過。"""
    return is_due(pref, now_local) and not is_shown_today(pref, now_local.date())


@dataclass(frozen=True)
class ReminderStatus:
    net: int
    state: str  # surplus | deficit | balanced
    title: str
    out_of_range: bool
    warning: str | None  # 超出區間時的警示文字，否則 None
    note: str


def evaluate(net_kcal: float, pref: ReminderPreference) -> ReminderStatus:
    """把今天的淨熱量與使用者設定，整理成要顯示在提醒視窗上的內容。"""
    net = round(net_kcal)
    oor = is_out_of_range(net, pref)
    return ReminderStatus(
        net=net,
        state=classify(net),
        title=title_for(net),
        out_of_range=oor,
        warning=OUT_OF_RANGE_WARNING if oor else None,
        note=ESTIMATE_NOTE,
    )
