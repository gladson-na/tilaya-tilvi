#!/usr/bin/env bash
# Run from the app folder after `flutter create --platforms=windows .`
# Adds the shortcut hook (up to 5 keys), the typing channel and the screen-box grab to the Windows runner.
set -euo pipefail
R=windows/runner
cp native/windows/hotkey.h native/windows/hotkey.cpp "$R/"
sed -i 's/#include "flutter_window.h"/#include "flutter_window.h"\n#include "hotkey.h"/' "$R/flutter_window.cpp"
sed -i 's/RegisterPlugins(flutter_controller_->engine());/RegisterPlugins(flutter_controller_->engine());\n  tilda::RegisterHotkey(flutter_controller_->engine()->messenger());/' "$R/flutter_window.cpp"
sed -i 's/"flutter_window.cpp"/"flutter_window.cpp"\n  "hotkey.cpp"/' "$R/CMakeLists.txt"
grep -c "RegisterHotkey" "$R/flutter_window.cpp"
grep -c "hotkey.cpp" "$R/CMakeLists.txt"
# Tilaya's own name and logo on the window and the taskbar. ProductName stays: Windows names the app's data folder after it.
cp native/icons/app_icon.ico "$R/resources/app_icon.ico"
sed -i 's/L"tilda_app"/L"Tilaya"/' "$R/main.cpp"
sed -i '/"FileDescription"/s/tilda_app/Tilaya/' "$R/Runner.rc"
grep -c 'L"Tilaya"' "$R/main.cpp"
grep -c '"FileDescription", "Tilaya"' "$R/Runner.rc"
