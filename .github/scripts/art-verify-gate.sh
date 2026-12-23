#!/usr/bin/env bash
# VET GUIDE ART verify gate (fix331 batch D).
#
# Launcher smoke sirf launcher par load honay wali classes dekhta hai; feature
# class (misal VgFix171) load hi nahi hoti, is liye VerifyError smoke se
# nikal jata hai. Ye gate install ke baad ART se package ki SAARI classes
# verify karwata hai:
#
#   adb shell cmd package compile -m verify -f <package>
#
# compiler-filter=verify par dex2oat har dex ki har class ART verifier se
# guzarta hai, class launcher par load ho ya na ho. Compile ke doran logcat
# stream capture hota hai (ring buffer wrap se early lines na khoyein).
# Logcat ya compile output mein in mein se kuch mile to gate FAIL:
#   Verification failed | VerifyError | Rejecting class | Failed to verify
# Compile command fail ho, "Success" na aaye, ya package installed na ho to
# bhi FAIL (fail closed: saboot na mile to PASS nahi).
#
# Usage: art-verify-gate.sh [package] [output-dir]
#   package    default com.vetguide.copy
#   output-dir default test-results
# Exit 0 = gate PASS (koi verification failure nahi), 1 = gate FAIL.
# Outputs in output-dir: verify-logcat.txt, verify-compile.log,
# verify-failures.txt (sirf failure lines, khaali ho to PASS ki taraf).
set -u

PKG="${1:-com.vetguide.copy}"
OUT="${2:-test-results}"
mkdir -p "$OUT"
PATTERN='Verification failed|VerifyError|Rejecting class|Failed to verify'

echo "ART verify gate: package=$PKG"

if ! adb get-state >/dev/null 2>&1; then
  echo "::error::ART verify gate FAIL: no adb device/emulator available."
  exit 1
fi

if ! adb shell pm path "$PKG" 2>/dev/null | grep -q '^package:'; then
  echo "::error::ART verify gate FAIL: package $PKG is not installed; nothing was verified."
  exit 1
fi

# Bara logcat buffer + stream capture, taake compile ki lines ring buffer
# wrap honay se ghayab na hon.
adb logcat -G 64M >/dev/null 2>&1 || true
adb logcat -c >/dev/null 2>&1 || true
: > "$OUT/verify-logcat.txt"
adb logcat -v threadtime > "$OUT/verify-logcat.txt" 2>/dev/null &
LOGCAT_PID=$!
sleep 1

echo "Running: adb shell cmd package compile -m verify -f $PKG"
timeout 1500 adb shell cmd package compile -m verify -f "$PKG" > "$OUT/verify-compile.log" 2>&1
COMPILE_RC=$?
cat "$OUT/verify-compile.log"

sleep 2
kill "$LOGCAT_PID" >/dev/null 2>&1 || true
wait "$LOGCAT_PID" 2>/dev/null || true

# Stream khaali reh gaya ho (logcat start na hua ho) to dump se bhar do.
if [ ! -s "$OUT/verify-logcat.txt" ]; then
  adb logcat -d > "$OUT/verify-logcat.txt" 2>/dev/null || true
fi

grep -E "$PATTERN" "$OUT/verify-logcat.txt" "$OUT/verify-compile.log" 2>/dev/null \
  | sed 's/^[^:]*://' > "$OUT/verify-failures.txt" || true
FAIL_COUNT="$(grep -c . "$OUT/verify-failures.txt" || true)"

if [ "$FAIL_COUNT" -gt 0 ]; then
  echo "::error::ART verify gate FAIL: $FAIL_COUNT verification failure line(s) for $PKG. APK must not ship."
  cat "$OUT/verify-failures.txt"
  exit 1
fi

if [ "$COMPILE_RC" -ne 0 ]; then
  echo "::error::ART verify gate FAIL: compile command exited $COMPILE_RC; verification not proven."
  exit 1
fi

if ! grep -q 'Success' "$OUT/verify-compile.log"; then
  echo "::error::ART verify gate FAIL: compile output has no 'Success'; verification not proven."
  exit 1
fi

echo "ART verify gate PASS: compile -m verify Success, zero verification failures in logcat."
exit 0
