#!/usr/bin/env bash
# VET GUIDE APK emulator smoke test: install, launch, screenshots, UI dump, logcat, crash check.
set -uo pipefail
PKG="com.vetguide.copy"
OUT="test-results"
mkdir -p "$OUT"
REPORT="$OUT/report.md"
: > "$REPORT"
log() { echo "$*" | tee -a "$REPORT"; }

log "# VET GUIDE emulator smoke test"
log "- Package: $PKG"
log "- Android: $(adb shell getprop ro.build.version.release | tr -d '\r') (API $(adb shell getprop ro.build.version.sdk | tr -d '\r'))"
log "- Device ABIs: $(adb shell getprop ro.product.cpu.abilist | tr -d '\r')"

adb logcat -c || true

log ""
log "## Install"
if adb install -r -g vetguide.apk 2>&1 | tee "$OUT/install.log"; then
  log "- Install: PASS"
else
  log "- Install: FAIL (see install.log; ARM-only native libs may need the Play Store image ARM translation)"
  adb logcat -d > "$OUT/logcat.txt" || true
  exit 1
fi

log ""
log "## ART verify gate (all classes, before launch)"
# Launcher smoke feature classes load nahi karta, is liye VerifyError wahan
# nahi pakra jata. Gate ART se saari classes verify karwata hai; FAIL ho to
# workflow yahin rukta hai aur APK ship nahi hota. Pipe nahi lagaya taake
# gate ka exit code tee ke peeche na chhupe.
bash .github/scripts/art-verify-gate.sh "$PKG" "$OUT" > "$OUT/art-verify-gate.log" 2>&1
GATE_RC=$?
cat "$OUT/art-verify-gate.log"
if [ "$GATE_RC" -eq 0 ]; then
  log "- ART verify gate: PASS (compile -m verify, zero verification failures)"
else
  log "- ART verify gate: FAIL (see art-verify-gate.log and verify-failures.txt)"
  log ""
  log "### Verification failures"
  cat "$OUT/verify-failures.txt" >> "$REPORT" 2>/dev/null || true
  adb logcat -d > "$OUT/logcat.txt" || true
  cat "$REPORT"
  exit 1
fi

log ""
log "## Launch"
ACTIVITY="$(adb shell cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.LAUNCHER "$PKG" | tail -1 | tr -d '\r')"
log "- Launcher activity: $ACTIVITY"
adb shell am start -n "$ACTIVITY" 2>&1 | tee "$OUT/launch.log"

shot() {
  adb exec-out screencap -p > "$OUT/$1.png" || true
  adb shell uiautomator dump /sdcard/window_dump.xml >/dev/null 2>&1 || true
  adb pull /sdcard/window_dump.xml "$OUT/$1-ui.xml" >/dev/null 2>&1 || true
}
sleep 8;  shot 01-after-launch
sleep 12; shot 02-after-20s
# One safe tap in the middle of the screen, then Back, to catch dead-end/crash on first interaction.
adb shell input tap 540 1200 || true
sleep 4;  shot 03-after-tap
adb shell input keyevent 4 || true
sleep 3;  shot 04-after-back

PID="$(adb shell pidof "$PKG" | tr -d '\r')"
adb logcat -d > "$OUT/logcat.txt" || true
CRASHES="$(grep -c -E 'FATAL EXCEPTION|AndroidRuntime.*Process: com.vetguide' "$OUT/logcat.txt" || true)"

log ""
log "## Result"
log "- App process PID: ${PID:-none}"
log "- Fatal crash lines in logcat: $CRASHES"
if [ -n "$PID" ] && [ "$CRASHES" -eq 0 ]; then
  log "- Smoke test: PASS (app installed, launched, stayed alive, no fatal crash)"
  cat "$REPORT"
  exit 0
else
  log "- Smoke test: FAIL (app not running or fatal crash found; see logcat.txt and screenshots)"
  grep -A 15 -E 'FATAL EXCEPTION' "$OUT/logcat.txt" | head -60 >> "$REPORT" || true
  cat "$REPORT"
  exit 1
fi
