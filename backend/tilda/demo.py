"""Demo codes: only a buyer holding a valid code gets the paid Sarvam engine.

Codes live in the TILDA_DEMO_CODES env var as JSON, for example:
  {"blue-fox-42": {"minutes": 30, "expires": "2027-01-31"}}
Usage is counted in seconds of audio sent to Sarvam, per code, in TILDA_DEMO_USAGE.
Everyone else (no code, unknown code, expired, or used up) gets Groq and the phone's own voice.
"""
import contextvars
import hmac
import json
import os
import threading
import time
import wave

_LOCK = threading.Lock()
# The demo code key for the request being served (None when the request has no valid, unused code).
_GRANTED: contextvars.ContextVar = contextvars.ContextVar("tilda_demo_granted", default=None)
# Every Sarvam call that is not audio costs this many seconds of the code's allowance.
FLAT_SECONDS = float(os.environ.get("TILDA_DEMO_FLAT_SECONDS", "10"))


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


def _still_valid(key: str) -> bool:
    entry = _codes().get(key)
    if not isinstance(entry, dict):
        return False
    expires = str(entry.get("expires", ""))
    if expires and time.strftime("%Y-%m-%d", time.gmtime()) > expires:
        return False
    cap = float(entry.get("minutes", 0)) * 60
    return float(_read_usage().get(key, 0)) < cap


def allowed(code: str) -> str | None:
    """Return the code's stored key if it is valid, unexpired and has minutes left; otherwise None."""
    if not code:
        return None
    with _LOCK:
        _, key = _find(code)
        return key if key and _still_valid(key) else None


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


def start_request(code: str) -> None:
    """Called for every request before anything else. Resets the gate, so a worker thread never keeps an old grant."""
    _GRANTED.set(allowed(code[:64]) if code else None)


def granted() -> str | None:
    """The stored key of the valid code on this request, or None."""
    return _GRANTED.get()


def sarvam_key(charge: float | None = FLAT_SECONDS) -> str | None:
    """The Sarvam key, but only for a request with a valid, unused demo code. Everyone else gets None.
    [charge] seconds are taken from the code when the key is handed out; None means the caller charges later with charge()."""
    code = _GRANTED.get()
    key = os.environ.get("SARVAM_API_KEY")
    if not code or not key:
        return None
    with _LOCK:
        if not _still_valid(code):  # the allowance may have run out since this request started
            return None
    if charge is not None:
        record(code, charge)
    return key


def charge(seconds: float) -> None:
    """Charge the request's demo code, e.g. the audio length after a successful Sarvam transcription."""
    code = _GRANTED.get()
    if code:
        record(code, seconds)


def submit(pool, fn, *args):
    """Run [fn] on a worker thread with this request's gate, since thread pools do not carry context by themselves."""
    import contextvars as _cv
    return pool.submit(_cv.copy_context().run, fn, *args)
