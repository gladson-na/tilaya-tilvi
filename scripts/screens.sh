#!/usr/bin/env bash
# Opens the app on the virtual phone and takes a screenshot of each main screen, for the deck.
# Walks the first-run pages by tapping the usual buttons, then opens Talk, Capture, Notes and Translate.
set -u
APK="$1"; OUT="${2:-shots}"; mkdir -p "$OUT"
AAPT=$(ls "$ANDROID_HOME"/build-tools/*/aapt | sort -V | tail -1)
PKG=$("$AAPT" dump badging "$APK" | sed -n "s/^package: name='\([^']*\)'.*/\1/p")
adb install -r "$APK" >/dev/null
for p in RECORD_AUDIO CAMERA POST_NOTIFICATIONS; do adb shell pm grant "$PKG" android.permission.$p >/dev/null 2>&1 || true; done
adb shell settings put secure show_ime_with_hard_keyboard 0 || true
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
sleep 20

shot() { adb exec-out screencap -p > "$OUT/$1.png"; adb shell uiautomator dump /sdcard/u.xml >/dev/null 2>&1; adb pull /sdcard/u.xml "$OUT/$1.xml" >/dev/null 2>&1; }
# tap the first element whose text or description matches the pattern; prints 1 when something was tapped
tap() {
  adb shell uiautomator dump /sdcard/u.xml >/dev/null 2>&1; adb pull /sdcard/u.xml /tmp/u.xml >/dev/null 2>&1
  python3 - "$1" <<'PY'
import re,sys,subprocess,xml.etree.ElementTree as ET
pat=re.compile(sys.argv[1],re.I)
try: root=ET.parse('/tmp/u.xml').getroot()
except Exception: print(0); sys.exit()
for n in root.iter('node'):
    t=(n.get('text') or '')+' '+(n.get('content-desc') or '')
    if t.strip() and pat.search(t):
        m=re.findall(r'\d+',n.get('bounds'))
        x=(int(m[0])+int(m[2]))//2; y=(int(m[1])+int(m[3]))//2
        subprocess.run(['adb','shell','input','tap',str(x),str(y)]); print(1); sys.exit()
print(0)
PY
}

for k in 1 2 3; do tap '^Wait$' >/dev/null; sleep 2; done
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1; sleep 12
shotn(){ n=$((n+1)); shot "$(printf %02d $n)_$1"; }
shot 00_launch
adb shell input tap 384 1049; sleep 2; shot 00b_hindi_picked
n=0
# the Flutter pages expose no text to uiautomator, so walk the first-run pages with fixed taps at the bottom button
adb shell input tap 540 2224; sleep 4; shotn code
adb shell input tap 540 1473; sleep 5; shotn signup
adb shell input tap 540 1989; sleep 5; shotn after_signup
adb shell input tap 975 200; sleep 6; shotn home_first
adb shell input tap 975 200; sleep 4
adb shell input tap 540 1000; sleep 5; shotn tap_hero
adb shell input keyevent 4; sleep 3
r=$(tap '^Skip'); sleep 3; shotn after_skip
for name in "Talk" "Capture" "notes" "Translate"; do
  r=$(tap "$name"); sleep 6; shotn "$name"
  adb shell input keyevent 4; sleep 3
done
shotn home
echo done
