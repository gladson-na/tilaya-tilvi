"""Demo codes: only a buyer holding a valid code gets the paid Sarvam engine.

Codes live in the TILDA_DEMO_CODES env var as JSON, for example:
  {"blue-fox-42": {"minutes": 30, "expires": "2027-01-31"}}
Usage is counted in seconds of audio sent to Sarvam, per code, in TILDA_DEMO_USAGE.
Everyone else (no code, unknown code, expired, or used up) gets Groq and the phone's own voice.
"""
import hmac
import json
import os
import threading
import time
import wave

_LOCK = threading.Lock()


def _codes() -> dict:
    try:
        data = json.loads(os.environ.get("TILDA_DEMO_CODES", "") or "{}")
    except ValueError:
        return {}
    return data if isinstance(data, dict) else {}


def _usage_path() -> str:
    # shortcut: a plain JSON file; on a host with an ephemeral disk the counts reset on restart, so set a persistent path
    return os.environ.get("TILDA_DEMO_USAGE", "/tmp/tilda-demo-usage.json")


def _read_usage() -> dict:
    try:
        with open(_usage_path(), encoding="utf-8") as f:
            data = json.load(f)
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def _find(code: str):
    """The matching entry and its stored key. Compares every entry so timing does not reveal which one matched."""
    found, key = None, None
    for k, v in _codes().items():
        if hmac.compare_digest(k.encode(), code.encode()):
            found, key = v, k
    return found, key


def allowed(code: str) -> str | None:
    """Return the code's stored key if it is valid, unexpired and has minutes left; otherwise None."""
    if not code:
        return None
    with _LOCK:
        entry, key = _find(code)
        if not isinstance(entry, dict):
            return None
        expires = str(entry.get("expires", ""))
        if expires and time.strftime("%Y-%m-%d", time.gmtime()) > expires:
            return None
        cap = float(entry.get("minutes", 0)) * 60
        used = float(_read_usage().get(key, 0))
        return key if used < cap else None


def record(key: str, seconds: float) -> None:
    with _LOCK:
        usage = _read_usage()
        usage[key] = round(float(usage.get(key, 0)) + seconds, 2)
        tmp = _usage_path() + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(usage, f)
        os.replace(tmp, _usage_path())


def wav_seconds(path: str) -> float:
    try:
        with wave.open(path, "rb") as w:
            return w.getnframes() / float(w.getframerate())
    except (wave.Error, OSError):
        return 0.0
