"""Clicks through the Windows app like a person and writes one PASS/FAIL row, with a photo, per try.
Run: python breakit_win.py <tilda_app.exe> <output folder>. Needs pywinauto, pillow and the demo server on port 8000."""
import os, re, subprocess, sys, time
from pathlib import Path
from PIL import ImageGrab
from pywinauto import Desktop, keyboard, mouse
import ctypes

EXE, OUT = sys.argv[1], Path(sys.argv[2]).resolve()
OUT.mkdir(parents=True, exist_ok=True)
rows = []
LOG = open(OUT / 'app.log', 'ab')
proc = None


def start():
    global proc
    proc = subprocess.Popen([EXE], cwd=os.path.dirname(EXE), stdout=LOG, stderr=LOG, env={**os.environ, 'TILDA_TEST_KEYS': '1'})
    time.sleep(12)
    ctypes.windll.user32.MoveWindow(win().handle, 0, 0, 1000, 720, True)
    time.sleep(2)


def win():
    return Desktop(backend="uia").window(process=proc.pid, class_name="FLUTTER_RUNNER_WIN32_WINDOW").wrapper_object()


def find(pat):
    rx = re.compile(pat, re.I | re.S)
    hits = [e for e in win().descendants() if rx.search(e.window_text() or "")]
    return hits[-1] if hits else None


def see(pat, wait=12):
    end = time.time() + wait
    while time.time() < end:
        e = find(pat)
        if e:
            return e
        time.sleep(0.5)
    raise AssertionError(f"did not see: {pat}")


def click(pat, times=1, wait=12):
    r = see(pat, wait).rectangle()
    for _ in range(times):
        mouse.click(coords=((r.left + r.right) // 2, (r.top + r.bottom) // 2))
        time.sleep(0.06)
    time.sleep(1.5)


def type_(text):
    keyboard.send_keys(re.sub(r"([+^%~(){}\[\]])", r"{\1}", text), with_spaces=True, pause=0.01)


def scroll_to(pat):
    for _ in range(25):
        e = find(pat)
        if e and 60 < e.rectangle().top < 660:
            return
        mouse.scroll(coords=(500, 450), wheel_dist=-3)
        time.sleep(0.4)
    raise AssertionError(f"never scrolled to: {pat}")


def row(what, fn):
    n, note = len(rows) + 1, ""
    try:
        fn()
        ok = proc.poll() is None
        note = "" if ok else "app closed"
    except Exception as e:  # any failure is a FAIL row, and the next rows still run
        ok, note = False, str(e)[:90]
        try:
            seen = [f"{d.element_info.control_type}:{d.window_text()!r}@{d.rectangle().mid_point()}" for d in win().descendants()]
            (OUT / f"{n:02d}.txt").write_text("\n".join(seen), encoding="utf-8")
        except Exception:
            pass
    if proc.poll() is not None:  # the app died: note it, and open it again so the next rows still mean something
        ok, note = False, f'APP CLOSED, code {proc.returncode & 0xFFFFFFFF:#x}'
    ImageGrab.grab().save(OUT / f"{n:02d}-{'PASS' if ok else 'FAIL'}.png")
    rows.append(f"| {n} | {what} | {'PASS' if ok else 'FAIL'} | {note} |")
    print(rows[-1], flush=True)
    if proc.poll() is not None:
        start()


def first_open():
    see("Speak your language", 40)
    if win().window_text() != "Tilaya":
        raise AssertionError("window title: " + win().window_text())


def languages():
    first = [e for e in win().descendants() if e.window_text() == "Hindi"][0].rectangle()  # the chip, not the notes menu below it
    mouse.click(coords=(first.mid_point().x, first.mid_point().y)); time.sleep(1)
    click("^Continue$", 2); see("demo code")


def signup():
    click("No, I don"); see("Welcome to Tilaya"); click("Your name"); type_("Gladson" * 30)
    scroll_to("^Continue$"); click("^Continue$"); see("Say hello to Tilaya")


KEYS = {"Ctrl": "VK_CONTROL", "Shift": "VK_SHIFT", "Win": "VK_LWIN", "Space": "VK_SPACE", "S": "S"}


def press(*names):
    for k in names:
        keyboard.send_keys("{%s down}" % KEYS[k]); time.sleep(0.15)
    time.sleep(0.4)
    for k in reversed(names):
        keyboard.send_keys("{%s up}" % KEYS[k]); time.sleep(0.05)
    time.sleep(1)


def lesson(title, wrong, keys, button="^Next$"):
    """The page waits: Next does nothing, the wrong keys do nothing, the right keys open the way."""
    def go():
        see(title); click(button); see(title, 2); press(*wrong)
        if find("That works"):
            raise AssertionError("the wrong keys were accepted")
        press(*keys); see("That works", 5)
        ImageGrab.grab().save(OUT / f"lesson-{title.split()[0]}.png")
        click(button)
    return go


def lesson_start():
    click("^Skip$"); see("Type with your voice")


def meeting_from_elsewhere():
    close_all(); pad = subprocess.Popen(["notepad.exe"]); time.sleep(4)
    try:
        front = ctypes.windll.user32.GetForegroundWindow
        if front() == win().handle:
            raise AssertionError("test problem: Notepad never took the front")
        press("Ctrl", "Shift", "Space"); see("Start a meeting", 8)
        ImageGrab.grab().save(OUT / "meeting-over-notepad.png")
        ok = front() == win().handle
        click("^Cancel$")
        if not ok:
            raise AssertionError("Tilaya did not come to the front")
    finally:
        pad.kill()


def server(addr):
    mouse.move(coords=(500, 600)); time.sleep(1)
    click("^Settings$"); ImageGrab.grab().save(OUT / "settings-after-click.png"); see("App language"); scroll_to("For testing"); click("For testing"); scroll_to("Server address")
    click("Server address"); keyboard.send_keys("^a"); type_(addr); keyboard.send_keys("{ESC}"); time.sleep(2)
    if not find("What can I help with"):
        click("^Back$")
    see("What can I help with")


def wrong_code():
    click("^Settings$"); scroll_to("Demo code"); click("^Enter$"); type_("nope-123"); click("^Save$"); see("not valid")


def close_all():
    for _ in range(3):
        if find("What can I help with") and not find("App language"):
            return
        keyboard.send_keys("{ESC}"); time.sleep(1.5)
        if find("What can I help with") and not find("App language"):
            return
        if find("^Back$"):
            click("^Back$")


def once(name, page):
    def go():
        close_all(); scroll_to(name); click(name, 2); see(page, 20); click("^Back$"); see("What can I help with", 5)
    return go


def ask(words, reply):
    def go():
        close_all(); click("Start talking"); click("Type instead"); click("Type to Tilaya"); type_(words)
        keyboard.send_keys("{ENTER}"); see(reply, 40)
    return go


def reopen():
    proc.kill(); time.sleep(3); start(); see("What can I help with", 40)


def one_meeting_box():
    close_all(); press("Ctrl", "Shift", "Space"); press("Ctrl", "Shift", "Space"); see("Start a meeting", 8)
    click("^Cancel$")
    if find("^Start a meeting$"):
        raise AssertionError("a second box was stacked")


def small_tamil():
    """Smallest sensible window and the longest language: a photo of each page to look at."""
    close_all(); click("^Settings$"); click("^தமிழ்$"); ImageGrab.grab().save(OUT / "ta-settings.png"); keyboard.send_keys("{ESC}"); time.sleep(1)
    h = win().handle
    for name, size in (("big", (1000, 720)), ("small", (480, 560))):
        ctypes.windll.user32.MoveWindow(h, 0, 0, *size, True); time.sleep(2)
        ImageGrab.grab((0, 0, *size)).save(OUT / f"ta-{name}-home.png")
        press("Ctrl", "Shift", "Space"); ImageGrab.grab((0, 0, *size)).save(OUT / f"ta-{name}-meeting.png"); click("^ரத்து")
    ctypes.windll.user32.MoveWindow(h, 0, 0, 1000, 720, True)


start()
row("The app opens on the language page", first_open)
row("Pick a language, double click Continue: the next page opens once", languages)
row("210-letter name at sign-up does not break the page", signup)
row("Skip voice setup: the shortcut lesson opens", lesson_start)
row("Lesson 1 waits for Ctrl + Win", lesson("Type with your voice", ("Ctrl", "Shift", "Space"), ("Ctrl", "Win")))
row("Lesson 2 waits for Ctrl + Shift + Space", lesson("Start a meeting", ("Ctrl", "Win"), ("Ctrl", "Shift", "Space")))
row("Lesson 3 waits for Win + Shift + Ctrl + S", lesson("Ask about your screen", ("Ctrl", "Shift", "Space"), ("Win", "Shift", "Ctrl", "S"), "Start using Tilaya"))
row("After the lesson: Home opens", lambda: see("What can I help with"))
row("Meeting shortcut pressed while in Notepad: Tilaya comes to the front and asks", meeting_from_elsewhere)
row("Settings: change the server address", lambda: server("http://127.0.0.1:8000"))
row("A wrong demo code is refused with a message", wrong_code)
row("Double click Start talking, one Back returns Home", once("Start talking", "Type instead"))
row("Double click Capture, one Back returns Home", once("Read text from a photo", "Take photo|camera"))
row("Double click Take notes, one Back returns Home", once("Turn speech into notes", "Start notes"))
row("Double click Translate, one Back returns Home", once("Two people, two languages", "Hold to speak"))
row("Talk: type a question, get an answer", ask("What is photosynthesis", "demo reply.*photosynthesis"))
row("Server unreachable (no internet): address changed", lambda: (close_all(), server("http://127.0.0.1:9")))
row("No internet, Talk: says so plainly", ask("hello", "internet"))
row("Close the app and reopen: straight to Home, no setup again", reopen)
row("Meeting shortcut pressed twice: only one box", one_meeting_box)
row("Tamil, big and small window: photos taken", small_tamil)
ok = sum("| PASS |" in r for r in rows)
(OUT / "RESULTS.md").write_text("| # | What I tried | Result | Note |\n|---|---|---|---|\n" + "\n".join(rows) + f"\n\n{ok} passed, {len(rows) - ok} failed\n", encoding="utf-8")
proc.kill()
subprocess.run(['powershell', '-c', "Get-WinEvent -FilterHashtable @{LogName='Application';ProviderName='Application Error'} -MaxEvents 6 | Format-List TimeCreated,Message"], stdout=open(OUT / 'crash-events.txt', 'wb'))
