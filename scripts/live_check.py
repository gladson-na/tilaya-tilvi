"""Asks the live server what people really ask, sent the way the app sends it and without a demo code. Fails if Talk or Translate gives no answer."""
import json, os, re, sys, time, urllib.error, urllib.request
from pathlib import Path

BASE = "https://tilda-backend-opfj.onrender.com"
key = re.search(r"_key = '([^']*)'", (Path(__file__).parents[1] / "app/lib/api.dart").read_text(encoding="utf-8")).group(1)
if os.environ.get("GITHUB_ACTIONS") and key:
    print(f"::add-mask::{key}")


def post(path, body):
    req = urllib.request.Request(BASE + path, json.dumps(body).encode(), {
        "Content-Type": "application/json", "X-Tilda-Key": key, "X-Tilda-Device": "live-check"})
    try:
        with urllib.request.urlopen(req, timeout=90) as r:
            return [json.loads(x) for x in r.read().decode().splitlines() if x.strip()]
    except urllib.error.HTTPError as e:
        return [{"error": f"http {e.code}: {e.read().decode()[:150]}"}]
    except OSError as e:
        return [{"error": f"{type(e).__name__}: {e}"}]


ASK = [("en-IN", "Tell me what all information you can give me."), ("en-IN", "Why you are unable to answer me? What is the problem?"),
       ("hi-IN", "प्रकाश संश्लेषण क्या होता है?"), ("en-IN", "How many calories are in one samosa?"),
       ("en-IN", "What is Dolo 650 used for?"), ("en-IN", "What is the price of petrol today in Mumbai?")]
bad = 0
for lang, q in ASK if len(sys.argv) < 2 else ASK[:1]:
    for attempt in range(3):
        t = time.time()
        out = post("/talk", {"lang": lang, "messages": [{"role": "user", "content": q}], "voice": False})
        text = " ".join(x.get("text", "") for x in out).strip()
        if text:
            break
        time.sleep(20)
    bad += not text
    print(f"{'OK  ' if text else 'FAIL'} {time.time() - t:4.1f}s  {q}\n       -> {text or out}", flush=True)
out = post("/translate", {"text": "Where is the railway station?", "source": "en-IN", "target": "hi-IN"})
bad += not out[0].get("text")
print("OK  " if out[0].get("text") else "FAIL", "translate ->", out[0].get("text") or out)
sys.exit(bool(bad))
