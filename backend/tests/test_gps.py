import pytest

from app.services import calc
from app.services.gps import clean_segment, compute_run
from app.services.geo import haversine_m
from tests.conftest import FakeElevation

LAT0, LNG0 = 24.79, 120.99
DEG_PER_M = 1 / 110_766  # 北緯 24.8 度附近，1 度緯度約 110.77 km


def straight_north(meters_per_s=200 / 60, seconds=600, every=5, seg=0, t0=1_000_000.0, start_m=0.0):
    pts = []
    for i in range(int(seconds / every) + 1):
        m = start_m + i * every * meters_per_s
        pts.append({"lat": LAT0 + m * DEG_PER_M, "lng": LNG0, "acc": 5, "t": t0 + i * every, "seg": seg})
    return pts


def test_flat_run_matches_acsm():
    stats = compute_run(straight_north(), weight_kg=52, provider=FakeElevation(0))
    assert stats.distance_m == pytest.approx(2000, rel=0.005)
    assert stats.duration_s == 600
    assert stats.elevation_gain_m == pytest.approx(0)
    assert stats.kcal == pytest.approx(calc.acsm_kcal(200, 0, 10, 52), rel=0.01)


def test_uphill_costs_more_and_records_gain():
    stats = compute_run(straight_north(), weight_kg=52, provider=FakeElevation(0.05))
    assert stats.elevation_gain_m == pytest.approx(100, rel=0.02)
    assert stats.kcal == pytest.approx(calc.acsm_kcal(200, 0.05, 10, 52), rel=0.02)


def test_downhill_is_not_negative():
    stats = compute_run(straight_north(), weight_kg=52, provider=FakeElevation(-0.05))
    assert stats.elevation_gain_m == 0
    assert stats.kcal == pytest.approx(calc.acsm_kcal(200, 0, 10, 52), rel=0.01)


def test_no_elevation_provider_means_flat():
    stats = compute_run(straight_north(), weight_kg=52, provider=None)
    assert stats.kcal == pytest.approx(calc.acsm_kcal(200, 0, 10, 52), rel=0.01)


def test_slow_pace_uses_walking_formula():
    stats = compute_run(straight_north(meters_per_s=80 / 60), weight_kg=52, provider=None)
    assert stats.kcal == pytest.approx(calc.acsm_kcal(80, 0, 10, 52, running=False), rel=0.01)


def test_filters_inaccurate_jump_and_jitter_points():
    pts = straight_north(seconds=60)
    bad_accuracy = dict(pts[3], acc=50, t=pts[3]["t"] + 1)
    jump = dict(pts[5], lat=pts[5]["lat"] + 0.01, t=pts[5]["t"] + 1)  # 1 秒跳 1 公里
    jitter = dict(pts[7], lat=pts[7]["lat"] + 1 * DEG_PER_M, t=pts[7]["t"] + 1)  # 1 m 抖動
    cleaned = clean_segment(sorted(pts + [bad_accuracy, jump, jitter], key=lambda p: p["t"]))
    assert bad_accuracy not in cleaned and jump not in cleaned and jitter not in cleaned
    assert len(cleaned) == len(pts)


def test_stale_first_point_is_dropped():
    # 第一個點是 650 m 外的舊快取位置，14 秒後才收到真正位置
    pts = straight_north(seconds=120, t0=1_000_014.0)
    stale = {"lat": LAT0 - 650 * DEG_PER_M, "lng": LNG0, "acc": 5, "t": 1_000_000.0, "seg": 0}
    cleaned = clean_segment([stale] + pts)
    assert stale not in cleaned
    assert cleaned == pts
    stats = compute_run([stale] + pts, weight_kg=52, provider=None)
    assert stats.distance_m == pytest.approx(400, rel=0.005)


def test_single_jump_mid_run_does_not_replace_track():
    pts = straight_north(seconds=60)
    jump = dict(pts[5], lat=pts[5]["lat"] + 0.01, t=pts[5]["t"] + 1)
    cleaned = clean_segment(sorted(pts + [jump], key=lambda p: p["t"]))
    assert cleaned == pts


def test_two_jumps_after_first_point_do_not_reanchor():
    # 起點之後只有 2 個跳點就恢復正常：起點是對的，不能被換掉
    pts = straight_north(seconds=60)
    j1 = dict(pts[1], lat=pts[1]["lat"] + 0.01, t=pts[0]["t"] + 1)
    j2 = dict(j1, lat=j1["lat"] + 5 * DEG_PER_M, t=j1["t"] + 1)
    cleaned = clean_segment(sorted(pts + [j1, j2], key=lambda p: p["t"]))
    assert cleaned == pts


def test_pause_segments_do_not_connect():
    first = straight_north(seconds=300, seg=0)
    # 暫停 5 分鐘，往北走了 500 m（例如搭車）後才繼續：這段不能算進距離
    second = straight_north(seconds=300, seg=1, t0=first[-1]["t"] + 300, start_m=1500)
    stats = compute_run(first + second, weight_kg=52, provider=None)
    assert stats.distance_m == pytest.approx(2000, rel=0.005)
    assert stats.duration_s == 600
    assert len(stats.route) == 2


def test_result_independent_of_upload_order():
    pts = straight_north()
    a = compute_run(pts, 52, FakeElevation(0.03))
    b = compute_run(list(reversed(pts)), 52, FakeElevation(0.03))
    assert a.kcal == pytest.approx(b.kcal)
    assert a.distance_m == pytest.approx(b.distance_m)


def test_elevation_is_cached_on_points():
    calls = []

    class Counting(FakeElevation):
        def lookup(self, coords):
            calls.append(len(coords))
            return super().lookup(coords)

    pts = straight_north(seconds=60)
    provider = Counting(0)
    compute_run(pts, 52, provider)
    compute_run(pts, 52, provider)
    assert calls == [len(pts)]


def test_single_point_or_empty():
    assert compute_run([], 52).distance_m == 0
    assert compute_run(straight_north(seconds=0), 52).kcal == 0


def test_haversine_known_distance():
    # 赤道上經度差 1 度約 111.2 km
    assert haversine_m(0, 0, 0, 1) == pytest.approx(111_195, rel=0.001)


def test_route_points_carry_time_for_pace_colouring():
    pts = straight_north(seconds=120)
    route = compute_run(pts, 52, provider=None).route
    lat, lng, t = route[0][0]
    assert t == pts[0]["t"] and route[0][-1][2] > t
