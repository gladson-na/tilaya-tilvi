# Handoff notes: chat Claude and Claude Code

Gladson is not a coder. Report to him in plain, short words. Push straight to main.
Both sides add their reports at the bottom of this file, newest last.

## Open jobs (nothing below has been done)

1. Git check first
   - Run `git log --since="2 days ago" --format="%h %ad %s" --date=iso` on main.
   - Confirm whether a three-key hotkey push exists. Nothing in the chat confirms it.
   - Check CI for 93cd420, 74c8af5 and 0899e3f (demo codes, first-open prompt).
     Flutter build, Android, Windows and backend tests have not been checked.

2. Widen the Windows hotkey to 5 keys at once
   - Files: app/native/windows/hotkey.cpp, hotkey.h, app/lib/hotkey_win.dart.
   - The WH_KEYBOARD_LL hook should accept up to 5 keys so it never needs widening again.
   - Keep every existing hotkey working. Add a check for combos of 1 to 5 keys.

3. New: screen capture on Windows
   - Shortcut: Win + Shift + Ctrl + S. Windows already uses Win + Shift + S for its
     snipping tool, so check the new combo does not clash and swallow it in the hook.
   - Behavior: the screen dims slightly gray, the person drags a box with the mouse,
     that area is captured, and Tilda explains in words what is in the image.
   - Needs a transparent always-on-top overlay for the selection, a crop of the
     screenshot, and an image-description route in the backend. Check whether the
     backend has one. If not, add it with Groq vision first. Sarvam stays behind the
     demo code gate.

4. Later this week (not today): admin page for making, viewing and cancelling demo codes.
   Until then codes are set by hand in TILDA_DEMO_CODES on Render.

## Rules

- Compile through CI and report the result. Never say built or tested until CI passes.
- Demo-code gate: the paid Sarvam key is used only for requests with a valid demo code.
  Everyone else gets Groq and the phone's voice.
- Tilda is for sale. The Windows and Android versions must both be ready first.

## Reports (append below)

### 2026-12-15 (chat Claude)
- CI on 0899e3f: Android, Windows, backend tests, release passed. One emulator job (34) failed on a GitHub download rate limit (429), not on our code. 74c8af5 had an Android failure that 0899e3f then passed.
- The earlier hotkey push is 8b73e80 (several shortcuts, Ctrl+Shift+Space meeting).
- Hotkey picker now takes 2 to 5 keys; the native hook already handled any number. Adding keys to a held shortcut sends "cancel" (drops the audio) instead of "up".
- New Win+Shift+Ctrl+S: native overlay (hotkey.cpp, GrabRegion) dims the screen, drag a box, raw pixels go to Dart, PNG goes to the new backend route POST /describe (Groq vision, answer in the person's first language). Dialog is app/lib/capture_explain.dart.
- Not compiled or run on Windows yet. CI is the first check. Not tested by hand.
