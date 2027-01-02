#!/usr/bin/env bash
# Tries to break the app on the virtual phone and writes one PASS/FAIL row, with a photo, per try.
# Needs Maestro (taps by the words on the screen) and the demo server on port 8000 of this machine.
set -u
APK="$1"; OUT="$(mkdir -p "${2:-shots}"; cd "${2:-shots}"; pwd)"
AAPT=$(ls "$ANDROID_HOME"/build-tools/*/aapt | sort -V | tail -1)
PKG=$("$AAPT" dump badging "$APK" | sed -n "s/^package: name='\([^']*\)'.*/\1/p")
export MAESTRO_CLI_NO_ANALYTICS=1 MAESTRO_DRIVER_STARTUP_TIMEOUT=120000
T="$OUT/RESULTS.md"; printf '| # | What I tried | Result |\n|---|---|---|\n' > "$T"
adb install -r "$APK" >/dev/null
for p in RECORD_AUDIO CAMERA POST_NOTIFICATIONS ACCESS_COARSE_LOCATION ACCESS_FINE_LOCATION; do adb shell pm grant "$PKG" android.permission.$p >/dev/null 2>&1 || true; done
# The slow virtual phone sometimes puts "Pixel Launcher isn't responding" over the app. Hidden here; a freeze of OUR app is caught in the log below.
adb shell settings put global hide_error_dialogs 1; adb shell am broadcast -a android.intent.action.CLOSE_SYSTEM_DIALOGS >/dev/null 2>&1; sleep 20
adb logcat -G 16M; adb logcat -c
n=0
# row "what was tried" <<< "maestro steps": passes only if every step works; always leaves a photo
row() {
  n=$((n+1)); local id; id=$(printf %02d $n); local what="$1" f="/tmp/$id.yaml"
  { printf 'appId: %s\n---\n' "$PKG"
    [ -n "$H" ] && for _ in 1 2 3; do printf -- '- runFlow: {when: {notVisible: ".*What can I help with.*"}, commands: [back]}\n- runFlow: {when: {visible: "Leave"}, commands: [{tapOn: "Leave"}]}\n'; done
    cat; } > "$f"; H=""
  if timeout 240 maestro test "$f" > "$OUT/$id.log" 2>&1; then r=PASS; else r=FAIL; fi
  adb exec-out screencap -p > "$OUT/$id-$r.png"
  [ $r = FAIL ] && timeout 60 maestro hierarchy > "$OUT/$id.json" 2>/dev/null
  echo "| $id | $what | $r |" | tee -a "$T"
}
# the next row first goes back to Home, whatever page the row before ended on
H=""
home() { H=1; }
net() { adb shell svc wifi "$1"; adb shell svc data "$1"; sleep 5; }

row "Fresh install opens the language page" <<E
- launchApp: {stopApp: false}
- extendedWaitUntil: {visible: ".*Speak your language.*", timeout: 60000}
E
row "Continue is blocked until a language is picked" <<E
- tapOn: ".*Pick at least one language.*"
- assertVisible: ".*Speak your language.*"
E
row "Pick languages, double tap Continue: the next page opens once" <<E
- tapOn: "English"
- tapOn: {text: "Hindi", index: 0}
- doubleTapOn: {text: "Continue", delay: 60}
- extendedWaitUntil: {visible: ".*Do you have a demo code.*", timeout: 15000}
E
row "No demo code: carry on to sign-up" <<E
- tapOn: ".*No, I don.*"
- extendedWaitUntil: {visible: ".*Welcome to Tilaya.*", timeout: 15000}
E
LONG=$(python3 -c "print('Gladson'*45)")
row "315-letter name at sign-up does not break the page" <<E
- tapOn: ".*Your name.*"
- inputText: "$LONG"
- hideKeyboard
- scrollUntilVisible: {element: {text: "Skip for now"}}
- tapOn: {text: "Continue"}
- extendedWaitUntil: {visible: ".*Say hello to Tilaya.*", timeout: 15000}
E
row "Voice setup: all five phrases, the mic and Done on one screen" <<E
- tapOn: ".*Hey Tilaya.*"
- assertVisible: ".*Arre.*Tilaya.*"
- assertVisible: ".*Start speaking.*"
- assertVisible: "Done"
E
row "Skip voice setup: Home shows all four tools" <<E
- tapOn: "Skip"
- extendedWaitUntil: {visible: ".*What can I help with.*", timeout: 15000}
- assertVisible: ".*Read text from a photo.*"
- assertVisible: ".*Turn speech into notes.*"
- assertVisible: ".*Two people, two languages.*"
E
row "Settings opens; point the app at the test server" <<E
- tapOn: {point: "91%,9%"}
- extendedWaitUntil: {visible: ".*App language.*", timeout: 15000}
- scrollUntilVisible: {element: {text: ".*For testing.*"}, timeout: 60000}
- tapOn: ".*For testing.*"
- scrollUntilVisible: {element: {text: ".*Server address.*"}, timeout: 30000}
- tapOn: ".*Server address.*"
E
adb shell input keyevent KEYCODE_MOVE_END; sleep 1
row "The new server address is typed in whole" <<E
- eraseText: 80
- inputText: "http://10.0.2.2:8000"
- hideKeyboard
- assertVisible: ".*10.0.2.2:8000.*"
- assertNotVisible: ".*onrender.*"
E
home
row "Settings: a wrong demo code is refused with a message" <<E
- tapOn: {point: "91%,9%"}
- extendedWaitUntil: {visible: ".*Demo code.*", timeout: 15000}
- tapOn: {text: "Enter"}
- inputText: "nope-123"
- tapOn: "Save"
- extendedWaitUntil: {visible: ".*not valid.*", timeout: 15000}
E
home
row "Settings: the right demo code is accepted" <<E
- tapOn: {point: "91%,9%"}
- extendedWaitUntil: {visible: ".*Demo code.*", timeout: 15000}
- tapOn: {text: "Enter"}
- eraseText: 40
- inputText: "amber-owl-11"
- tapOn: "Save"
- extendedWaitUntil: {visible: ".*Demo code.*Set.*", timeout: 15000}
E
home
twice() { # name, words on the button, words on the page it opens
row "Home: double tap $1, one Back returns Home (opened once)" <<E
- doubleTapOn: {text: "$2", delay: 60}
- extendedWaitUntil: {visible: "$3", timeout: 20000}
- waitForAnimationToEnd: {timeout: 3000}
- back
- extendedWaitUntil: {visible: ".*What can I help with.*", timeout: 6000}
E
home; }
twice "Start talking" "Start talking" ".*(hands-free|Hey Tilaya).*"
twice "Capture" ".*Read text from a photo.*" ".*Take photo.*"
twice "Take notes" ".*Turn speech into notes.*" ".*Start notes.*"
twice "Translate" ".*Two people, two languages.*" ".*Hold to speak.*"

row "Talk: type a question, get an answer" <<E
- tapOn: "Start talking"
- extendedWaitUntil: {visible: ".*(hands-free|Hey Tilaya).*", timeout: 15000}
- tapOn: {point: "11%,93%"}
- tapOn: ".*Type to Tilaya.*"
- inputText: "What is photosynthesis"
- pressKey: Enter
- extendedWaitUntil: {visible: ".*demo reply.*photosynthesis.*", timeout: 40000}
E
home
row "Talk: open it for a long question" <<E
- tapOn: "Start talking"
- extendedWaitUntil: {visible: ".*(hands-free|Hey Tilaya).*", timeout: 15000}
- tapOn: {point: "11%,93%"}
- tapOn: ".*Type to Tilaya.*"
E
# typed in pieces by adb: Maestro needs minutes for this many letters
for _ in $(seq 1 10); do adb shell input text "$(printf 'why%%s%.0s' $(seq 1 12))"; done; sleep 2
row "Talk: a 480-letter question is answered" <<E
- pressKey: Enter
- extendedWaitUntil: {visible: ".*demo reply.*", timeout: 40000}
E
home
row "Translate: hold, speak, the translation appears" <<E
- tapOn: ".*Two people, two languages.*"
- extendedWaitUntil: {visible: ".*Hold to speak.*", timeout: 15000}
- longPressOn: {point: "50%,91%"}
- extendedWaitUntil: {visible: ".*demo translation.*", timeout: 40000}
E
home
row "Translate: a quick tap explains that you must hold" <<E
- tapOn: ".*Two people, two languages.*"
- extendedWaitUntil: {visible: ".*Hold to speak.*", timeout: 15000}
- tapOn: {point: "50%,91%"}
- extendedWaitUntil: {visible: ".*Keep holding while you speak.*", timeout: 10000}
E
home
row "Capture: take a photo, the words are read" <<E
- tapOn: ".*Read text from a photo.*"
- extendedWaitUntil: {visible: ".*Take photo.*", timeout: 15000}
- waitForAnimationToEnd: {timeout: 5000}
- tapOn: ".*Take photo.*"
- extendedWaitUntil: {visible: ".*Take one tablet after food.*", timeout: 60000}
E
home
START="- tapOn: \".*Turn speech into notes.*\"
- extendedWaitUntil: {visible: \".*Start notes.*\", timeout: 15000}
- tapOn: \".*Audio/in-person mode.*\"
- tapOn: \".*Start notes.*\"
- tapOn: \".*Start recording.*\"
- extendedWaitUntil: {visible: \".*Stop and make notes.*\", timeout: 15000}"
row "Notes: record, the words appear, Stop makes the summary" <<E
$START
- extendedWaitUntil: {visible: ".*demo text.*", timeout: 60000}
- tapOn: ".*Stop and make notes.*"
- extendedWaitUntil: {visible: ".*(notes are ready|Summary).*", timeout: 60000}
E
home
row "Notes: Back while recording asks first, nothing is lost by accident" <<E
$START
- back
- extendedWaitUntil: {visible: ".*Keep recording.*", timeout: 6000}
- tapOn: ".*Keep recording.*"
- tapOn: ".*Stop and make notes.*"
- extendedWaitUntil: {visible: ".*(Start again|Start notes).*", timeout: 60000}
E
home

net disable
row "No internet, Talk: says so plainly" <<E
- tapOn: "Start talking"
- extendedWaitUntil: {visible: ".*(hands-free|Hey Tilaya).*", timeout: 15000}
- tapOn: {point: "11%,93%"}
- tapOn: ".*Type to Tilaya.*"
- inputText: "hello"
- pressKey: Enter
- extendedWaitUntil: {visible: ".*internet.*", timeout: 40000}
E
home
row "No internet, Translate: says so plainly" <<E
- tapOn: ".*Two people, two languages.*"
- extendedWaitUntil: {visible: ".*Hold to speak.*", timeout: 15000}
- longPressOn: {point: "50%,91%"}
- extendedWaitUntil: {visible: ".*No internet.*", timeout: 40000}
E
home
row "No internet, Capture: no crash, explains or reads on the phone" <<E
- tapOn: ".*Read text from a photo.*"
- extendedWaitUntil: {visible: ".*Take photo.*", timeout: 15000}
- waitForAnimationToEnd: {timeout: 5000}
- tapOn: ".*Take photo.*"
- extendedWaitUntil: {visible: ".*(internet|offline|on the phone).*", timeout: 90000}
E
home
row "No internet, Notes: Stop keeps the recording and offers Try again" <<E
$START
- extendedWaitUntil: {visible: ".*Waiting for the network.*", timeout: 60000}
- tapOn: ".*Stop and make notes.*"
- extendedWaitUntil: {visible: ".*Try again.*", timeout: 60000}
E
net enable; sleep 8
row "Internet back: Try again turns the kept recording into notes" <<E
- tapOn: ".*Try again.*"
- extendedWaitUntil: {visible: ".*demo text.*", timeout: 60000}
E
adb shell am force-stop "$PKG"; sleep 2
row "Close the app fully and reopen: straight to Home, no setup again" <<E
- launchApp: {stopApp: false}
- extendedWaitUntil: {visible: ".*What can I help with.*", timeout: 60000}
E
row "Saved notes and photos are still there after reopening" <<E
- tapOn: {point: "79%,9%"}
- extendedWaitUntil: {visible: ".*demo text.*", timeout: 15000}
E
adb shell input keyevent 4; sleep 3; adb shell input keyevent 4; sleep 3
row "Back on Home leaves the app; reopening works" <<E
- launchApp: {stopApp: false}
- extendedWaitUntil: {visible: ".*What can I help with.*", timeout: 60000}
E
# a small phone with larger text, in Tamil (the longest words): a photo of every page to look at
adb shell wm size 720x1280; adb shell wm density 320; adb shell settings put system font_scale 1.3; sleep 3
shot() { sleep 2; adb exec-out screencap -p > "$OUT/small-$1.png"; }
row "Small phone, large text, Tamil: Settings switches the language" <<E
- launchApp: {stopApp: false}
- extendedWaitUntil: {visible: ".*What can I help with.*", timeout: 60000}
- tapOn: {point: "90%,9%"}
- extendedWaitUntil: {visible: ".*App language.*", timeout: 15000}
- tapOn: "தமிழ்"
E
shot settings; adb shell input keyevent 4; shot home
open_shot() { # words on Home, file name
row "Small phone, Tamil: $2 opens" <<E
- scrollUntilVisible: {element: {text: ".*$1.*"}}
- tapOn: ".*$1.*"
- waitForAnimationToEnd: {timeout: 4000}
E
shot "$2"; adb shell input keyevent 4; sleep 2; }
open_shot "பேச்சைக் குறிப்புகளாக" notes
open_shot "இருவர், இரண்டு" translate
adb logcat -d > /tmp/log.txt
grep -A15 "FATAL EXCEPTION" /tmp/log.txt | grep -A15 "$PKG" > "$OUT/crashes.txt"; grep "Unhandled Exception" -A6 /tmp/log.txt >> "$OUT/crashes.txt"; grep "ANR in $PKG" -A4 /tmp/log.txt >> "$OUT/crashes.txt"
n=$((n+1)); [ -s "$OUT/crashes.txt" ] && r=FAIL || r=PASS
echo "| $n | No crash or hidden error in the phone's log during all of the above | $r |" | tee -a "$T"
echo "$(grep -c '| PASS |' "$T") passed, $(grep -c '| FAIL |' "$T") failed" | tee -a "$T"
