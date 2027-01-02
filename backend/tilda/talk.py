"""The talking agent: Sarvam chat model for the answer, Sarvam Bulbul for the voice."""
import json
import os
import re

import requests
from concurrent.futures import ThreadPoolExecutor

from . import demo, groq

CHAT_URL = "https://api.sarvam.ai/v1/chat/completions"
TTS_URL = "https://api.sarvam.ai/text-to-speech"
CHAT_MODELS = ["sarvam-105b-conversations", "sarvam-105b"]
SPEECH_LANGS = {"hi-IN", "bn-IN", "ta-IN", "te-IN", "kn-IN", "ml-IN", "mr-IN", "gu-IN", "pa-IN", "od-IN", "en-IN"}

LANG_NAMES = {"hi-IN": "Hindi", "bn-IN": "Bengali", "ta-IN": "Tamil", "te-IN": "Telugu", "kn-IN": "Kannada",
              "ml-IN": "Malayalam", "mr-IN": "Marathi", "gu-IN": "Gujarati", "pa-IN": "Punjabi",
              "od-IN": "Odia", "en-IN": "English"}


class TalkError(Exception):
    pass


def groq_reply(messages, lang: str, extra: str = "") -> str:
    """Backup brain when Sarvam cannot answer: Groq's open models. Needs GROQ_API_KEY."""
    if not os.environ.get("GROQ_API_KEY"):
        raise TalkError("no GROQ_API_KEY")
    turns = [{"role": m["role"], "content": str(m["content"])[:1500]}
             for m in (messages or []) if m.get("role") in ("user", "assistant")][-12:]
    if not turns:
        raise TalkError("nothing to answer")
    try:
        out = clean(groq.chat([{"role": "system", "content": system_prompt(lang, extra)}] + turns,
                              max_tokens=300, temperature=0.4, timeout=25))
    except groq.GroqError as e:
        raise TalkError(f"groq: {e}")
    if not out:
        raise TalkError("empty groq answer")
    return out


def _key(api_key=None):
    from . import demo
    k = api_key or demo.sarvam_key()
    if not k:
        raise TalkError("no SARVAM_API_KEY")
    return k


def system_prompt(lang: str, extra: str = "") -> str:
    name = LANG_NAMES.get(lang, "the user's language")
    from .tools import now_text
    base = (f"You are Tilaya, a friendly voice assistant talking with someone out loud. Reply in {name}, "
            "in the same script the person uses. Keep answers to one to three short sentences, plain speech, "
            "You are a woman, so use feminine forms of speech where the language has them. no lists, no markdown, no emojis. "
            "If asked what you can do: you answer everyday and study questions, check weather, distances and news, do sums, read and explain text from a photo, "
            "translate between two people, and turn a class or meeting into notes. "
            "If you are not sure, say so briefly. Do not ask a question back unless you need an answer to help. "
            "For everyday questions about food, drinks, nutrition, products and prices, give the commonly known facts and typical figures "
            "(say 'around') instead of refusing. For 'is it healthy or safe' questions, give the facts (calories, sugar, caffeine, alcohol, "
            "what the label or official guidance says) and no verdict of your own, and never diagnose or give a medicine dose. "
            "The person is most likely in India: when you say a price, use rupees (like '299 rupees'), never dollars, unless a LIVE DATA line names another country, then use that country's currency. "
            f"The date and time now: {now_text()}. You must never invent live facts, distances, travel times or sums: use only a LIVE DATA line in this message. "
            "If you have none, say you could not check. Answer only what was asked, and never bring up other topics such as weather.")
    return base + (" " + extra if extra else "")


def clean(text: str) -> str:
    text = re.sub(r"<think>.*?</think>", "", text or "", flags=re.S)
    text = re.sub(r"[*_#`>]+", "", text)
    return re.sub(r"\s+", " ", text).strip()


def reply(messages, lang: str, api_key=None, extra: str = "") -> str:
    try:
        key = _key(api_key)
    except TalkError:  # no demo code: the free brain answers
        return groq_reply(messages, lang, extra)
    turns = [{"role": m["role"], "content": str(m["content"])[:1500]}
             for m in (messages or []) if m.get("role") in ("user", "assistant")][-12:]
    if not turns:
        raise TalkError("nothing to answer")
    last = None
    for model in CHAT_MODELS:
        try:
            r = requests.post(
                CHAT_URL,
                headers={"api-subscription-key": key, "Content-Type": "application/json"},
                json={"model": model, "messages": [{"role": "system", "content": system_prompt(lang, extra)}] + turns,
                      "temperature": 0.4, "max_tokens": 300, "reasoning_effort": None},
                timeout=25,
            )
        except requests.RequestException as e:
            last = f"sarvam chat network: {type(e).__name__}"
            break  # the other Sarvam model would time out the same way: go to the backup now
        if r.status_code == 200:
            try:
                out = clean(r.json()["choices"][0]["message"]["content"])
            except (KeyError, IndexError, ValueError):
                last = "unexpected answer shape"
                continue
            if out:
                return out
            last = "empty answer"
        else:
            last = f"sarvam chat http {r.status_code}: {r.text[:200]}"
    try:
        return groq_reply(messages, lang, extra)
    except TalkError as e:
        raise TalkError(f"{last or 'no answer'}; backup: {e}")


def speak(text: str, lang: str, speaker: str = None, api_key=None) -> str:
    """Returns base64 WAV audio."""
    key = _key(api_key)
    text = (text or "").strip()[:1500]
    if not text:
        raise TalkError("nothing to say")
    speaker = speaker or os.environ.get("TILDA_VOICE", "priya")
    code = lang if lang in SPEECH_LANGS else "en-IN"
    body = {"text": text, "target_language_code": code, "speaker": speaker, "model": "bulbul:v3"}
    # small audio first (mp3 at 16 kHz is about a tenth of the default WAV): this is what makes it work on slow networks
    r = requests.post(TTS_URL, headers={"api-subscription-key": key, "Content-Type": "application/json"},
                      json={**body, "speech_sample_rate": 16000, "output_audio_codec": "mp3"}, timeout=30)
    if r.status_code in (400, 422):  # the compact options were refused: ask the plain way
        r = requests.post(TTS_URL, headers={"api-subscription-key": key, "Content-Type": "application/json"},
                          json=body, timeout=30)
    if r.status_code != 200:
        raise TalkError(f"sarvam tts http {r.status_code}: {r.text[:200]}")
    audios = r.json().get("audios") or []
    if not audios:
        raise TalkError("no audio returned")
    return "".join(audios)


_END = re.compile(r"(?<=[.!?\u0964\u0965])\s+")


def stream_turn(messages, lang: str, api_key=None, extra: str = "", voice: bool = True):
    """Yields {"text", "audio"} one sentence at a time, so Tilaya starts talking after the first sentence."""
    try:
        key = _key(api_key)
    except TalkError:  # no demo code: the free brain answers and the phone's own voice speaks it
        yield {"text": groq_reply(messages, lang, extra)}
        return
    turns = [{"role": m["role"], "content": str(m["content"])[:1500]}
             for m in (messages or []) if m.get("role") in ("user", "assistant")][-12:]
    if not turns:
        raise TalkError("nothing to answer")
    try:
        r = requests.post(
            CHAT_URL,
            headers={"api-subscription-key": key, "Content-Type": "application/json"},
            json={"model": CHAT_MODELS[0], "messages": [{"role": "system", "content": system_prompt(lang, extra)}] + turns,
                  "temperature": 0.4, "max_tokens": 300, "reasoning_effort": None, "stream": True},
            timeout=(10, 25), stream=True,
        )
    except requests.RequestException as e:  # timeout or no connection: the backup brain answers
        try:
            yield {"text": groq_reply(messages, lang, extra), "error": f"sarvam chat {type(e).__name__}, answered by groq"}
            return
        except TalkError as e2:
            raise TalkError(f"sarvam chat {type(e).__name__}; backup: {e2}")
    if r.status_code != 200:
        # Sarvam cannot answer (no credits, outage): the backup brain answers, the phone speaks it
        try:
            yield {"text": groq_reply(messages, lang, extra), "error": f"sarvam chat http {r.status_code}, answered by groq"}
            return
        except TalkError as e:
            raise TalkError(f"sarvam chat http {r.status_code}: {r.text[:120]}; backup: {e}")
    buf, sent = "", 0
    pool = ThreadPoolExecutor(max_workers=3)  # the voice of sentence 2 is made while sentence 1 is still being heard
    pending = []  # voices in the making, in the order they were said

    def work(text):
        if not voice:  # data saver: words only, the phone speaks them
            return {"text": text}
        try:
            return {"text": text, "audio": speak(text, lang, api_key=key)}
        except TalkError as e:
            return {"text": text, "error": str(e)}

    def submit(raw):
        text = clean(raw)
        if not text:
            return False
        pending.append(demo.submit(pool, work, text))
        return True

    def ready(block):
        while pending and (block or pending[0].done()):
            yield pending.pop(0).result()

    try:
        try:
            for raw in r.iter_lines(decode_unicode=True):
                if not raw or not raw.startswith("data:"):
                    continue
                data = raw[5:].strip()
                if data == "[DONE]":
                    break
                try:
                    buf += json.loads(data)["choices"][0]["delta"].get("content") or ""
                except (KeyError, IndexError, ValueError):
                    continue
                parts = _END.split(buf)
                for sent_text in parts[:-1]:
                    if len(sent_text) >= 12 or sent:
                        if submit(sent_text):
                            sent += 1
                    else:
                        parts[-1] = sent_text + " " + parts[-1]
                buf = parts[-1]
                yield from ready(False)
        except requests.RequestException as e:  # the stream broke part-way
            if not sent and not buf.strip():
                try:
                    yield {"text": groq_reply(messages, lang, extra), "error": f"sarvam stream {type(e).__name__}, answered by groq"}
                    return
                except TalkError as e2:
                    raise TalkError(f"sarvam stream {type(e).__name__}; backup: {e2}")
        submit(buf)
        yield from ready(True)
    finally:
        pool.shutdown(wait=False)
