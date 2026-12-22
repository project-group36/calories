"""Exercise the deployment check without sending requests to Render."""

import io
import sys
from email.message import Message
from urllib.error import HTTPError, URLError

import pytest

from tests.test_tools import load_tool


@pytest.fixture
def probe(monkeypatch):
    tool = load_tool("check_api.py")
    monkeypatch.setattr(sys, "argv", ["check_api.py", "https://example.test/"])
    return tool


class Reply(io.BytesIO):
    status = 200

    def __init__(self, body, mime="application/json"):
        super().__init__(body)
        self.headers = Message()
        self.headers["Content-Type"] = mime


def test_probe_checks_both_services_in_order(probe, monkeypatch):
    calls = []

    def request(url, timeout):
        calls.append(url)
        assert timeout == 90
        if url.endswith("/health"):
            return Reply(b'{"ok":true}', "application/json; charset=utf-8")
        return Reply(b'[{"title":"BMR"}]')

    monkeypatch.setattr(probe, "urlopen", request)
    assert probe.main() == 0
    assert calls == ["https://example.test/health", "https://example.test/formulas"]


@pytest.mark.parametrize(
    "code,header,value,expected",
    [
        (429, "cf-mitigated", "challenge", "Cloudflare challenge"),
        (403, "CF-Mitigated", "challenge", "Cloudflare challenge"),
        (429, "Retry-After", "45", "Retry-After: 45"),
        (503, "Content-Type", "text/html", "deployment logs"),
    ],
)
def test_http_failures_stop_before_second_request(probe, monkeypatch, capsys, code, header, value, expected):
    def request(url, timeout):
        assert url.endswith("/health")
        headers = Message()
        headers[header] = value
        raise HTTPError(url, code, "unavailable", headers, io.BytesIO(b"private error details"))

    monkeypatch.setattr(probe, "urlopen", request)
    assert probe.main() == 1
    output = capsys.readouterr()
    assert expected in output.out
    assert "private error details" not in output.out + output.err


@pytest.mark.parametrize(
    "body,mime",
    [
        (b"<html>Loading</html>", "text/html"),
        (b'{"ok":', "application/json"),
        (b'{"ok":"true"}', "application/json"),
        (b'{"ok":false}', "application/json"),
        (b"null", "application/json"),
    ],
)
def test_http_200_alone_is_not_enough(probe, monkeypatch, body, mime):
    monkeypatch.setattr(probe, "urlopen", lambda url, timeout: Reply(body, mime))
    assert probe.main() == 1


@pytest.mark.parametrize("body", [b"[]", b'[{"title":""}]', b'[{"title":"BMR"},null]'])
def test_formula_check_detects_missing_content(probe, monkeypatch, body):
    def request(url, timeout):
        return Reply(b'{"ok":true}' if url.endswith("/health") else body)

    monkeypatch.setattr(probe, "urlopen", request)
    assert probe.main() == 1


def test_network_failure_reports_which_endpoint_failed(probe, monkeypatch, capsys):
    def request(url, timeout):
        if url.endswith("/health"):
            return Reply(b'{"ok":true}')
        raise URLError("connection timed out")

    monkeypatch.setattr(probe, "urlopen", request)
    assert probe.main() == 1
    assert "/formulas: connection failed" in capsys.readouterr().err
