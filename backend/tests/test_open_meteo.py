import httpx

from app.services.elevation import OpenMeteoProvider


def make(handler):
    return OpenMeteoProvider(client=httpx.Client(transport=httpx.MockTransport(handler)))


def test_open_meteo_parses_and_batches_by_100():
    calls = []

    def handler(request: httpx.Request):
        lats = request.url.params["latitude"].split(",")
        calls.append(len(lats))
        return httpx.Response(200, json={"elevation": [float(i) for i in range(len(lats))]})

    coords = [(24.79 + i * 1e-4, 120.99) for i in range(150)]
    heights = make(handler).lookup(coords)
    assert calls == [100, 50]
    assert heights[0] == 0.0 and heights[100] == 0.0 and heights[149] == 49.0


def test_open_meteo_failure_returns_none():
    provider = make(lambda request: httpx.Response(500))
    assert provider.lookup([(24.79, 120.99)]) == [None]


def test_open_meteo_bad_payload_returns_none():
    provider = make(lambda request: httpx.Response(200, json={"oops": 1}))
    assert provider.lookup([(24.79, 120.99), (24.8, 121.0)]) == [None, None]
