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


def test_no_code_means_no_sarvam_key(monkeypatch, tmp_path):
    _setup(monkeypatch, tmp_path, {"c1": {"minutes": 30, "expires": "2999-01-01"}})
    monkeypatch.setenv("SARVAM_API_KEY", "paid-key")
    demo.start_request("")
    assert demo.sarvam_key() is None
    demo.start_request("wrong")
    assert demo.sarvam_key() is None


def test_valid_code_gets_key_and_is_charged_per_call(monkeypatch, tmp_path):
    _setup(monkeypatch, tmp_path, {"c1": {"minutes": 1, "expires": "2999-01-01"}})
    monkeypatch.setenv("SARVAM_API_KEY", "paid-key")
    monkeypatch.setattr(demo, "FLAT_SECONDS", 10.0)
    demo.start_request("c1")
    assert demo.sarvam_key() == "paid-key"
    assert json.loads((tmp_path / "usage.json").read_text())["c1"] == 10.0


def test_used_up_code_loses_the_key_mid_session(monkeypatch, tmp_path):
    _setup(monkeypatch, tmp_path, {"c1": {"minutes": 1, "expires": "2999-01-01"}})
    monkeypatch.setenv("SARVAM_API_KEY", "paid-key")
    demo.start_request("c1")
    demo.charge(60)
    assert demo.sarvam_key() is None


def test_gate_is_reset_by_the_next_request(monkeypatch, tmp_path):
    _setup(monkeypatch, tmp_path, {"c1": {"minutes": 30, "expires": "2999-01-01"}})
    monkeypatch.setenv("SARVAM_API_KEY", "paid-key")
    demo.start_request("c1")
    demo.start_request("")
    assert demo.sarvam_key() is None


def test_server_grants_only_with_header(monkeypatch, tmp_path):
    _setup(monkeypatch, tmp_path, {"c1": {"minutes": 30, "expires": "2999-01-01"}})
    from tilda import server
    seen = {}
    monkeypatch.setattr(server, "talk_reply", lambda *a, **k: seen.setdefault("key", demo.sarvam_key()) or "ok")
    client = server.app.test_client()
    client.post("/chat", json={"messages": [{"role": "user", "content": "hi"}]})
    assert seen.get("key") is None
    monkeypatch.setenv("SARVAM_API_KEY", "paid-key")
    seen.clear()
    client.post("/chat", json={"messages": [{"role": "user", "content": "hi"}]},
                headers={"X-Tilda-Demo": "c1"})
    assert seen.get("key") == "paid-key"


def test_code_route_says_valid_only_for_a_good_code(monkeypatch, tmp_path):
    _setup(monkeypatch, tmp_path, {"c1": {"minutes": 30, "expires": "2999-01-01"}, "old": {"minutes": 30, "expires": "2020-01-01"}})
    from tilda import server
    client = server.app.test_client()
    for code, want in [("c1", True), ("old", False), ("nope", False), ("", False)]:
        assert client.post("/code", headers={"X-Tilda-Demo": code}).get_json()["valid"] is want
