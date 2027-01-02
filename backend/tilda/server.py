"""Tiny test server. Run:  python -m tilda.server   (demo mode: TILDA_FAKE=1)

Flow: browser records -> POST /transcribe -> ffmpeg makes a 16 kHz WAV ->
1) quick first pass in Roman letters to catch a greeting -> 2) real pass in the greeted language.
"""
import json
import os
import subprocess
import tempfile
import time
from collections import OrderedDict, defaultdict, deque

from .agent import interpret
from urllib.parse import unquote

from flask import Flask, Response, jsonify, request, send_from_directory

from .engines import Engine, EngineError, GroqEngine, Result, SarvamEngine, WhisperEngine, default_chain
from . import demo
from .greetings import BETA, GREETINGS, detect_greeting, rank_by_followup
from .router import AllEnginesFailed, transcribe
from .talk import TalkError, reply as talk_reply, speak as talk_speak, stream_turn as talk_stream
from . import tools
from .translate import TranslateError, translate, transliterate

app = Flask(__name__, static_folder="static")
app.config["MAX_CONTENT_LENGTH"] = int(os.environ.get("TILDA_MAX_UPLOAD_MB", "25")) * 1024 * 1024


def jbody() -> dict:
    """The JSON body, or an empty dict when it is missing, broken or not an object (so a bad request cannot crash a route)."""
    j = request.get_json(silent=True)
    return j if isinstance(j, dict) else {}


def clean_messages(v) -> list:
    """Only real {role, content} chat turns; anything else (a string, numbers, a turn with no text) is dropped, so a bad request cannot crash a route."""
    if not isinstance(v, list):
        return []
    return [m for m in v if isinstance(m, dict) and isinstance(m.get("content"), str) and isinstance(m.get("role", "user"), str)]


def _ip() -> str:
    return (request.headers.get("X-Forwarded-For", request.remote_addr or "?")).split(",")[0].strip()[:64]


@app.errorhandler(413)
def _too_big(e):
    return jsonify(error="that file is too big"), 413


@app.errorhandler(Exception)
def _any_error(e):
    from werkzeug.exceptions import HTTPException
    if isinstance(e, HTTPException):
        return jsonify(error=e.description), e.code
    app.logger.error("unhandled: %s", e)
    return jsonify(error="something went wrong on the server"), 500

# Protect the paid speech credits: a per-address rate limit, a daily cap, and a duplicate-upload cache.
_HITS = defaultdict(deque)
_DAY = {"day": "", "n": 0}
_ALL = deque()  # every POST in the last minute, so rotating fake addresses cannot get round the per-address limit
_DONE = OrderedDict()  # piece id -> finished answer, so a retried upload is not billed twice

# Honeypot: real apps/scanners probe these paths looking for an open admin panel or a leaked
# config file. Nothing here is real; touching one just gets the IP banned from every route.
_BANNED: set[str] = set()  # shortcut: resets on server restart, not persisted; fine for a free/starter dyno

# Distinct devices seen today, for the dashboard. Shortcut: resets on server restart, not persisted;
# TILDA_USAGE_LOG is the durable record (also resets on a free-dyno restart, which is fine for now).
_SEEN_TODAY = {"day": "", "ids": set()}
_USAGE_LOG = os.environ.get("TILDA_USAGE_LOG", "/tmp/tilda_usage.jsonl")

# Paid plans (₹99/month, ₹999/year): once an id is marked pro, the free-tier daily cap below no
# longer applies to it. Nothing calls mark_pro yet — that's for whatever verifies a real purchase
# (Google Play Billing webhook once that's set up in Play Console; can't be wired from code alone).
_PRO_FILE = os.environ.get("TILDA_PRO_LOG", "/tmp/tilda_pro.jsonl")
_PRO: set[str] = set()  # shortcut: resets on restart, reloaded from _PRO_FILE below (itself on /tmp, so also lost on a Render redeploy until this moves to a real database)
# Licences ended by the owner: comma-separated device ids in TILDA_REVOKED_DEVICES. Those installs get a
# plain message on every request. Shortcut: changes need a restart; move to a database when there are many.
_REVOKED = {d.strip() for d in os.environ.get("TILDA_REVOKED_DEVICES", "").split(",") if d.strip()}
_USER_DAY: dict[str, dict] = {}  # device/user id -> {"day", "n"}, for the free-tier cap; shortcut: resets on restart, same as _DAY above
# Routes that don't use paid speech/AI credits, so they're not capped by the free-tier limit.
_UNCAPPED_ROUTES = {"/feedback", "/relabel", "/code", "/grammar", "/translit"}  # the last two follow each piece of speech by themselves
_PIECES_PER_USE = 20  # a note or meeting arrives in pieces of 10 to 20 seconds: about 5 minutes of it is one use


def _load_pro() -> None:
    try:
        with open(_PRO_FILE, encoding="utf-8") as f:
            for line in f:
                try:
                    _PRO.add(json.loads(line)["id"])
                except (json.JSONDecodeError, KeyError):
                    pass
    except OSError:
        pass


_load_pro()


def mark_pro(id_: str, plan: str) -> None:
    """Call once a subscription purchase is verified. Nothing calls this yet (see _PRO above)."""
    if not id_:
        return
    _PRO.add(id_)
    try:
        with open(_PRO_FILE, "a", encoding="utf-8") as f:
            f.write(json.dumps({"id": id_, "plan": plan, "since": tools.now_text()}) + "\n")
    except OSError:
        pass


def _log_usage(device: str) -> None:
    if not device:
        return
    day = time.strftime("%Y-%m-%d", time.gmtime())
    if _SEEN_TODAY["day"] != day:
        _SEEN_TODAY.update(day=day, ids=set())
    _SEEN_TODAY["ids"].add(device)
    try:
        with open(_USAGE_LOG, "a", encoding="utf-8") as f:
            f.write(json.dumps({"time": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "device": device}) + "\n")
    except OSError:
        pass


@app.route("/admin", methods=["GET", "POST"])
@app.route("/wp-login.php", methods=["GET", "POST"])
@app.route("/.env")
@app.route("/config.php")
@app.route("/phpmyadmin")
@app.route("/.git/config")
def _honeypot():
    _BANNED.add(_ip())
    return jsonify(error="not found"), 404


@app.before_request
def _guard():
    demo.start_request(unquote(request.headers.get("X-Tilda-Demo", "")))  # first: every route's Sarvam use is decided here
    ip = _ip()
    if ip in _BANNED:
        return jsonify(error="forbidden"), 403
    device = request.headers.get("X-Tilda-Device", "")[:64]
    if device and device in _REVOKED:
        return jsonify(error="This copy's license has ended. Contact the owner to renew."), 403
    if request.method != "POST":
        return None
    want = os.environ.get("TILDA_APP_KEY")
    if want and request.headers.get("X-Tilda-Key") != want:
        return jsonify(error="unauthorized"), 401
    now = time.time()
    while _ALL and now - _ALL[0] > 60:
        _ALL.popleft()
    if len(_ALL) >= int(os.environ.get("TILDA_GLOBAL_PER_MIN", "300")):
        return jsonify(error="busy right now, try again in a moment"), 429
    _ALL.append(now)
    q = _HITS[ip]
    while q and now - q[0] > 60:
        q.popleft()
    if len(q) >= int(os.environ.get("TILDA_RATE_PER_MIN", "40")):
        return jsonify(error="too many requests, slow down"), 429
    q.append(now)
    day = time.strftime("%Y-%m-%d", time.gmtime())
    if _DAY["day"] != day:
        _DAY.update(day=day, n=0)
    _DAY["n"] += 1
    _log_usage(device)
    if _DAY["n"] > int(os.environ.get("TILDA_DAILY_CAP", "3000")):
        return jsonify(error="daily limit reached"), 429
    if device and device not in _PRO and not demo.granted() and request.path not in _UNCAPPED_ROUTES:  # a demo code has its own minutes
        rec = _USER_DAY.setdefault(device, {"day": "", "n": 0})
        if rec["day"] != day:
            rec.update(day=day, n=0, pieces=0)
        if request.path == "/transcribe" and request.form.get("session"):
            rec["pieces"] += 1
            rec["n"] += rec["pieces"] % _PIECES_PER_USE == 1
        else:
            rec["n"] += 1
        if rec["n"] > int(os.environ.get("TILDA_FREE_DAILY_CAP", "50")):
            return jsonify(error="free_limit", message="Free plan: 50 uses a day. ₹99/month or ₹999/year removes the limit."), 429
    return None


class _Demo(Engine):
    """Fake engines so the page can be tried before any key or model exists."""

    def __init__(self, name, fail):
        self.name, self.fail = name, fail

    def transcribe(self, wav, lang):
        if self.fail:
            raise EngineError("demo failure")
        return Result(f"(demo text, language {lang})", self.name)


def chains(sarvam_ok: bool = True):
    if os.environ.get("TILDA_FAKE"):
        demo_chain = [_Demo("demo-sarvam", True), _Demo("demo-conformer", False)]
        return demo_chain, demo_chain
    if sarvam_ok:
        # first pass uses Roman letters so greetings like "namaskaram" can be matched
        return [SarvamEngine(mode="translit"), WhisperEngine("small", "whisper-small")], default_chain()
    # no valid demo code: Sarvam is never called, so the paid credits are untouched
    free_main = [e for e in default_chain() if not isinstance(e, SarvamEngine)]
    return [GroqEngine(), WhisperEngine("small", "whisper-small")], free_main


@app.get("/")
def index():
    return send_from_directory(app.static_folder, "index.html")


@app.get("/health")
def health():
    return "ok"


def _tail_jsonl(path: str, limit: int) -> list[dict]:
    """Last [limit] lines of a JSONL file, newest first. Missing file or bad lines are skipped."""
    out: list[dict] = []
    try:
        with open(path, encoding="utf-8") as f:
            lines = f.readlines()
    except OSError:
        return out
    for line in reversed(lines[-5000:]):  # shortcut: only looks at the most recent 5000 lines
        try:
            out.append(json.loads(line))
        except json.JSONDecodeError:
            continue
        if len(out) >= limit:
            break
    return out


@app.get("/dash")
def dashboard():
    """Usage counts and recent complaints/suggestions. A shared key today; Google sign-in layers on top later."""
    import html as _html
    want = os.environ.get("ADMIN_KEY")
    if not want or request.args.get("key") != want:
        return jsonify(error="forbidden"), 403

    day = time.strftime("%Y-%m-%d", time.gmtime())
    today_ids = _SEEN_TODAY["ids"] if _SEEN_TODAY["day"] == day else set()
    week_cutoff = time.time() - 7 * 86400
    week_ids: set[str] = set()
    for rec in _tail_jsonl(_USAGE_LOG, 5000):
        try:
            t = time.mktime(time.strptime(rec["time"], "%Y-%m-%dT%H:%M:%SZ"))
        except (KeyError, ValueError):
            continue
        if t >= week_cutoff:
            week_ids.add(rec.get("device", ""))
    week_ids.discard("")

    feedback = _tail_jsonl(os.environ.get("FEEDBACK_LOG", "/tmp/tilda_feedback.jsonl"), 50)
    rows = "".join(
        f"<tr><td>{_html.escape(r.get('time', ''))}</td><td>{_html.escape(r.get('kind', ''))}</td>"
        f"<td>{_html.escape(r.get('lang', ''))}</td><td>{_html.escape(r.get('text', ''))}</td></tr>"
        for r in feedback
    ) or "<tr><td colspan=4>Nothing yet.</td></tr>"

    return Response(f"""<!doctype html><html><head><meta charset="utf-8">
<title>Tilaya dashboard</title>
<style>body{{font-family:sans-serif;margin:24px;color:#13211D}}
.cards{{display:flex;gap:16px;margin-bottom:24px}}
.card{{background:#E1F3EC;border-radius:12px;padding:16px 20px;min-width:140px}}
.card b{{font-size:28px;display:block}}
table{{border-collapse:collapse;width:100%}}
td,th{{border-bottom:1px solid #CFE0D9;padding:8px;text-align:left;font-size:14px;vertical-align:top}}</style>
</head><body>
<h1>Tilaya</h1>
<div class="cards">
<div class="card"><b>{_DAY['n']}</b>requests today</div>
<div class="card"><b>{len(today_ids)}</b>people today</div>
<div class="card"><b>{len(week_ids)}</b>people this week</div>
<div class="card"><b>{len(_PRO)}</b>paid subscribers</div>
</div>
<h2>Devices today (copy an id into TILDA_REVOKED_DEVICES to end its licence)</h2>
<p style="font-size:14px">{_html.escape(', '.join(sorted(today_ids))) or 'None yet.'}</p>
<h2>Complaints &amp; suggestions</h2>
<table><tr><th>When</th><th>Kind</th><th>Language</th><th>Text</th></tr>{rows}</table>
</body></html>""", mimetype="text/html")


@app.get("/version")
def version():
    """What the latest Play Store build is, so old installs can show an update banner."""
    return jsonify(
        latest=os.environ.get("TILDA_LATEST_VERSION", "0.1.0"),
        url=os.environ.get("TILDA_PLAY_STORE_URL", "https://play.google.com/store/apps/details?id=com.tilda.app"),
    )


@app.get("/status")
def status():
    """Which voice keys are set. The test page shows a plain 'key not set' note instead of failing."""
    sarvam, groq = bool(os.environ.get("SARVAM_API_KEY")), bool(os.environ.get("GROQ_API_KEY"))
    demo = bool(os.environ.get("TILDA_FAKE"))
    return jsonify(sarvam=sarvam, groq=groq, demo=demo, ready=demo or sarvam or groq)


@app.post("/code")
def check_code():
    """Is the demo code in the header good right now? A POST, so the per-minute limit stops anyone guessing codes."""
    return jsonify(valid=bool(demo.granted()))


@app.post("/act")
def act():
    return jsonify(interpret(jbody().get("text", "")))


@app.post("/translate")
def do_translate():
    j = jbody()
    text, source, target = j.get("text", ""), j.get("source", "auto"), j.get("target", "en-IN")
    if os.environ.get("TILDA_FAKE"):
        return jsonify(text=f"(demo translation to {target}) {text}", target=target)
    try:
        return jsonify(text=translate(text, source, target), target=target)
    except TranslateError as e:
        return jsonify(error=str(e)), 502


@app.post("/chat")
def do_chat():
    j = jbody()
    msgs, lang = clean_messages(j.get("messages")), j.get("lang", "en-IN")
    if os.environ.get("TILDA_FAKE"):
        return jsonify(reply="(demo reply) " + (msgs[-1]["content"] if msgs else ""))
    try:
        return jsonify(reply=talk_reply(msgs, lang))
    except TalkError as e:
        app.logger.error("chat failed: %s", e)
        return jsonify(error=str(e)), 502
    except Exception as e:  # network problems must not crash the worker
        app.logger.error("chat crashed: %s", e)
        return jsonify(error="chat unavailable"), 502


@app.post("/talk")
def talk_route():
    """Streams the answer sentence by sentence, each with its voice, as one JSON object per line."""
    j = jbody()
    msgs, lang = clean_messages(j.get("messages")), j.get("lang", "en-IN")

    def num(v):
        try:
            return float(v)
        except (TypeError, ValueError):
            return None

    lat, lon = num(j.get("lat")), num(j.get("lon"))

    def gen():
        try:
            if os.environ.get("TILDA_FAKE"):
                yield json.dumps({"text": "(demo reply) " + (msgs[-1]["content"] if msgs else "")}) + "\n"
                return
            ctx = tools.context_for(msgs, lat, lon)
            if ctx["intent"]:
                yield json.dumps({"intent": ctx["intent"]}) + "\n"
            for item in talk_stream(msgs, lang, extra=ctx["extra"], voice=j.get("voice") is not False):
                yield json.dumps(item) + "\n"
        except TalkError as e:
            yield json.dumps({"error": str(e)}) + "\n"
        except Exception as e:  # a failing lookup must never leave the person in silence
            app.logger.error("talk crashed: %s", e)
            yield json.dumps({"error": "talk unavailable"}) + "\n"

    return Response(gen(), mimetype="application/x-ndjson", headers={"X-Accel-Buffering": "no", "Cache-Control": "no-cache"})


@app.post("/feedback")
def feedback():
    j = jbody()
    kind, text = j.get("kind", "suggestion"), str(j.get("text", "")).strip()[:2000]
    if kind not in ("complaint", "suggestion") or not text:
        return jsonify(error="say what the complaint or suggestion is"), 400
    return jsonify(tools.save_feedback(kind, text, str(j.get("lang", ""))[:12], str(j.get("who", ""))[:60]))


@app.post("/read")
def read_photo():
    """A photo of text (sign, medicine strip, bill) in, the text and its translation out."""
    j = jbody()
    img, lang = str(j.get("image", "")), j.get("lang", "en-IN")
    if len(img) < 100:
        return jsonify(error="no photo received"), 400
    if os.environ.get("TILDA_FAKE"):
        return jsonify(original="(demo) Take one tablet after food", text="(demo) खाने के बाद एक गोली लें")
    from .translate import NAMES
    try:
        return jsonify(tools.read_image(img, NAMES.get(lang, "English"), lang))
    except tools.ToolError as e:
        return jsonify(error=str(e)), 502


@app.post("/describe")
def describe_picture():
    """A picture (a screen area the person dragged a box around) in, a plain-words explanation out."""
    j = jbody()
    img, lang = str(j.get("image", "")), j.get("lang", "en-IN")
    if len(img) < 100:
        return jsonify(error="no picture received"), 400
    if os.environ.get("TILDA_FAKE"):
        return jsonify(text="(demo) A settings window with a few switches.")
    from .translate import NAMES
    try:
        return jsonify(tools.describe_image(img, NAMES.get(lang, "English")))
    except tools.ToolError as e:
        return jsonify(error=str(e)), 502


@app.post("/relabel")
def relabel():
    """The label text already read, translated again into another language, paragraph by paragraph."""
    j = jbody()
    original, lang = str(j.get("original", "")).strip(), j.get("lang", "en-IN")
    if not original:
        return jsonify(error="nothing to translate"), 400
    if os.environ.get("TILDA_FAKE"):
        return jsonify(text="(demo) " + original)
    from .translate import NAMES
    letters = [c for c in original if c.isalpha()]
    foreign = letters and sum(1 for c in letters if ord(c) > 0x024F) / len(letters) > 0.3  # the label is not in Latin script
    text = tools._faithful(original, lang, NAMES.get(lang, "English")) if (not lang.startswith("en") or foreign) else original
    if not text:
        return jsonify(error="could not translate just now"), 502
    facts = tools.label_facts(original)
    if facts and not lang.startswith("en"):
        try:
            from .translate import translate
            facts = translate(facts, "en-IN", lang).strip() or facts
        except Exception:
            pass
    return jsonify(text=(text + "\n\n" + facts).strip() if facts else text)


@app.post("/ask")
def ask_product():
    """A spoken question about a photographed product: price, ingredients, anything on the web. Facts only."""
    j = jbody()
    q, label, lang = str(j.get("question", "")).strip(), str(j.get("label", "")), j.get("lang", "en-IN")
    if len(q) < 3:
        return jsonify(error="no question received"), 400
    if os.environ.get("TILDA_FAKE"):
        return jsonify(text="(demo) Around Rs 14 to 22. Prices change.")
    from .translate import NAMES
    try:
        return jsonify(text=tools.product_answer(q, label, NAMES.get(lang, "English")))
    except tools.ToolError as e:
        return jsonify(error=str(e)), 502


@app.post("/summary")
def do_summary():
    j = jbody()
    text, lang = str(j.get("text", "")).strip(), j.get("lang", "en-IN")
    if len(text) < 20:
        return jsonify(error="not enough words to summarise yet"), 400
    if os.environ.get("TILDA_FAKE"):
        return jsonify(text="Notes\n- (demo) " + text[:80])
    try:
        from .translate import NAMES
        return jsonify(text=tools.summarize(text, NAMES.get(lang, "English")))
    except tools.ToolError as e:
        return jsonify(error=str(e)), 502


# Languages whose verbs or adjectives change with the speaker's gender (first person and some past tenses).
GENDERED = {"hi", "ur", "pa", "gu", "mr", "ne", "sd", "ks", "te", "ta", "kn", "ml"}

@app.post("/grammar")
def do_grammar():
    """Rewrite one line so its gendered verb forms match the speaker. Meaning is kept; nothing else is changed."""
    j = jbody()
    text, lang, gender = str(j.get("text", "")).strip(), str(j.get("lang", "hi-IN")), j.get("gender", "unknown")
    if not text or gender not in ("woman", "man") or lang.split("-")[0] not in GENDERED:
        return jsonify(text=text)  # nothing to fix: no model call, no credits used
    if os.environ.get("TILDA_FAKE"):
        return jsonify(text=text)
    from . import groq
    who = "a woman" if gender == "woman" else "a man"
    prompt = (f"The speaker is {who}. Rewrite the user's sentence in the same language so every verb and adjective "
              "agrees with that speaker's gender. Keep the meaning and every other word the same. Reply with the sentence only.")
    try:
        out = groq.chat([{"role": "system", "content": prompt}, {"role": "user", "content": text}],
                        max_tokens=300, temperature=0, timeout=15).strip()
        return jsonify(text=out or text)
    except groq.GroqError:
        return jsonify(text=text)


@app.post("/translit")
def do_translit():
    j = jbody()
    text, source, target = j.get("text", ""), j.get("source", "auto"), j.get("target", "hi-IN")
    if os.environ.get("TILDA_FAKE"):
        return jsonify(text=f"(demo letters in {target}) {text}", target=target)
    try:
        return jsonify(text=transliterate(text, source, target), target=target)
    except TranslateError as e:
        return jsonify(error=str(e)), 502


@app.post("/speak")
def do_speak():
    j = jbody()
    if os.environ.get("TILDA_FAKE"):
        return jsonify(error="no voice in demo mode"), 503
    try:
        audio = talk_speak(j.get("text", ""), j.get("lang", "en-IN"))
        if j.get("pan") in ("l", "r"):  # earbud mode: the voice plays in one ear only
            audio = pan_audio(audio, j["pan"])
        return jsonify(audio=audio)
    except TalkError as e:
        app.logger.error("speak failed: %s", e)
        return jsonify(error=str(e)), 502
    except Exception as e:
        app.logger.error("speak crashed: %s", e)
        return jsonify(error="voice unavailable"), 502


@app.get("/languages")
def languages():
    return jsonify(sorted(GREETINGS))


@app.get("/beta")
def beta():
    return jsonify(sorted(BETA))


class BadAudio(Exception):
    pass


def to_wav(raw: bytes) -> str:
    src = tempfile.NamedTemporaryFile(suffix=".webm", delete=False)
    src.write(raw)
    src.close()
    out = src.name + ".wav"
    try:
        subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", src.name,
                        "-af", "highpass=f=90,afftdn=nr=12:nf=-30,dynaudnorm=f=150:g=7",  # cut traffic rumble and hiss, even out loudness
                        "-ar", "16000", "-ac", "1", out], check=True, timeout=60)
    except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
        try:
            os.unlink(out)
        except OSError:
            pass
        raise BadAudio("could not read that audio")
    finally:
        try:
            os.unlink(src.name)
        except OSError:
            pass
    return out


def pan_audio(b64: str, side: str) -> str:
    """Stereo mp3 with the voice in the left or right ear only. Falls back to the plain audio if ffmpeg fails."""
    import base64
    src = tempfile.NamedTemporaryFile(suffix=".bin", delete=False)
    src.write(base64.b64decode(b64))
    src.close()
    out = src.name + ".mp3"
    pan = "pan=stereo|c0=c0|c1=0*c0" if side == "l" else "pan=stereo|c0=0*c0|c1=c0"
    try:
        subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", src.name, "-af", pan, "-b:a", "32k", out],
                       check=True, timeout=20)
        with open(out, "rb") as f:
            return base64.b64encode(f.read()).decode()
    except Exception:
        return b64
    finally:
        for f in (src.name, out):
            try:
                os.unlink(f)
            except OSError:
                pass


@app.post("/transcribe")
def do_transcribe():
    piece = request.form.get("piece", "")
    cache_key = f"{_ip()}|{piece}"  # a piece id from another phone must never return this phone's text
    if piece and cache_key in _DONE:
        return jsonify(_DONE[cache_key])
    if "audio" not in request.files:
        return jsonify(error="no audio received"), 400
    raw = request.files["audio"].read()
    forced = request.form.get("lang", "auto")  # "auto" = greeting then auto-detect
    session = request.form.get("session", "")[:64]  # room-mode recording id: groups clips for speaker coloring
    mine = [x for x in request.form.get("mine", "").split(",") if x][:12]  # the user's own languages
    hints = request.form.get("hints", "")[:400]  # optional personal word list, used for this request only
    enroll = request.form.get("enroll") == "1"  # this clip is the owner's voice: send its fingerprint back
    owner_vec = None
    if not enroll:
        try:
            owner_vec = json.loads(request.form.get("voiceprint", "")) or None
        except ValueError:
            owner_vec = None
    try:
        wav = to_wav(raw)
    except BadAudio as e:
        return jsonify(error=str(e)), 400
    if owner_vec:
        try:
            sim = tools.voice_similarity(owner_vec, wav)
        except Exception as e:
            sim = None
            app.logger.warning("voice_similarity failed: %s", e)
        if sim is not None and sim < 0.80:  # someone else's voice: never transcribed, never logged
            os.unlink(wav)
            return jsonify(text="", rejected=True)
    speaker = None
    if session:
        try:
            speaker = tools.speaker_id(wav, session)
        except Exception as e:  # coloring is a nice-to-have; never let it break the actual transcript
            app.logger.warning("speaker_id failed: %s", e)
    first_chain, main_chain = chains(sarvam_ok=bool(demo.granted()))
    log, greeting_langs, said = [], None, ""
    try:
        if forced == "auto" and request.form.get("fast") != "1":  # fast: long notes skip the greeting check
            try:
                first, first_log = transcribe(wav, "unknown", first_chain, timeout=8)
                said = first.text
                greeting_langs, rest = detect_greeting(said)
                if greeting_langs:
                    # Standby set: greeting languages the user really speaks. If none match, keep all.
                    own = [l for l in greeting_langs if l in mine]
                    if mine and not own:  # greeting was in a language the user did not choose: drop it
                        return jsonify(text="", rejected=True)
                    ranked = rank_by_followup(own or greeting_langs, rest)
                    # the standby languages go first; Hindi and English stay only as last resorts
                    greeting_langs = ranked
                    # Still several? The engine's own guess on the words after the name breaks the tie.
                    heard = getattr(first, "language", None)
                    if heard in greeting_langs:
                        greeting_langs = [heard] + [l for l in greeting_langs if l != heard]
            except AllEnginesFailed as e:
                first_log = e.attempts
            log += [("first pass: " + a, b) for a, b in first_log]
        langs = [forced] if forced != "auto" else (greeting_langs or ["unknown"])
        err = None
        for lang in langs:
            try:
                res, main_log = transcribe(wav, lang, main_chain, timeout=8, hints=hints)
                log += main_log
                if lang == "unknown" and mine and res.language and res.language not in mine:
                    # auto-detect picked a language the user did not choose: drop it, never transcribe it
                    return jsonify(text="", rejected=True, language=res.language)
                res.text = tools.clean_tail(res.text)
                shown = res.language if (lang == "unknown" and getattr(res, "language", None)) else lang
                answer = dict(text=res.text, engine=res.engine, language=shown,
                              greeting_found=bool(greeting_langs), heard_first=said, log=log,
                              action=interpret(res.text))
                if speaker is not None:
                    answer["speaker"] = speaker
                if enroll:
                    answer["voiceprint"] = tools.voiceprint_vector(wav)
                if piece:
                    _DONE[cache_key] = answer
                    while len(_DONE) > 200:
                        _DONE.popitem(last=False)
                return jsonify(answer)
            except AllEnginesFailed as e:
                log += e.attempts
                err = e
        app.logger.error("every engine failed: %s", log)
        return jsonify(error="every engine failed", log=log), 502
    finally:
        os.unlink(wav)


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=int(os.environ.get("PORT", 8000)))
