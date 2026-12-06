#!/usr/bin/env bash
# Takes the store screenshots on a running emulator: installs the debug APK, loads the invented demo diary
# (DemoActivity), and photographs the eight store screens in Ukrainian and in English into
# fastlane/.../phoneScreenshots, in the order people see them: Today, adding food, foods, history and charts,
# weight, Today at night (the default Beeswax and Spruce themes), the themes, About.
# Then, for review only (review/, never in the store): a narrow phone with a large (1.3) and the largest (2.0) font,
# an unfolded phone, and a tablet by day, at night and held sideways.
#   bash scripts/screenshots/shoot.sh path/to/app-fdroid-debug.apk
set -euo pipefail
APK="$1"; PKG=ua.tarilka; HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$HERE/../.."
TMP="$(mktemp -d)"

adb install -r "$APK" >/dev/null
# A tidy status bar: fixed clock, full battery, no notifications.
adb shell settings put global sysui_demo_allowed 1
# 24-hour time, so the clock reads 14:05 in English too
adb shell settings put system time_12_24 24
demo() { adb shell am broadcast -a com.android.systemui.demo -e command "$@" >/dev/null; }
demo enter; demo clock -e hhmm 1405; demo battery -e level 100 -e plugged false
demo network -e wifi show -e level 4; demo network -e mobile show -e level 4; demo notifications -e visible false

tap() {
  for i in 1 2 3 4 5; do
    adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
    adb pull /sdcard/ui.xml "$TMP/ui.xml" >/dev/null 2>&1 || true
    if XY=$(python3 "$HERE/find.py" "$TMP/ui.xml" "$1"); then adb shell input tap $XY; sleep 2; return 0; fi
    sleep 2
  done
  echo "::error::'$1' not found on screen"; adb exec-out screencap -p > "$TMP/missing.png"; return 1
}
shot() { sleep 2; adb exec-out screencap -p > "$OUT/$1.png"; echo "shot $LANG_DIR/$1"; }
# A screen up; UP_DY smaller for the large-font review, where a full swipe can skip a whole section
up() { adb shell input swipe 540 1900 540 $((1900 - ${UP_DY:-1000})) 800; sleep 2; }
# Scrolls until the label is on screen, then brings it up near the top.
to_top() {  # label [target y]
  local TARGET="${2:-380}"
  # The options are long: with a large font a short swipe needs many steps to reach the end
  for i in $(seq 1 ${MAX_UP:-15}); do
    # A failed dump must not leave the previous screen's file behind: that looks like scrolling that never moves
    adb shell rm -f /sdcard/ui.xml >/dev/null 2>&1 || true; rm -f "$TMP/ui.xml"
    DUMP_OUT="$(adb shell uiautomator dump /sdcard/ui.xml 2>&1 || true)"
    adb pull /sdcard/ui.xml "$TMP/ui.xml" >/dev/null 2>&1 || true
    if XY=$(python3 "$HERE/find.py" "$TMP/ui.xml" "$1"); then
      Y=${XY#* }
      # Found low on the screen: drag it up to the target (never down, a drag from the top edge opens the shade)
      if [ "$Y" -gt $((TARGET + 40)) ]; then adb shell input swipe 540 "$Y" 540 "$TARGET" 900; fi
      sleep 2; return 0
    fi
    up
  done
  # What the screen showed, for the person reading the log: the picture and the texts it had
  adb exec-out screencap -p > "$OUT/missing.png" || true
  grep -o 'text="[^"]\{1,40\}' "$TMP/ui.xml" | head -40 || true
  echo "last dump said: $DUMP_OUT"
  echo "app process: $(adb shell pidof $PKG || echo none)"
  adb logcat -d -t 80 '*:W' | grep -v -E 'uiautomator|chatty' | tail -40 || true
  echo "::error::'$1' not found while scrolling"; return 1
}
# The keyboard, if a search box opened it, is not part of the picture.
no_keyboard() {
  # Read first, then look: grep -q on a pipe can end it early, and pipefail would turn that into a failure
  local IM; IM="$(adb shell dumpsys input_method || true)"
  case "$IM" in *mInputShown=true*) adb shell input keyevent KEYCODE_BACK ;; esac
  sleep 1; return 0
}
start_app() { adb shell am force-stop $PKG; adb shell am start -W -n $PKG/.ui.MainActivity >/dev/null; sleep 6; }

run() {
  local LOCALE="$1"; LANG_DIR="$2"; local WEIGHT="$3" FOODS="$4" HISTORY="$5" OPTIONS="$6" DAY_THEME="$7" BREAKFAST="$8" ADD="$9" ABOUT="${10}" TODAY="${11}"
  OUT="$ROOT/fastlane/metadata/android/$LANG_DIR/images/phoneScreenshots"
  rm -rf "$OUT"; mkdir -p "$OUT"
  adb shell am force-stop $PKG
  # The whole phone in this language, as people have it (a restart of the Android framework).
  adb root >/dev/null; sleep 3
  adb shell "setprop persist.sys.locale $LOCALE; setprop ctl.restart zygote"
  sleep 10; adb wait-for-device
  for i in $(seq 1 60); do [ "$(adb shell getprop sys.boot_completed | tr -d '\r')" = 1 ] && break; sleep 3; done
  sleep 15
  demo enter; demo clock -e hhmm 1405; demo notifications -e visible false
  adb shell am start -W -n $PKG/.DemoActivity >/dev/null
  sleep 6
  # Opened again, so the chosen language is surely applied everywhere.
  adb shell cmd uimode night no >/dev/null; start_app
  shot 01_home
  # Adding to breakfast (its "Add" is the first one on screen once breakfast is near the top)
  to_top "$BREAKFAST"; tap "$ADD"; sleep 2; no_keyboard; shot 02_add
  adb shell input keyevent KEYCODE_BACK; sleep 2; start_app
  tap "$FOODS"; shot 03_foods
  tap "$TODAY"; tap "$HISTORY"; sleep 3; adb shell input swipe 540 1900 540 1300 600; sleep 2; shot 04_history
  adb shell input keyevent KEYCODE_BACK; sleep 2
  tap "$WEIGHT"; shot 05_weight
  # The same day at night: the app follows the phone, in the Spruce theme
  adb shell cmd uimode night yes >/dev/null; start_app
  shot 06_home_night
  adb shell cmd uimode night no >/dev/null; start_app
  # The whole "Appearance" section, its title just below the status bar; then About
  tap "$OPTIONS"; to_top "$DAY_THEME" 500; shot 07_themes
  to_top "$ABOUT" 380; shot 08_options
}

# For review: how the app holds up on a narrow phone with a large font, an unfolded phone and a tablet.
review() {
  local OPTIONS="$1" HISTORY="$2" DAY_THEME="$3" WEIGHT="$4" FOODS="$5"
  OUT="$ROOT/review"; rm -rf "$OUT"; mkdir -p "$OUT"
  adb shell settings put system font_scale 1.3; adb shell wm density 480   # about 360 dp wide
  UP_DY=450; MAX_UP=40
  start_app; shot narrow_big_font_home; to_top "$HISTORY" 1200 || true; tap "$HISTORY" || true; sleep 3; shot narrow_big_font_history
  # The options are long; short swipes stall around the protection card in the emulator, a longer one does not.
  # It cannot skip the title: the visible part of the screen is taller than the swipe.
  adb shell input keyevent KEYCODE_BACK; sleep 2; tap "$OPTIONS" || true; UP_DY=900 to_top "$DAY_THEME" 600 || true; shot narrow_big_font_themes
  adb shell cmd uimode night yes >/dev/null; start_app; shot narrow_big_font_home_night
  adb shell cmd uimode night no >/dev/null
  # The largest font Android 14 offers: the tab names must still fit
  adb shell settings put system font_scale 2.0; start_app; shot narrow_font_2x_home
  tap "$OPTIONS" || true; shot narrow_font_2x_options
  UP_DY=1000; MAX_UP=15
  # An unfolded phone (about 670 dp): the rail at the side, one column
  adb shell settings put system font_scale 1.0; adb shell wm size 1768x2208; adb shell wm density 420
  start_app; shot unfolded_home; tap "$OPTIONS" || true; shot unfolded_options
  # A 10-inch tablet: the rail and two columns, by day and at night
  adb shell wm size 1600x2560; adb shell wm density 320
  start_app; shot tablet_home
  tap "$WEIGHT" || true; shot tablet_weight
  tap "$FOODS" || true; no_keyboard; shot tablet_foods
  tap "$OPTIONS" || true; shot tablet_options
  adb shell cmd uimode night yes >/dev/null; start_app; shot tablet_home_night
  tap "$OPTIONS" || true; shot tablet_options_night
  adb shell cmd uimode night no >/dev/null
  # A tablet held sideways
  adb shell wm size 2560x1600; start_app; shot tablet_landscape_home
  adb shell wm size reset; adb shell wm density reset
}

s() { grep -o "name=\"$2\">[^<]*" "$ROOT/app/src/main/res/$1/strings.xml" | cut -d'>' -f2; }

run uk-UA uk Вага Продукти "$(s values-uk history_title)" "$(s values-uk tab_options)" "$(s values-uk day_theme)" "$(s values-uk meal_breakfast)" "$(s values-uk add)" "$(s values-uk about)" "$(s values-uk tab_today)"
run en-US en-US Weight Foods "$(s values history_title)" "$(s values tab_options)" "$(s values day_theme)" "$(s values meal_breakfast)" "$(s values add)" "$(s values about)" "$(s values tab_today)"
LANG_DIR=review review "$(s values tab_options)" "$(s values history_title)" "$(s values day_theme)" "$(s values tab_weight)" "$(s values tab_foods)"
