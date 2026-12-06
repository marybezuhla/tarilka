#!/usr/bin/env bash
# Temporary probe: on a small, slow emulator, each app's latest release: install, cold start time, memory,
# crashes, the first screen and its accessibility tree, the same at the largest font.
set -uo pipefail
OUT=/tmp/out; mkdir -p "$OUT"; adb root >/dev/null; sleep 3
for dir in /tmp/apks/*; do
  r=$(basename "$dir"); apk=$(ls "$dir"/*.apk 2>/dev/null | head -1); [ -n "$apk" ] || continue
  o="$OUT/$r"; mkdir -p "$o"
  echo "=== $r"
  before=$(adb shell pm list packages -3 | sort)
  adb install -r -g "$apk" > "$o/install.txt" 2>&1; cat "$o/install.txt"
  pkg=$(comm -13 <(echo "$before") <(adb shell pm list packages -3 | sort) | head -1 | tr -d '\r' | sed 's/^package://')
  [ -n "$pkg" ] || { echo "not installed"; continue; }
  echo "$pkg" > "$o/package.txt"
  act=$(adb shell cmd package resolve-activity --brief -c android.intent.category.LAUNCHER "$pkg" | tail -1 | tr -d '\r')
  adb logcat -c
  for font in 1.0 2.0; do
    adb shell settings put system font_scale $font
    adb shell am force-stop "$pkg"; adb shell sync; adb shell 'echo 3 > /proc/sys/vm/drop_caches' 2>/dev/null || true
    adb shell am start -W -n "$act" > "$o/start_$font.txt" 2>&1; cat "$o/start_$font.txt" | grep -E "TotalTime|Status|Error" || true
    sleep 8
    adb exec-out screencap -p > "$o/screen_$font.png"
    adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb pull /sdcard/ui.xml "$o/ui_$font.xml" >/dev/null 2>&1 || true
  done
  adb shell settings put system font_scale 1.0
  adb shell dumpsys meminfo "$pkg" | grep -E "TOTAL PSS|TOTAL:" | head -2 > "$o/mem.txt"
  adb logcat -d -b crash > "$o/crash.txt" 2>&1
  adb logcat -d | grep -E "ANR in|FATAL EXCEPTION|has died|Process: $pkg" > "$o/anr.txt" || true
  adb shell am force-stop "$pkg"
done
