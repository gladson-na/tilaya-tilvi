import json
import time
import pytest
from tilda import tools
from tilda.engines import Engine, EngineError, Result
from tilda.greetings import detect_greeting
from tilda.router import AllEnginesFailed, transcribe, transcribe_with_greeting


def _sarvam_granted(monkeypatch):
    """This test's request holds a valid, unused demo code, so the paid Sarvam engine may be used."""
    import json as _json
    from tilda import demo
    monkeypatch.setenv("TILDA_DEMO_CODES", _json.dumps({"testcode": {"minutes": 99999, "expires": "2999-01-01"}}))
    monkeypatch.setenv("TILDA_DEMO_USAGE", "/tmp/tilda-test-usage.json")
    demo.start_request("testcode")



class Fake(Engine):
    def __init__(self, name, behaviour, langs=None):
        self.name, self.behaviour, self.langs = name, behaviour, langs

    def transcribe(self, wav, lang):
        if self.behaviour == "error":
            raise EngineError("boom")
        if self.behaviour == "slow":
            time.sleep(1)
        if self.behaviour == "empty":
            return Result("", self.name)
        return Result(f"text from {self.name} in {lang}", self.name)


def test_goes_down_the_chain():
    chain = [Fake("a", "error"), Fake("b", "slow"), Fake("c", "empty"), Fake("d", "ok")]
    res, log = transcribe("x.wav", "te-IN", chain, timeout=0.2)
    assert res.engine == "d"
    assert [o for _, o in log][:3] == ["error: boom", "timeout", "empty"]


def test_skips_unsupported_language():
    chain = [Fake("a", "ok", langs={"hi-IN"}), Fake("b", "ok")]
    res, log = transcribe("x.wav", "te-IN", chain)
    assert res.engine == "b" and log[0][1].startswith("skipped")


def test_all_fail():
    with pytest.raises(AllEnginesFailed):
        transcribe("x.wav", "hi-IN", [Fake("a", "error"), Fake("b", "error")])


@pytest.mark.parametrize("said,lang", [
    ("Namaskaram Tilda please remind me", "te-IN"),
    ("namaskaram tilda", "te-IN"),
    ("Vanakkam Tilda", "ta-IN"),
    ("Namaste Tilda open maps", "hi-IN"),
    ("Sat Sri Akal Tilda", "pa-IN"),
    ("namaskaaram tilda", "te-IN"),  # different spelling
])
def test_greeting_picks_language(said, lang):
    cands, _ = detect_greeting(said)
    assert cands and cands[0] == lang


def test_greeting_strips_name_and_keeps_rest():
    _, rest = detect_greeting("Namaste Tilda open maps")
    assert rest == "open maps"


def test_no_greeting_means_auto_detect():
    assert detect_greeting("open maps please")[0] is None
    res, log, lang = transcribe_with_greeting("x.wav", "open maps please", [Fake("a", "ok")])
    assert lang == "unknown"


def test_shared_greeting_tries_next_language():
    # "namaste" is shared; Hindi first. If every engine fails for hi-IN, try the next candidate.
    class OnlyNepali(Fake):
        def transcribe(self, wav, lang):
            if lang != "ne-IN":
                raise EngineError("no")
            return Result("ok", self.name)
    res, log, lang = transcribe_with_greeting("x.wav", "namaste tilda", [OnlyNepali("n", "ok")])
    assert lang == "ne-IN"


def test_server_demo_mode(monkeypatch, tmp_path):
    import subprocess, io
    monkeypatch.setenv("TILDA_FAKE", "1")
    wav = tmp_path / "t.webm"
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-f", "lavfi", "-i", "sine=frequency=440:duration=1", str(wav)], check=True)
    from tilda.server import app
    c = app.test_client()
    r = c.post("/transcribe", data={"audio": (io.BytesIO(wav.read_bytes()), "a.webm"), "lang": "te-IN"})
    j = r.get_json()
    assert r.status_code == 200 and j["engine"] == "demo-conformer" and j["language"] == "te-IN"
    assert j["log"][0][1].startswith("error")
    assert c.get("/").status_code == 200


def test_agent_actions():
    from tilda.agent import interpret
    assert interpret("Volume up")["action"] == "volume_up"
    assert interpret("awaz kam karo")["action"] == "volume_down"
    assert interpret("open YouTube")["action"] == "open_app"
    assert interpret("youtube kholo")["args"]["app"] == "youtube"
    assert interpret("search cheap flights to Pune")["args"]["query"] == "cheap flights to pune"
    assert interpret("blah blah")["action"] == "none"
    assert interpret("")["action"] == "none"


def test_agent_asks_before_spending_or_sending():
    from tilda.agent import interpret
    assert interpret("book a train to Pune")["needs_yes"] is True
    assert interpret("send message to Raj")["needs_yes"] is True
    assert interpret("open maps")["needs_yes"] is False


def test_agent_ignores_unsafe_llm_answer():
    from tilda.agent import interpret
    r = interpret("volume up", llm=lambda t: {"action": "delete_everything"})
    assert r["action"] == "volume_up"


def test_neighbour_greetings_are_beta():
    from tilda.greetings import BETA
    for said, lang in [("Ayubowan Tilda", "si-LK"), ("Mingalaba Tilda", "my-MM"),
                       ("Tashi Delek Tilda", "bo-CN"), ("Kuzuzangpo Tilda", "dz-BT")]:
        cands, _ = detect_greeting(said)
        assert cands and cands[0] == lang and lang in BETA


def test_followup_words_pick_language_and_keep_hindi_english_standby():
    from tilda.greetings import rank_by_followup
    cands, rest = detect_greeting("Namaskar Tilda mala pahije")
    ranked = rank_by_followup(cands, rest)
    assert ranked[0] == "mr-IN" and ranked[-2:] == ["hi-IN", "en-IN"]
    cands, rest = detect_greeting("Namaskaram Tilda enti ela")
    assert rank_by_followup(cands, rest)[0] == "te-IN"


def test_hints_reach_only_engines_that_accept_them():
    seen = {}

    class Hinted(Fake):
        accepts_hints = True

        def transcribe(self, wav, lang, hints=""):
            seen["hints"] = hints
            return Result("ok", self.name)

    plain = Fake("plain", "ok")
    res, _ = transcribe("x.wav", "hi-IN", [plain], hints="Gladson, Tilaya")
    assert res.text  # a plain engine still works when hints are given
    transcribe("x.wav", "hi-IN", [Hinted("h", "ok")], hints="Gladson, Tilaya")
    assert seen["hints"] == "Gladson, Tilaya"


def test_translate_checks_languages_and_calls_sarvam(monkeypatch):
    import pytest
    from tilda import translate as tr

    seen = {}

    class R:
        status_code = 200

        def json(self):
            return {"translated_text": "namaste"}

    def fake_post(url, headers, json, timeout):
        seen.update(json)
        return R()

    monkeypatch.setattr(tr._HTTP, "post", fake_post)
    assert tr.translate("hello", "en-IN", "hi-IN", api_key="k") == "namaste"
    assert seen["model"] == "sarvam-translate:v1"
    tr.translate("hello", "auto", "hi-IN", api_key="k")
    assert seen["model"] == "mayura:v1"
    with pytest.raises(tr.TranslateError):
        tr.translate("hello", "en-IN", "ps-AF", api_key="k")  # Pashto is not covered by Sarvam
    with pytest.raises(tr.TranslateError):
        tr.translate("hello", "en-IN", "hi-IN")  # no key


def test_new_wake_names_and_hellos():
    for said, expect in [("Hello Tilvi open maps", "en-IN"), ("Namaskaram Tilvi enti ela", "te-IN"),
                         ("Namaste Tilaya Tilvi kholo", "hi-IN"), ("Hello Telvi", "en-IN")]:
        cands, rest = detect_greeting(said)
        assert cands[0] == expect, said
        assert "tilvi" not in rest and "tilaya" not in rest and "telvi" not in rest, rest


def test_native_script_greeting():
    from tilda.greetings import detect_greeting
    c, rest = detect_greeting("नमस्ते टिलाया टिलाया टिलाया नमस्ते टिलाया")
    assert c and c[0] == "hi-IN"
    assert rest.startswith("टिलाया")
    c, _ = detect_greeting("నమస్కారం టిల్వి hello")
    assert c and "te-IN" in c
    c, _ = detect_greeting("Namaste, Tilvi!")
    assert c and c[0] == "hi-IN"


def test_duplicate_piece_not_reprocessed(monkeypatch):
    from tilda import server
    monkeypatch.setenv("TILDA_FAKE", "1")
    import tilda.server as srv
    c = srv.app.test_client()
    monkeypatch.setattr(server, "to_wav", lambda raw: __import__("tempfile").NamedTemporaryFile(delete=False).name)
    import io
    r1 = c.post("/transcribe", data={"audio": (io.BytesIO(b"x"), "a.wav"), "piece": "p1", "lang": "hi-IN"}).get_json()
    key = [k for k in server._DONE if k.endswith("|p1")][0]
    server._DONE[key]["text"] = "cached"
    r2 = c.post("/transcribe", data={"audio": (io.BytesIO(b"x"), "a.wav"), "piece": "p1", "lang": "hi-IN"}).get_json()
    assert r1["engine"] and r2["text"] == "cached"


def test_rate_limit(monkeypatch):
    from tilda import server
    monkeypatch.setenv("TILDA_RATE_PER_MIN", "2")
    server._HITS.clear()
    import tilda.server as srv
    c = srv.app.test_client()
    codes = [c.post("/act", json={"text": "hi"}).status_code for _ in range(4)]
    assert codes[:2] == [200, 200] and codes[-1] == 429


def test_talk_reply_and_speak(monkeypatch):
    from tilda import talk

    class R:
        def __init__(self, code, data): self.status_code, self._d, self.text = code, data, str(data)
        def json(self): return self._d

    calls = []

    def fake_post(url, **kw):
        calls.append(url)
        if "chat" in url:
            return R(200, {"choices": [{"message": {"content": "<think>hm</think>**Namaste!** Kaise ho?"}}]})
        return R(200, {"audios": ["QUJD", "REVG"]})

    monkeypatch.setattr(talk.requests, "post", fake_post)
    monkeypatch.setenv("SARVAM_API_KEY", "k")
    _sarvam_granted(monkeypatch)
    assert talk.reply([{"role": "user", "content": "hi"}], "hi-IN") == "Namaste! Kaise ho?"
    assert talk.speak("hello", "od-IN") == "QUJDREVG"


def test_talk_falls_back_to_second_model(monkeypatch):
    from tilda import talk

    class R:
        def __init__(self, code, data=None): self.status_code, self._d, self.text = code, data or {}, "x"
        def json(self): return self._d

    seq = iter([R(404), R(200, {"choices": [{"message": {"content": "ok"}}]})])
    monkeypatch.setattr(talk.requests, "post", lambda *a, **k: next(seq))
    monkeypatch.setenv("SARVAM_API_KEY", "k")
    _sarvam_granted(monkeypatch)
    assert talk.reply([{"role": "user", "content": "hi"}], "en-IN") == "ok"


def test_talk_turns_reasoning_off_and_uses_female_voice(monkeypatch):
    from tilda import talk
    seen = []

    class R:
        status_code = 200
        text = "x"
        def __init__(self, d): self._d = d
        def json(self): return self._d

    def fake_post(url, **kw):
        seen.append(kw["json"])
        return R({"choices": [{"message": {"content": "ok"}}]} if "chat" in url else {"audios": ["QQ=="]})

    monkeypatch.setattr(talk.requests, "post", fake_post)
    monkeypatch.setenv("SARVAM_API_KEY", "k")
    _sarvam_granted(monkeypatch)
    talk.reply([{"role": "user", "content": "hi"}], "hi-IN")
    talk.speak("hi", "hi-IN")
    assert seen[0]["reasoning_effort"] is None
    assert seen[1]["speaker"] == "priya"


def test_talk_stream_speaks_sentence_by_sentence(monkeypatch):
    from tilda import talk

    class R:
        status_code = 200
        text = ""
        def iter_lines(self, decode_unicode=True):
            for w in ["Hello there my friend. ", "How are you today? ", "Fine."]:
                yield 'data: {"choices":[{"delta":{"content":"%s"}}]}' % w
            yield "data: [DONE]"

    monkeypatch.setattr(talk.requests, "post", lambda *a, **k: R())
    monkeypatch.setattr(talk, "speak", lambda t, l, speaker=None, api_key=None: "QQ==")
    monkeypatch.setenv("SARVAM_API_KEY", "k")
    _sarvam_granted(monkeypatch)
    got = list(talk.stream_turn([{"role": "user", "content": "hi"}], "en-IN"))
    assert [g["text"] for g in got] == ["Hello there my friend.", "How are you today? Fine."] or len(got) >= 2
    assert all(g["audio"] == "QQ==" for g in got)


def test_talk_stream_makes_voices_in_parallel_and_keeps_order(monkeypatch):
    import time
    from tilda import talk

    class R:
        status_code = 200
        text = ""
        def iter_lines(self, decode_unicode=True):
            for w in ["First sentence is here. ", "Second sentence is here. ", "Third sentence is here. ", "Fourth one."]:
                yield 'data: {"choices":[{"delta":{"content":"%s"}}]}' % w
            yield "data: [DONE]"

    def slow(t, l, speaker=None, api_key=None):
        time.sleep(0.4)
        return "AUD:" + t.split()[0]

    monkeypatch.setattr(talk.requests, "post", lambda *a, **k: R())
    monkeypatch.setattr(talk, "speak", slow)
    monkeypatch.setenv("SARVAM_API_KEY", "k")
    _sarvam_granted(monkeypatch)
    t0 = time.time()
    got = list(talk.stream_turn([{"role": "user", "content": "hi"}], "en-IN"))
    took = time.time() - t0
    assert [g["audio"] for g in got] == ["AUD:First", "AUD:Second", "AUD:Third", "AUD:Fourth"]
    assert took < 1.1  # one after another would take 1.6 s


def test_well_known_facts_skip_the_web(monkeypatch):
    def boom(*a, **k):
        raise AssertionError("web used")
    monkeypatch.setattr(tools, "web_answer", boom)
    for q in ["What is the capital of Odisha?", "What is the full form of ISRO?", "Who invented the telephone?",
              "How many days are there in a leap year?", "What is the boiling point of water?", "ओडिशा की राजधानी क्या है?"]:
        assert tools.context_for([{"role": "user", "content": q}])["intent"] is None, q


def test_changing_facts_still_use_the_web(monkeypatch):
    monkeypatch.setattr(tools, "web_answer", lambda *a, **k: "ANSWER")
    for q in ["Who is the current Chief Minister of Maharashtra?", "What is the capital of India's richest state today?",
              "Latest news about ISRO", "Who is the CEO of Google now?"]:
        assert tools.context_for([{"role": "user", "content": q}])["intent"] == "live", q


def test_health_wakes_server():
    from tilda import server
    import tilda.server as srv
    c = srv.app.test_client()
    r = c.get("/health")
    assert r.status_code == 200 and r.data == b"ok"


def test_dashboard_needs_the_admin_key(monkeypatch):
    import tilda.server as srv
    c = srv.app.test_client()
    monkeypatch.setenv("ADMIN_KEY", "secret123")
    assert c.get("/dash").status_code == 403
    assert c.get("/dash?key=wrong").status_code == 403
    r = c.get("/dash?key=secret123")
    assert r.status_code == 200 and b"people today" in r.data


def test_dashboard_is_forbidden_when_no_admin_key_is_set(monkeypatch):
    import tilda.server as srv
    c = srv.app.test_client()
    monkeypatch.delenv("ADMIN_KEY", raising=False)
    assert c.get("/dash?key=anything").status_code == 403


def test_free_tier_daily_cap_and_pro_exemption(monkeypatch):
    import tilda.server as srv
    c = srv.app.test_client()
    monkeypatch.setenv("TILDA_FREE_DAILY_CAP", "2")
    headers = {"X-Tilda-Device": "cap-test-device-1"}
    codes = [c.post("/act", json={"text": "hi"}, headers=headers).status_code for _ in range(3)]
    assert codes[:2] == [200, 200] and codes[2] == 429

    srv.mark_pro("pro-test-device-1", "monthly")
    pro_headers = {"X-Tilda-Device": "pro-test-device-1"}
    codes = [c.post("/act", json={"text": "hi"}, headers=pro_headers).status_code for _ in range(4)]
    assert codes == [200, 200, 200, 200]


def test_groq_engine_is_second_in_chain_and_needs_key(monkeypatch):
    from tilda.engines import default_chain, GroqEngine, EngineError
    chain = default_chain()
    assert chain[1].name == "groq-whisper"
    monkeypatch.delenv("GROQ_API_KEY", raising=False)
    with pytest.raises(EngineError):
        GroqEngine().transcribe("x.wav", "hi-IN")


def test_chat_falls_back_to_groq(monkeypatch):
    from tilda import talk

    class R:
        def __init__(self, code, body):
            self.status_code, self._b, self.text = code, body, "x"

        def json(self):
            return self._b

    def fake_post(url, **kw):
        if "sarvam" in url:
            return R(402, {})
        return R(200, {"choices": [{"message": {"content": "Namaste, I can help."}}]})

    monkeypatch.setenv("SARVAM_API_KEY", "k")
    _sarvam_granted(monkeypatch)
    monkeypatch.setenv("GROQ_API_KEY", "g")
    monkeypatch.setattr(talk.requests, "post", fake_post)
    assert "help" in talk.reply([{"role": "user", "content": "hi"}], "en-IN")


def test_translate_falls_back_to_groq(monkeypatch):
    from tilda import translate as tr

    class R:
        def __init__(self, code, body):
            self.status_code, self._b = code, body

        def json(self):
            return self._b

    def fake_post(url, **kw):
        if "sarvam" in url:
            return R(402, {})
        return R(200, {"choices": [{"message": {"content": "नमस्ते"}}]})

    monkeypatch.setenv("SARVAM_API_KEY", "k")
    _sarvam_granted(monkeypatch)
    monkeypatch.setenv("GROQ_API_KEY", "g")
    monkeypatch.setattr(tr._HTTP, "post", fake_post)
    monkeypatch.setattr(tr.requests, "post", fake_post)
    assert tr.translate("hello", "en-IN", "hi-IN") == "नमस्ते"


# ---- live facts, sums, feedback, letters in another script ----

def test_sums_are_exact():
    from tilda import tools
    lines, total = tools.total_of([{"name": "biscuits", "qty": 50, "price": 10}, {"name": "shampoo", "qty": 5, "price": 35}])
    assert total == "675" and lines[0] == "biscuits: 50 at 10 is 500"
    assert tools.total_of([{"name": "tea", "qty": 3, "price": 12.5}])[1] == "37.5"
    assert tools.total_of([{"name": "x", "qty": "1,000", "price": 2}])[1] == "2000"


def test_calc_context_uses_code_not_the_model(monkeypatch):
    from tilda import tools
    monkeypatch.setattr(tools, "llm_json", lambda s, u: {"items": [{"name": "biscuits", "qty": 50, "price": 10}, {"name": "shampoo", "qty": 5, "price": 35}]})
    got = tools.context_for([{"role": "user", "content": "I sold 50 biscuits at 10 rupees and 5 shampoo at 35, what is the total"}])
    assert got["intent"] == "calc" and "TOTAL = 675" in got["extra"]


def test_weather_context(monkeypatch):
    from tilda import tools

    class R:
        status_code = 200

        def json(self):
            return {"current": {"temperature_2m": 27.4, "apparent_temperature": 30, "relative_humidity_2m": 70, "weather_code": 2, "wind_speed_10m": 11}}

    monkeypatch.setattr(tools.requests, "get", lambda *a, **k: R())
    got = tools.context_for([{"role": "user", "content": "what is the weather"}], 19.07, 72.87)
    assert got["intent"] == "weather" and "27 degrees" in got["extra"] and "partly cloudy" in got["extra"]
    nogps = tools.context_for([{"role": "user", "content": "what is the weather"}])
    assert "not shared" in nogps["extra"]


def test_distance_context(monkeypatch):
    from tilda import tools
    monkeypatch.setattr(tools, "llm_json", lambda s, u: {"place": "Gateway of India, Mumbai"})

    class G:
        status_code = 200

        def __init__(self, data):
            self.data = data

        def json(self):
            return self.data

    def fake_get(url, **k):
        if "nominatim" in url:
            return G([{"lat": "18.92", "lon": "72.83", "display_name": "Gateway of India, Mumbai"}])
        return G({"routes": [{"distance": 8400, "duration": 1500}]})

    monkeypatch.setattr(tools.requests, "get", fake_get)
    got = tools.context_for([{"role": "user", "content": "how far is Gateway of India"}], 19.1, 72.9)
    assert got["intent"] == "distance" and "8.4 km" in got["extra"] and "25 minutes" in got["extra"]


def test_failed_lookup_never_guesses(monkeypatch):
    from tilda import tools

    def boom(*a, **k):
        raise tools.requests.RequestException("down")

    monkeypatch.setattr(tools.requests, "get", boom)
    got = tools.context_for([{"role": "user", "content": "what is the weather"}], 1, 2)
    assert got["intent"] == "failed" and "Do not guess" in got["extra"]


def test_feedback_is_kept_and_complaint_detected(tmp_path, monkeypatch):
    from tilda import server, tools
    monkeypatch.setenv("FEEDBACK_LOG", str(tmp_path / "f.jsonl"))
    got = tools.context_for([{"role": "user", "content": "I have a complaint about the app"}])
    assert got["intent"] == "complaint" and "never promise" in got["extra"]
    import tilda.server as srv
    c = srv.app.test_client()
    r = c.post("/feedback", json={"kind": "suggestion", "text": "add Odia notes", "lang": "od-IN"})
    assert r.get_json()["saved"] is True
    assert "add Odia notes" in (tmp_path / "f.jsonl").read_text()
    assert c.post("/feedback", json={"kind": "complaint", "text": ""}).status_code == 400


def test_talk_route_sends_intent_and_extra(monkeypatch):
    from tilda import server
    seen = {}
    monkeypatch.setattr(server.tools, "context_for", lambda m, lat, lon: {"intent": "weather", "extra": f"LIVE DATA {lat} {lon}"})

    def fake_stream(msgs, lang, api_key=None, extra="", voice=True):
        seen["extra"] = extra
        seen["voice"] = voice
        yield {"text": "It is warm."}

    monkeypatch.setattr(server, "talk_stream", fake_stream)
    r = server.app.test_client().post("/talk", json={"messages": [{"role": "user", "content": "weather"}], "lang": "en-IN", "lat": 19.1, "lon": 72.9, "voice": False})
    lines = [json.loads(x) for x in r.get_data(as_text=True).splitlines()]
    assert seen["voice"] is False
    assert lines[0] == {"intent": "weather"} and lines[1]["text"] == "It is warm." and seen["extra"] == "LIVE DATA 19.1 72.9"


def test_translit_falls_back_to_groq(monkeypatch):
    from tilda import translate

    class Down:
        status_code = 402
        text = "no credits"

        def json(self):
            return {}

    class Ok:
        status_code = 200

        def json(self):
            return {"choices": [{"message": {"content": "आज वी विल सी"}}]}

    monkeypatch.setenv("SARVAM_API_KEY", "k")
    _sarvam_granted(monkeypatch)
    monkeypatch.setenv("GROQ_API_KEY", "g")
    monkeypatch.setattr(translate.requests, "post", lambda url, **k: Down() if "sarvam" in url else Ok())
    assert translate.transliterate("today we see", "en-IN", "hi-IN") == "आज वी विल सी"


def test_system_prompt_carries_live_data_and_time():
    from tilda import talk
    p = talk.system_prompt("hi-IN", "LIVE DATA: 27 degrees")
    assert "LIVE DATA: 27 degrees" in p and "IST" in p and "never invent" in p


def test_summary_route(monkeypatch):
    from tilda import server
    monkeypatch.setattr(server.tools, "summarize", lambda t, n: f"Notes in {n}\n- point")
    import tilda.server as srv
    c = srv.app.test_client()
    assert c.post("/summary", json={"text": "short"}).status_code == 400
    r = c.post("/summary", json={"text": "a long class about photosynthesis in plants " * 3, "lang": "hi-IN"})
    assert r.get_json()["text"].startswith("Notes in Hindi")


def test_feedback_goes_to_telegram_when_set(tmp_path, monkeypatch):
    from tilda import tools
    sent = {}

    class R:
        status_code = 200

    monkeypatch.setenv("FEEDBACK_LOG", str(tmp_path / "f.jsonl"))
    monkeypatch.setenv("TELEGRAM_BOT_TOKEN", "t")
    monkeypatch.setenv("TELEGRAM_CHAT_ID", "42")
    monkeypatch.setattr(tools.requests, "post", lambda url, **k: sent.update(url=url, body=k["json"]) or R())
    out = tools.save_feedback("complaint", "too slow", "hi-IN")
    assert out["telegram"] is True and sent["body"]["chat_id"] == "42" and "too slow" in sent["body"]["text"]


def test_tts_asks_for_small_audio_then_falls_back(monkeypatch):
    from tilda import talk
    calls = []

    class R:
        def __init__(self, code):
            self.status_code = code
            self.text = "bad"

        def json(self):
            return {"audios": ["QUJD"]}

    def fake_post(url, **k):
        calls.append(k["json"])
        return R(422 if "output_audio_codec" in k["json"] else 200)

    monkeypatch.setenv("SARVAM_API_KEY", "k")
    _sarvam_granted(monkeypatch)
    monkeypatch.setattr(talk.requests, "post", fake_post)
    assert talk.speak("hello", "en-IN") == "QUJD"
    assert calls[0]["output_audio_codec"] == "mp3" and "output_audio_codec" not in calls[1]


def test_speak_route_pans_for_earbuds(monkeypatch):
    import tilda.server as srv
    monkeypatch.delenv("TILDA_FAKE", raising=False)
    monkeypatch.setattr(srv, "talk_speak", lambda t, l: "QUJD")
    seen = {}
    monkeypatch.setattr(srv, "pan_audio", lambda a, side: seen.setdefault("side", side) and "UEFO")
    c = srv.app.test_client()
    r = c.post("/speak", json={"text": "hi", "lang": "hi-IN", "pan": "l"})
    assert r.get_json()["audio"] == "UEFO" and seen["side"] == "l"
    r = c.post("/speak", json={"text": "hi", "lang": "hi-IN"})
    assert r.get_json()["audio"] == "QUJD"


def test_camera_phrases_open_the_camera():
    for say in ["Hey Tilda, read this", "please scan this", "open the camera", "what does this say", "यह पढ़ो"]:
        assert tools.context_for([{"role": "user", "content": say}])["intent"] == "camera", say
    assert tools.context_for([{"role": "user", "content": "what is the weather"}], 1, 2)["intent"] != "camera"


def test_read_route_demo_and_missing_photo(monkeypatch):
    import tilda.server as srv
    c = srv.app.test_client()
    assert c.post("/read", json={"image": "x"}).status_code == 400
    monkeypatch.setenv("TILDA_FAKE", "1")
    r = c.post("/read", json={"image": "A" * 200, "lang": "hi-IN"}).get_json()
    assert r["text"] and r["original"]


def test_read_image_needs_key_and_parses_answer(monkeypatch):
    monkeypatch.delenv("GROQ_API_KEY", raising=False)
    try:
        tools.read_image("QUJD", "Hindi")
        assert False
    except tools.ToolError as e:
        assert "key not set" in str(e)
    monkeypatch.setenv("GROQ_API_KEY", "k")

    class R:
        status_code = 200
        def json(self):
            return {"choices": [{"message": {"content": '{"original": "Exit", "translation": "बाहर निकलें"}'}}]}
    monkeypatch.setattr(tools.requests, "post", lambda *a, **k: R())
    monkeypatch.setattr(tools, "_faithful", lambda *a: "")
    from tilda import translate as _tr
    monkeypatch.setattr(_tr, "groq_translate", lambda *a, **k: "बाहर निकलें")  # backup when the paragraph translation fails
    assert tools.read_image("QUJD", "Hindi", "hi-IN") == {"original": "Exit", "text": "बाहर निकलें", "facts": ""}


def test_clean_tail_drops_invented_hello_only_after_a_full_sentence():
    long = "Active gives you a huge boost on dating apps, at least where your initial success is concerned."
    assert tools.clean_tail(long + " Hello") == long
    assert tools.clean_tail("Thank you for the help with the shop total of today.") != ""
    assert tools.clean_tail("hello") == "hello"
    assert tools.clean_tail("I said hello") == "I said hello"
    assert tools.clean_tail("सक्रिय रहने से आपको बहुत बढ़ावा मिलता है और सफलता मिलती है। नमस्ते").endswith("मिलती है।")


def test_live_questions_get_web_answer(monkeypatch):
    monkeypatch.setattr(tools, "web_answer", lambda q, n="English", where="", cc="": "Petrol is about 100 rupees a litre in Bhubaneswar today.")
    out = tools.context_for([{"role": "user", "content": "what is the petrol price today"}])
    assert out["intent"] == "live" and "Petrol" in out["extra"]


def test_web_answer_needs_key(monkeypatch):
    monkeypatch.delenv("GROQ_API_KEY", raising=False)
    with pytest.raises(tools.ToolError):
        tools.web_answer("news today")


# ---- Groq retired its old models in 2026: current models, fallbacks, long text ----

class _GR:
    def __init__(self, code, text="ok"):
        self.status_code, self._t = code, text

    def json(self):
        return {"choices": [{"message": {"content": self._t}}]}


def test_groq_uses_current_models_and_skips_a_retired_one(monkeypatch):
    from tilda import groq
    monkeypatch.setenv("GROQ_API_KEY", "g")
    seen = []

    def fake(url, **kw):
        seen.append(kw["json"]["model"])
        return _GR(404) if kw["json"]["model"] == "openai/gpt-oss-120b" else _GR(200, "hello")
    monkeypatch.setattr(groq.requests, "post", fake)
    assert groq.chat([{"role": "user", "content": "hi"}]) == "hello"
    assert seen == ["openai/gpt-oss-120b", "openai/gpt-oss-20b"]
    assert not any("llama" in m for m in seen)


def test_groq_waits_once_on_429_then_answers(monkeypatch):
    from tilda import groq
    monkeypatch.setenv("GROQ_API_KEY", "g")
    monkeypatch.setattr(groq.time, "sleep", lambda s: None)
    calls = []

    class Busy(_GR):
        headers = {"retry-after": "1"}

    def fake(url, **kw):
        calls.append(kw["json"]["model"])
        return Busy(429) if len(calls) == 1 else _GR(200, "done")
    monkeypatch.setattr(groq.requests, "post", fake)
    assert groq.chat([{"role": "user", "content": "hi"}]) == "done"
    assert calls == ["openai/gpt-oss-120b", "openai/gpt-oss-120b"]


def test_groq_gives_one_typed_error_on_timeout(monkeypatch):
    from tilda import groq
    monkeypatch.setenv("GROQ_API_KEY", "g")

    def boom(url, **kw):
        raise groq.requests.Timeout("slow")
    monkeypatch.setattr(groq.requests, "post", boom)
    with pytest.raises(groq.GroqError):
        groq.chat([{"role": "user", "content": "hi"}])


def test_groq_retries_without_reasoning_switch_on_400(monkeypatch):
    from tilda import groq
    monkeypatch.setenv("GROQ_API_KEY", "g")
    bodies = []

    def fake(url, **kw):
        bodies.append(kw["json"])
        return _GR(400) if "reasoning_effort" in kw["json"] else _GR(200, "fine")
    monkeypatch.setattr(groq.requests, "post", fake)
    assert groq.chat([{"role": "user", "content": "hi"}]) == "fine"
    assert "reasoning_effort" not in bodies[-1]


def test_photo_reading_calls_a_vision_model_that_still_exists(monkeypatch):
    monkeypatch.setenv("GROQ_API_KEY", "k")
    seen = []

    def fake(url, **kw):
        seen.append(kw["json"])
        return _GR(200, '{"original": "Take one", "translation": "एक लें"}')
    monkeypatch.setattr(tools.requests, "post", fake)
    monkeypatch.setattr(tools, "_faithful", lambda *a: "")
    from tilda import translate as _tr
    monkeypatch.setattr(_tr, "groq_translate", lambda *a, **k: "एक लें")
    assert tools.read_image("QUJD", "Hindi", "hi-IN")["text"] == "एक लें"
    assert seen[0]["model"] == "qwen/qwen3.8-27b"
    assert seen[0]["messages"][0]["content"][1]["type"] == "image_url"


def test_web_answer_uses_browser_search_on_gpt_oss(monkeypatch):
    monkeypatch.setenv("GROQ_API_KEY", "k")
    seen = []

    def fake(url, **kw):
        seen.append(kw["json"])
        return _GR(200, "Petrol is 100 rupees.")
    monkeypatch.setattr(tools.requests, "post", fake)
    assert "Petrol" in tools.web_answer("petrol price today")
    assert seen[0]["model"].startswith("openai/gpt-oss") and seen[0]["tools"] == [{"type": "browser_search"}]


def test_long_translation_is_sent_in_pieces_not_cut_at_1000(monkeypatch):
    from tilda import translate as tr
    monkeypatch.setenv("SARVAM_API_KEY", "k")
    _sarvam_granted(monkeypatch)
    sent = []

    class R:
        status_code = 200
        def __init__(self, t): self.t = t
        def json(self): return {"translated_text": "T:" + self.t[:8]}

    def fake(url, **kw):
        sent.append(kw["json"]["input"])
        return R(kw["json"]["input"])
    monkeypatch.setattr(tr._HTTP, "post", fake)
    text = " ".join(f"Sentence number {i} is here." for i in range(120))
    out = tr.translate(text, "en-IN", "hi-IN")
    assert len(sent) >= 3 and all(len(s) <= 900 for s in sent)
    assert "".join(sorted(sent, key=text.index)).replace(" ", "") == text.replace(" ", "")  # pieces are sent together, so their order varies
    assert out.count("T:") == len(sent)


def test_sarvam_timeout_falls_to_groq_for_translate_and_chat(monkeypatch):
    from tilda import talk, translate as tr
    monkeypatch.setenv("SARVAM_API_KEY", "k")
    _sarvam_granted(monkeypatch)
    monkeypatch.setenv("GROQ_API_KEY", "g")

    def fake(url, **kw):
        if "sarvam" in url:
            raise tr.requests.Timeout("slow")
        return _GR(200, "backup answer")
    monkeypatch.setattr(tr._HTTP, "post", fake)
    monkeypatch.setattr(tr.requests, "post", fake)
    assert tr.translate("hello", "en-IN", "hi-IN") == "backup answer"
    assert talk.reply([{"role": "user", "content": "hi"}], "en-IN") == "backup answer"


def test_long_summary_keeps_the_beginning(monkeypatch):
    monkeypatch.setenv("GROQ_API_KEY", "g")
    seen = []

    def fake(url, **kw):
        seen.append(kw["json"]["messages"][-1]["content"])
        return _GR(200, "- point")
    monkeypatch.setattr(tools.requests, "post", fake)
    text = "FIRSTWORD " + ("filler sentence here. " * 2500) + " LASTWORD"
    tools.summarize(text, "English")
    assert len(seen) >= 4  # parts plus the final pass
    assert any("FIRSTWORD" in s for s in seen)


def test_cached_piece_is_not_shared_between_phones(monkeypatch):
    from tilda import server
    import io, tempfile
    monkeypatch.setenv("TILDA_FAKE", "1")
    monkeypatch.setattr(server, "to_wav", lambda raw: tempfile.NamedTemporaryFile(delete=False).name)
    server._DONE.clear()
    import tilda.server as srv
    c = srv.app.test_client()
    a = c.post("/transcribe", data={"audio": (io.BytesIO(b"x"), "a.wav"), "piece": "p9", "lang": "hi-IN"},
               headers={"X-Forwarded-For": "1.1.1.1"}).get_json()
    key = [k for k in server._DONE if k.endswith("|p9")][0]
    server._DONE[key]["text"] = "phone one only"
    b = c.post("/transcribe", data={"audio": (io.BytesIO(b"x"), "a.wav"), "piece": "p9", "lang": "hi-IN"},
               headers={"X-Forwarded-For": "2.2.2.2"}).get_json()
    assert a["engine"] and b["text"] != "phone one only"


def test_detected_language_is_reported(monkeypatch):
    from tilda import server
    from tilda.engines import Result
    import io, tempfile
    monkeypatch.setattr(server, "to_wav", lambda raw: tempfile.NamedTemporaryFile(delete=False).name)
    monkeypatch.setattr(server, "chains", lambda sarvam_ok=True: ([], []))
    monkeypatch.setattr(server, "transcribe", lambda wav, lang, chain, timeout=8, hints="": (Result("namaste", "x", language="hi-IN"), []))
    import tilda.server as srv
    c = srv.app.test_client()
    r = c.post("/transcribe", data={"audio": (io.BytesIO(b"x"), "a.wav"), "lang": "unknown"}).get_json()
    assert r["language"] == "hi-IN"


def test_bad_requests_get_clean_errors_not_crashes():
    from tilda import server
    import tilda.server as srv
    c = srv.app.test_client()
    assert c.post("/translate", data="[1,2]", content_type="application/json").status_code in (200, 502)
    assert c.post("/chat", data="[1,2]", content_type="application/json").status_code in (200, 502)
    assert c.post("/transcribe", data={"lang": "hi-IN"}).status_code == 400
    assert c.post("/read", data="not json", content_type="application/json").status_code == 400


def test_upload_size_limit(monkeypatch):
    from tilda import server
    import io
    server.app.config["MAX_CONTENT_LENGTH"] = 1000
    try:
        r = server.app.test_client().post("/transcribe", data={"audio": (io.BytesIO(b"x" * 5000), "a.wav")})
        assert r.status_code == 413 and "too big" in r.get_json()["error"]
    finally:
        server.app.config["MAX_CONTENT_LENGTH"] = 25 * 1024 * 1024


def test_rotating_fake_addresses_hit_the_global_limit(monkeypatch):
    from tilda import server
    monkeypatch.setenv("TILDA_GLOBAL_PER_MIN", "3")
    monkeypatch.setenv("TILDA_RATE_PER_MIN", "100")
    server._HITS.clear(); server._ALL.clear()
    import tilda.server as srv
    c = srv.app.test_client()
    codes = [c.post("/act", json={"text": "hi"}, headers={"X-Forwarded-For": f"9.9.9.{i}"}).status_code for i in range(5)]
    assert codes[:3] == [200] * 3 and codes[3] == 429
    server._ALL.clear()


def test_nearby_question_uses_web_with_location(monkeypatch):
    seen = {}
    def fake(q, n="English", where="", cc=""):
        seen["q"], seen["where"] = q, where
        return "Nearest hospital: City Care, 1 km."
    monkeypatch.setattr(tools, "web_answer", fake)
    monkeypatch.setattr(tools, "geo_info", lambda a, b: ("Mira Road, Thane", "in"))
    out = tools.context_for([{"role": "user", "content": "which is the closest hospital"}], 19.28, 72.87)
    assert out["intent"] == "live" and "City Care" in out["extra"]
    assert "19.2800" in seen["where"] and "Mira Road" in seen["where"]


def test_short_follow_up_keeps_the_earlier_question(monkeypatch):
    seen = {}
    monkeypatch.setattr(tools, "web_answer", lambda q, n="English", where="", cc="": seen.setdefault("q", q) or "ok")
    tools.context_for([{"role": "user", "content": "which is the closest hospital"},
                       {"role": "assistant", "content": "Which area are you in?"},
                       {"role": "user", "content": "I am at Mira Road near the station"}])
    assert "closest hospital" in seen["q"] and "Mira Road" in seen["q"]


def test_without_location_it_asks_the_area(monkeypatch):
    monkeypatch.setattr(tools, "web_answer", lambda q, n="English", where="", cc="": "Some answer")
    out = tools.context_for([{"role": "user", "content": "nearest pharmacy open now"}])
    assert "which area" in out["extra"]


def test_plain_chat_is_not_searched(monkeypatch):
    def boom(*a, **k):
        raise AssertionError("should not search")
    monkeypatch.setattr(tools, "web_answer", boom)
    assert tools.context_for([{"role": "user", "content": "thank you so much"}])["intent"] is None


def test_clean_label_removes_loops_and_empty_paragraphs():
    t = "Maggi\n\n*No Added\n*No Added\n*No Added\n\n\n\n*No Added\n\nSalt 6.5g"
    assert tools.clean_label(t) == "Maggi\n\n*No Added\n\nSalt 6.5g"


def test_label_facts_only_when_ingredients_are_present():
    assert tools.label_facts("Maggi 2-Minute Noodles masala taste") == ""
    assert "not listed" in tools.label_facts("Ingredients: wheat flour, salt")
    assert "listed in the ingredients" in tools.label_facts("Ingredients: wheat flour, palm oil, salt")


def test_faithful_translation_keeps_paragraphs(monkeypatch):
    import tilda.translate as tr
    monkeypatch.setattr(tr, "translate", lambda t, s, g, k=None: "T:" + t)
    assert tools._faithful("100% Vegetarian\n\nSalt 6.5g", "hi-IN", "Hindi") == "T:100% Vegetarian\n\nT:Salt 6.5g"


def test_faithful_uses_exact_model_for_latin_labels(monkeypatch):
    import tilda.translate as tr
    seen = []
    monkeypatch.setattr(tr, "translate", lambda t, s, g, k=None: seen.append(s) or "T")
    tools._faithful("PARLE-G Biscuits MRP Rs. 10\n\nसामग्री: गेहूँ का आटा", "ta-IN", "Tamil")
    assert seen == ["en-IN", "auto"]


def test_ask_route_demo_and_input_check(monkeypatch):
    monkeypatch.setenv("TILDA_FAKE", "1")
    import tilda.server as srv
    c = srv.app.test_client()
    assert c.post("/ask", json={"question": "", "lang": "en-IN"}).status_code == 400
    assert "Rs" in c.post("/ask", json={"question": "what is the price", "label": "Maggi"}).get_json()["text"]


def test_product_answer_forbids_harm_opinions(monkeypatch):
    monkeypatch.setenv("GROQ_API_KEY", "k")
    seen = []
    monkeypatch.setattr(tools.groq, "chat", lambda msgs, *a, **k: seen.append(msgs[0]["content"]) or "ok")
    assert tools.product_answer("price?", "Maggi", "Hindi") == "ok"
    assert "Never say" in seen[0] and "Maggi" in seen[0]


def test_relabel_route(monkeypatch):
    import tilda.server as srv
    c = srv.app.test_client()
    assert c.post("/relabel", json={"original": "", "lang": "hi-IN"}).status_code == 400
    monkeypatch.setenv("TILDA_FAKE", "1")
    assert c.post("/relabel", json={"original": "Salt", "lang": "hi-IN"}).get_json()["text"].endswith("Salt")
    monkeypatch.delenv("TILDA_FAKE")
    monkeypatch.setattr(tools, "_faithful", lambda *a: "नमक\n\nचीनी")
    assert c.post("/relabel", json={"original": "Salt\n\nSugar", "lang": "hi-IN"}).get_json()["text"] == "नमक\n\nचीनी"


def test_calorie_question_goes_to_the_web_not_the_calculator(monkeypatch):
    monkeypatch.setattr(tools, "web_answer", lambda q, lang_name="English", where="", cc="": "about 286 kcal")
    out = tools.context_for([{"role": "user", "content": "May I know how much Kingfisher Strong beer contains the calorie?"}])
    assert out["intent"] == "live" and "286" in out["extra"]


def test_sum_still_goes_to_the_calculator():
    assert tools._is_sum("I sold 12 and 15 of it, how much in total")
    assert not tools._is_sum("how much is the calorie in this")


def test_distance_reads_the_place_when_the_model_is_down(monkeypatch):
    def down(*a, **k):
        raise tools.ToolError("down")
    seen = {}
    monkeypatch.setattr(tools, "llm_json", down)
    monkeypatch.setattr(tools, "geocode", lambda p: (seen.setdefault("p", p) and 18.93, 72.83, "Churchgate"))

    class R:
        status_code = 200
        def json(self): return {"routes": [{"distance": 2300, "duration": 180}]}
    monkeypatch.setattr(tools.requests, "get", lambda *a, **k: R())
    assert "2.3 km" in tools.distance(18.94, 72.83, "Okay, how far is Churchgate from here?")[0]
    assert seen["p"] == "Churchgate"


@pytest.mark.parametrize("q", [
    "is Maggi healthy", "is Red Bull good for me", "is Dettol safe for kids", "calories in biryani",
    "can I drink coconut water every day", "is palm oil used in Parle-G", "is this vegetarian", "is it safe to eat curd at night",
    "how many calories in a Coke", "how much sugar is in Pepsi", "what is the MRP of Dairy Milk", "what are the side effects of paracetamol",
])
def test_everyday_product_and_health_questions_reach_the_web(monkeypatch, q):
    monkeypatch.setattr(tools, "web_answer", lambda qq, lang_name="English", where="", cc="": "WEB")
    assert tools.context_for([{"role": "user", "content": q}], 18.9, 72.8)["intent"] == "live"


@pytest.mark.parametrize("q", ["tell me a joke", "hello", "thank you", "what time is it", "good morning Tilda", "translate good morning to Hindi"])
def test_chit_chat_does_not_cost_a_web_search(monkeypatch, q):
    monkeypatch.setattr(tools, "web_answer", lambda *a, **k: pytest.fail("searched the web for chit-chat"))
    assert tools.context_for([{"role": "user", "content": q}])["intent"] is None


def test_prices_are_asked_for_in_rupees(monkeypatch):
    seen = []
    monkeypatch.setenv("GROQ_API_KEY", "x")
    monkeypatch.setattr(tools.groq, "chat", lambda msgs, *a, **k: seen.append(msgs[0]["content"]) or "ok")
    tools.web_answer("what is the price of Amul milk")
    tools.product_answer("current price?", "AMUL MILK", "English")
    assert len(seen) == 2 and all("rupees" in s and "Never give dollars" in s for s in seen)


def test_distance_answer_has_transit_no_weather_and_names_traffic(monkeypatch):
    monkeypatch.setattr(tools, "distance", lambda a, b, t: ("Road distance: about 47 km, around 85 minutes by car with no traffic.", "Churchgate"))
    monkeypatch.setattr(tools, "geo_info", lambda a, b: ("Vasai, Palghar", "in"))
    seen = {}
    def fake(q, n="English", where="", cc=""):
        seen["q"], seen["cc"] = q, cc
        return "The fast local from Vasai Road to Churchgate takes about 70 minutes, scheduled."
    monkeypatch.setattr(tools, "web_answer", fake)
    out = tools.context_for([{"role": "user", "content": "how far is Churchgate"}], 19.4, 72.8)
    assert out["intent"] == "distance" and "fast local" in out["extra"] and "no traffic" in out["extra"]
    assert "Do not mention weather" in out["extra"] and "Churchgate" in seen["q"] and seen["cc"] == "in"


def test_distance_still_answers_when_transit_lookup_fails(monkeypatch):
    monkeypatch.setattr(tools, "distance", lambda a, b, t: ("Road distance: 5 km.", "Shibuya"))
    monkeypatch.setattr(tools, "geo_info", lambda a, b: ("Tokyo", "jp"))
    def boom(*a, **k):
        raise tools.ToolError("down")
    monkeypatch.setattr(tools, "web_answer", boom)
    out = tools.context_for([{"role": "user", "content": "how far is Shibuya"}], 35.6, 139.7)
    assert "5 km" in out["extra"] and "could not be checked" in out["extra"]


def test_money_follows_the_country():
    assert "rupees" in tools.money_rule("in") and "rupees" in tools.money_rule("")
    m = tools.money_rule("jp")
    assert "JP" in m and "Indian rupees" not in m


# ---- a wide set of everyday and world questions: each must reach the right tool, so nothing is answered from memory by mistake
WIDE={
"live":["who won the IPL match yesterday","IPL points table","India vs Australia score","petrol price today","gold rate today","dollar to rupee today","Bitcoin price now","Sensex today","latest news","air quality near me","is there traffic near Andheri","nearest petrol pump","closest ATM","best restaurant near me","pharmacy open now","train status of 12951","next metro from Indiranagar to MG Road","Bangalore weather this week","what is the weather in Tokyo","flight from Dubai to London price","how do I get from Heathrow to central London","London Tube fare","New York subway hours","who is the prime minister of Japan","who is the CEO of Google","when is Diwali this year","Ola cab fare to airport","Zomato offers today","cricket world cup winner","election results","earthquake today","rain forecast Delhi","how much is a Big Mac in India","cheapest phone under 15000","iPhone 16 price in India","Aadhaar update how to","how to apply for PAN card","how to renew passport","GST rate on restaurants","current repo rate","what is the price of tomatoes today","how many calories in a samosa","is Maggi healthy","how much sugar in Coke","is Dettol safe for kids","what are the side effects of cetirizine","how many protein in an egg","is it ok to eat banana at night","who built the Taj Mahal","how tall is Mount Everest","what is photosynthesis","how does a vaccine work","what is inflation","how to make tea","how to tie a tie","how to lose weight","what is GDP of India","population of India","how far is the moon","when did India get independence","how do I open a bank account","how to fill a cheque","how to book a train ticket on IRCTC","how to book a doctor appointment","best time to visit Goa","things to do in Bangalore","visa for Dubai from India","hotels in Paris","how do I reach Majestic from Whitefield by metro","BMTC bus to airport","what to eat in Chennai","Kolkata metro timings"],
"none":["what is the capital of Peru","who invented the telephone","what is the speed of light","tell me a joke","hello","thank you","good morning","how are you","tell me a story","write me a poem","what time is it","translate good morning to Hindi","sing a song","I am sad","you are great","say hello in Tamil","who are you","what can you do","bye"],
"calc":["what is 25 times 4","12 plus 30","divide 100 by 8","total of 250 and 399 and 40","15 percent of 2000"],
"distance":["how far is Churchgate","distance to the airport","how long to reach Gateway of India","how far is Majestic from here","how far is Heathrow"],
"weather":["what is the weather","will it rain today","temperature now"],
}


import itertools
@pytest.mark.parametrize("exp,q", list(itertools.chain.from_iterable(((k, q) for q in v) for k, v in WIDE.items())))
def test_wide_question_set_routes_correctly(monkeypatch, exp, q):
    monkeypatch.setattr(tools, "web_answer", lambda qq, n="English", where="", cc="": "WEB")
    monkeypatch.setattr(tools, "distance", lambda a, b, t: ("ROAD", "X"))
    monkeypatch.setattr(tools, "weather", lambda a, b: "W")
    monkeypatch.setattr(tools, "calculate", lambda t: "5")
    monkeypatch.setattr(tools, "geo_info", lambda a, b: ("Place", "in"))
    got = tools.context_for([{"role": "user", "content": q}], 12.9, 77.6)["intent"]
    assert (got is None) if exp == "none" else (got in ("live", "distance", "weather") if exp == "live" else got == exp)


@pytest.mark.parametrize("label,expect", [
    ("Ingredients: wheat flour, no palm oil, salt", "none"),
    ("Ingredients: wheat flour, palm oil free, salt", "none"),
    ("Ingredients: flour, palm oil, salt", "listed in"),
    ("Ingredients: flour, salt", "not listed"),
])
def test_palm_oil_negation(label, expect):
    assert expect in tools.label_facts(label)


def test_summary_keeps_every_part_of_a_very_long_talk(monkeypatch):
    seen = []
    monkeypatch.setattr(tools, "_llm_text", lambda msgs, **k: seen.append(msgs[-1]["content"]) or "- note")
    text = ("Alpha sentence goes here. " * 4000) + "THE-END-MARKER."  # ~104k characters, more than 8 x 10k
    tools.summarize(text, "English")
    assert any("THE-END-MARKER" in s for s in seen)


def test_talk_stream_falls_back_when_sarvam_times_out(monkeypatch):
    from tilda import talk
    monkeypatch.setenv("SARVAM_API_KEY", "k")
    _sarvam_granted(monkeypatch)
    def slow(*a, **k):
        raise talk.requests.Timeout("slow")
    monkeypatch.setattr(talk.requests, "post", slow)
    monkeypatch.setattr(talk, "groq_reply", lambda m, l, e: "backup answer")
    out = list(talk.stream_turn([{"role": "user", "content": "hi"}], "en-IN"))
    assert out and out[0]["text"] == "backup answer"


def test_relabel_translates_a_hindi_label_even_for_english(monkeypatch):
    from tilda import server
    monkeypatch.delenv("TILDA_FAKE", raising=False)
    monkeypatch.setattr(tools, "_faithful", lambda o, l, n: "TRANSLATED")
    c = server.app.test_client()
    r = c.post("/relabel", json={"original": "सामग्री: गेहूं का आटा, नमक", "lang": "en-IN"})
    assert r.get_json()["text"].startswith("TRANSLATED")


def _tone_wav(path, freq, seconds=1.5, sr=16000):
    """A rough stand-in for a voice: a fundamental plus two harmonics (the overtone mix is what actually
    varies between real voices, more than the pure pitch)."""
    import wave, struct, math
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(sr)
        frames = bytearray()
        for i in range(int(sr * seconds)):
            t = i / sr
            v = 0.5 * math.sin(2 * math.pi * freq * t) + 0.25 * math.sin(2 * math.pi * freq * 2 * t)
            frames += struct.pack("<h", int(v * 20000))
        w.writeframes(bytes(frames))


def test_speaker_id_tells_two_different_voices_apart(tmp_path):
    low, high = str(tmp_path / "low.wav"), str(tmp_path / "high.wav")
    _tone_wav(low, 120)
    _tone_wav(high, 260)
    session = "room-test"
    a = tools.speaker_id(low, session)
    b = tools.speaker_id(high, session)
    a_again = tools.speaker_id(low, session)
    assert a is not None and b is not None
    assert a != b
    assert a_again == a


def test_speaker_id_none_on_silence(tmp_path):
    path = str(tmp_path / "silence.wav")
    _tone_wav(path, 120, seconds=0.0)  # empty clip
    assert tools.speaker_id(path, "room-test-2") is None


def test_voice_similarity_tells_owner_from_a_stranger(tmp_path):
    owner, owner_again, stranger = str(tmp_path / "owner.wav"), str(tmp_path / "owner2.wav"), str(tmp_path / "stranger.wav")
    _tone_wav(owner, 120)
    _tone_wav(owner_again, 120)
    _tone_wav(stranger, 260)
    vec = tools.voiceprint_vector(owner)
    assert vec is not None
    assert tools.voice_similarity(vec, owner_again) > 0.80
    assert tools.voice_similarity(vec, stranger) < 0.80


def test_voice_similarity_none_when_unfingerprintable(tmp_path):
    silence = str(tmp_path / "silence.wav")
    _tone_wav(silence, 120, seconds=0.0)
    assert tools.voice_similarity([0.1] * 16, silence) is None
    assert tools.voice_similarity([], str(tmp_path / "nope.wav")) is None


def test_transcribe_rejects_a_voiceprint_mismatch_before_transcribing(monkeypatch, tmp_path):
    import os
    from tilda import server
    monkeypatch.setenv("TILDA_FAKE", "1")
    import tilda.server as srv
    owner_wav = str(tmp_path / "owner.wav")
    stranger_wav = str(tmp_path / "stranger.wav")
    _tone_wav(owner_wav, 120)
    _tone_wav(stranger_wav, 260)
    owner_vec = srv.tools.voiceprint_vector(owner_wav)
    monkeypatch.setattr(server, "to_wav", lambda raw: stranger_wav)
    called = {"n": 0}
    monkeypatch.setattr(server, "transcribe", lambda *a, **k: called.update(n=called["n"] + 1) or (_ for _ in ()).throw(AssertionError("must not transcribe a rejected clip")))
    c = srv.app.test_client()
    r = c.post("/transcribe", data={"audio": (open(stranger_wav, "rb"), "s.wav"), "voiceprint": json.dumps(owner_vec)})
    assert r.get_json() == {"text": "", "rejected": True}
    assert called["n"] == 0
    assert not os.path.exists(stranger_wav)  # the rejected clip is deleted, not kept anywhere


def test_transcribe_enroll_returns_a_voiceprint(monkeypatch, tmp_path):
    from tilda import server
    monkeypatch.setenv("TILDA_FAKE", "1")
    import tilda.server as srv
    wav = str(tmp_path / "me.wav")
    _tone_wav(wav, 150)
    monkeypatch.setattr(server, "to_wav", lambda raw: wav)
    c = srv.app.test_client()
    r = c.post("/transcribe", data={"audio": (open(wav, "rb"), "m.wav"), "enroll": "1"})
    j = r.get_json()
    assert isinstance(j.get("voiceprint"), list) and len(j["voiceprint"]) == 16


import pytest as _pytest


@_pytest.fixture(autouse=True)
def _clear_translation_cache():
    from tilda import translate as _t
    _t._CACHE.clear()
    yield


def test_revoked_device_is_refused_and_others_are_not(monkeypatch):
    import tilda.server as srv
    monkeypatch.setattr(srv, "_REVOKED", {"ended-device"})
    c = srv.app.test_client()
    r = c.get("/status", headers={"X-Tilda-Device": "ended-device"})
    assert r.status_code == 403
    assert "license has ended" in r.get_json()["error"]
    assert c.get("/status", headers={"X-Tilda-Device": "good-device"}).status_code == 200


def test_describe_route_demo_and_missing_picture(monkeypatch):
    import tilda.server as srv
    c = srv.app.test_client()
    assert c.post("/describe", json={"image": "x"}).status_code == 400
    monkeypatch.setenv("TILDA_FAKE", "1")
    assert c.post("/describe", json={"image": "A" * 200}).get_json()["text"]


def test_describe_image_needs_key_and_sends_a_png_to_the_vision_model(monkeypatch):
    monkeypatch.delenv("GROQ_API_KEY", raising=False)
    try:
        tools.describe_image("QUJD", "Hindi")
        assert False
    except tools.ToolError as e:
        assert "key not set" in str(e)
    monkeypatch.setenv("GROQ_API_KEY", "k")
    seen = []

    def fake(url, **kw):
        seen.append(kw["json"])
        return _GR(200, "यह एक सेटिंग्स विंडो है।")
    monkeypatch.setattr(tools.requests, "post", fake)
    assert tools.describe_image("QUJD", "Hindi")["text"].startswith("यह")
    assert seen[0]["messages"][0]["content"][1]["image_url"]["url"].startswith("data:image/png;base64,")


def test_chat_survives_bad_messages(monkeypatch):
    monkeypatch.setenv("TILDA_FAKE", "1")
    from tilda import server as srv
    c = srv.app.test_client()
    for bad in ["hi", [1, 2, 3], [{"role": "user"}], None, {"a": 1}]:
        assert c.post("/chat", json={"messages": bad}).status_code == 200
        assert c.post("/talk", json={"messages": bad}).status_code == 200
    assert c.post("/chat", json={"messages": [{"role": "user", "content": "hi"}, 5]}).get_json()["reply"] == "(demo reply) hi"


def test_speech_in_a_language_not_picked_is_dropped_without_a_crash(monkeypatch):
    """It used to delete the recording twice and answer 500, and Notes then retried that piece for ever."""
    import io, wave
    from tilda import server as srv
    b = io.BytesIO()
    with wave.open(b, "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(16000); w.writeframes(b"\0\0" * 16000)
    heard = {}
    monkeypatch.setattr(srv, "transcribe", lambda *a, **k: (Result("hello", "e", **heard), []))
    c = srv.app.test_client()
    def send():
        return c.post("/transcribe", data={"audio": (io.BytesIO(b.getvalue()), "a.wav"), "lang": "auto", "mine": "hi-IN", "fast": "1"})
    heard["language"] = "ta-IN"
    r = send()
    assert r.status_code == 200 and r.get_json()["rejected"] is True
    heard["language"] = None  # the engine could not tell: keep the words
    assert send().get_json()["text"]


def test_a_long_note_does_not_eat_the_daily_limit(monkeypatch):
    import tilda.server as srv
    c = srv.app.test_client()
    monkeypatch.setenv("TILDA_FREE_DAILY_CAP", "2")
    monkeypatch.setenv("TILDA_RATE_PER_MIN", "1000")
    h = {"X-Tilda-Device": "long-note-device"}
    for _ in range(40):  # two uses; no audio is sent, so the route itself answers 400
        assert c.post("/transcribe", data={"session": "s1"}, headers=h).status_code != 429
        assert c.post("/grammar", json={"text": ""}, headers=h).status_code != 429
    assert c.post("/transcribe", data={"session": "s1"}, headers=h).status_code == 429


def _free_user(monkeypatch):
    """The real server as most people meet it: both keys set, no demo code, so only Groq may be called."""
    import tilda.server as srv
    import requests as rq
    monkeypatch.delenv("TILDA_FAKE", raising=False)
    monkeypatch.setenv("SARVAM_API_KEY", "s")
    monkeypatch.setenv("GROQ_API_KEY", "g")
    monkeypatch.setenv("TILDA_RATE_PER_MIN", "1000")
    class R:
        status_code, headers, text = 200, {}, ""
        def __init__(self, content): self.content_ = content
        def json(self): return {"choices": [{"message": {"content": self.content_}}]}
    def post(url, **k):
        assert "groq.com" in url, "a free user must never reach the paid engine: " + url
        return R('{"text": "free answer", "original": "x", "intent": "answer", "reply": "free answer"}')
    monkeypatch.setattr(rq, "post", post)
    return srv.app.test_client()


def test_free_users_get_answers_without_a_demo_code(monkeypatch):
    c = _free_user(monkeypatch)
    msgs = [{"role": "user", "content": "Tell me what all information you can give me."}]
    for headers in ({}, {"X-Tilda-Demo": "wrong-code"}):
        talk = c.post("/talk", json={"messages": msgs, "lang": "en-IN"}, headers=headers).get_data(as_text=True)
        assert "free answer" in talk, talk
        assert "free answer" in c.post("/chat", json={"messages": msgs, "lang": "en-IN"}, headers=headers).get_data(as_text=True)


def test_no_other_feature_needs_a_demo_code(monkeypatch):
    c = _free_user(monkeypatch)
    words = "Photosynthesis is how plants make food from sunlight, water and air."
    for path, body in {
        "/translate": {"text": words, "source": "en-IN", "target": "hi-IN"},
        "/translit": {"text": words, "lang": "en-IN", "target": "hi-IN"},
        "/summary": {"text": words, "lang": "en-IN"},
        "/grammar": {"text": words, "lang": "en-IN"},
        "/read": {"image": "a" * 200, "lang": "en-IN"},
        "/describe": {"image": "a" * 200, "lang": "en-IN"},
        "/ask": {"question": "what is this", "text": words, "messages": [{"role": "user", "content": words}], "lang": "en-IN"},
        "/act": {"text": "open the camera"},
    }.items():
        r = c.post(path, json=body)
        assert r.status_code == 200 and "API_KEY" not in r.get_data(as_text=True), (path, r.status_code, r.get_data(as_text=True)[:200])



def test_questions_about_tilaya_are_not_looked_up(monkeypatch):
    from tilda import tools
    monkeypatch.setattr(tools, "web_answer", lambda *a, **k: "WEB")
    ask = lambda q: tools.context_for([{"role": "user", "content": q}])["intent"]
    for q in ("Taliya tell me what all information you can give me.", "Why you are unable to answer me? What is the problem?", "what can you do", "Who are you?"):
        assert ask(q) is None, q
    for q in ("What is the price of petrol today in Mumbai?", "What news can you give me about the election today?",
              "What medicine can you give me info on, the price of Dolo?", "What is the gold price, can you tell me?"):
        assert ask(q) == "live", q
