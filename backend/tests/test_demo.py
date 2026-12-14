import json
import time
from tilda import demo


def _setup(monkeypatch, tmp_path, codes):
    monkeypatch.setenv("TILDA_DEMO_CODES", json.dumps(codes))
    monkeypatch.setenv("TILDA_DEMO_USAGE", str(tmp_path / "usage.json"))


def test_valid_code_is_allowed(monkeypatch, tmp_path):
    _setup(monkeypatch, tmp_path, {"blue-fox-42": {"minutes": 30, "expires": "2999-01-01"}})
    assert demo.allowed("blue-fox-42") == "blue-fox-42"


def test_unknown_empty_or_wrong_code_is_refused(monkeypatch, tmp_path):
    _setup(monkeypatch, tmp_path, {"blue-fox-42": {"minutes": 30, "expires": "2999-01-01"}})
    assert demo.allowed("") is None
    assert demo.allowed("blue-fox-43") is None
    assert demo.allowed("blue-fox") is None


def test_expired_code_is_refused(monkeypatch, tmp_path):
    _setup(monkeypatch, tmp_path, {"old": {"minutes": 30, "expires": "2000-01-01"}})
    assert demo.allowed("old") is None


def test_code_stops_after_its_minutes_are_used(monkeypatch, tmp_path):
    _setup(monkeypatch, tmp_path, {"small": {"minutes": 1, "expires": "2999-01-01"}})
    assert demo.allowed("small") == "small"
    demo.record("small", 60)
    assert demo.allowed("small") is None


def test_usage_is_kept_per_code(monkeypatch, tmp_path):
    _setup(monkeypatch, tmp_path, {"a": {"minutes": 1, "expires": "2999-01-01"},
                                   "b": {"minutes": 1, "expires": "2999-01-01"}})
    demo.record("a", 60)
    assert demo.allowed("a") is None
    assert demo.allowed("b") == "b"


def test_bad_config_refuses_everything(monkeypatch, tmp_path):
    monkeypatch.setenv("TILDA_DEMO_CODES", "not json")
    monkeypatch.setenv("TILDA_DEMO_USAGE", str(tmp_path / "usage.json"))
    assert demo.allowed("anything") is None
