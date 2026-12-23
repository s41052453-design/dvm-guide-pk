#!/usr/bin/env bash
# VET GUIDE ART verify gate v2 (fix332 gate repair).
# v1 fail-open tha: Success != sab classes verified, grep pattern asal
# dex2oat jumlon se match nahi karta tha, verbose logging on nahi thi,
# class count reconcile nahi tha, khaali log = PASS ho jata tha.
# v2 fail-closed:
#  1. Identity: local vetguide.apk size+MD5 log, installed base.apk pull
#     karke size+MD5 exact match lazmi. Size < 100MB = FAIL (asal ~172MB).
#  2. Verbose verifier: dalvik.vm.dex2oat-flags setprop koshish, phir
#     cmd package compile -m verify -f, logcat stream capture.
#  3. Direct dex2oat cross-check pushed APK par verbose verifier ke saath.
#  4. Hard failure pattern asal jumlon par; own-package failure = FAIL.
#  5. oatdump class count >= 15000 aur VgFix171 Verified (oatdump mile to).
#     Verbose saboot na mile = FAIL, khaali log pass nahi.
set -u
PKG="${1:-com.vetguide.copy}"
OUT="${2:-test-results}"
mkdir -p "$OUT"
FAIL=0
note() { echo "$*"; }
bad() { echo "::error::ART verify gate FAIL: $*"; FAIL=1; }

note "ART verify gate v2: package=$PKG"
adb get-state >/dev/null 2>&1 || { bad "no adb device"; exit 1; }
adb shell pm path "$PKG" 2>/dev/null | grep -q '^package:' || { bad "package not installed"; exit 1; }

if [ ! -f vetguide.apk ]; then bad "vetguide.apk missing in workspace"; exit 1; fi
LOCAL_SIZE=$(stat -c%s vetguide.apk)
LOCAL_MD5=$(md5sum vetguide.apk | awk '{print $1}')
note "APK identity: size=$LOCAL_SIZE md5=$LOCAL_MD5"
echo "size=$LOCAL_SIZE md5=$LOCAL_MD5" > "$OUT/verify-identity.txt"
if [ "$LOCAL_SIZE" -lt 100000000 ]; then bad "APK size $LOCAL_SIZE < 100MB, wrong/truncated artifact"; fi
BASE_PATH=$(adb shell pm path "$PKG" | head -1 | sed 's/^package://' | tr -d '\r')
adb pull "$BASE_PATH" "$OUT/installed-base.apk" >/dev/null 2>&1 || bad "cannot pull installed base.apk"
if [ -f "$OUT/installed-base.apk" ]; then
  INST_SIZE=$(stat -c%s "$OUT/installed-base.apk")
  INST_MD5=$(md5sum "$OUT/installed-base.apk" | awk '{print $1}')
  note "Installed base.apk: size=$INST_SIZE md5=$INST_MD5"
  [ "$INST_SIZE" = "$LOCAL_SIZE" ] || bad "installed size $INST_SIZE != local $LOCAL_SIZE"
  [ "$INST_MD5" = "$LOCAL_MD5" ] || bad "installed md5 $INST_MD5 != local $LOCAL_MD5"
fi

adb root >/dev/null 2>&1 || true
sleep 2; adb wait-for-device >/dev/null 2>&1 || true
adb shell setprop dalvik.vm.dex2oat-flags '"--runtime-arg -verbose:verifier"' >/dev/null 2>&1 || true
adb logcat -G 64M >/dev/null 2>&1 || true
adb logcat -b all -c >/dev/null 2>&1 || true
: > "$OUT/verify-logcat.txt"
adb logcat -v threadtime > "$OUT/verify-logcat.txt" 2>/dev/null &
LOGCAT_PID=$!
sleep 1
timeout 1500 adb shell cmd package compile -m verify -f "$PKG" > "$OUT/verify-compile.log" 2>&1
COMPILE_RC=$?
cat "$OUT/verify-compile.log"
sleep 2
kill "$LOGCAT_PID" >/dev/null 2>&1 || true
wait "$LOGCAT_PID" 2>/dev/null || true
[ -s "$OUT/verify-logcat.txt" ] || adb logcat -d > "$OUT/verify-logcat.txt" 2>/dev/null || true
[ "$COMPILE_RC" -eq 0 ] || bad "compile exited $COMPILE_RC"
grep -q 'Success' "$OUT/verify-compile.log" || bad "compile output has no Success"

adb push vetguide.apk /data/local/tmp/vetguide-gate.apk >/dev/null 2>&1 || bad "push APK for dex2oat failed"
adb shell mkdir -p /data/local/tmp/vout >/dev/null 2>&1 || true
DEX2OAT_BIN=$(adb shell 'ls /apex/com.android.art/bin/dex2oat64 /apex/com.android.art/bin/dex2oat 2>/dev/null | head -1' | tr -d '\r')
[ -n "$DEX2OAT_BIN" ] || DEX2OAT_BIN=dex2oat
note "dex2oat binary: $DEX2OAT_BIN"
timeout 1500 adb shell "$DEX2OAT_BIN --dex-file=/data/local/tmp/vetguide-gate.apk --dex-location=/data/local/tmp/vetguide-gate.apk --oat-file=/data/local/tmp/vout/base.odex --instruction-set=x86_64 --compiler-filter=verify --runtime-arg -verbose:verifier -j4" > "$OUT/verify-dex2oat.log" 2>&1
DEX_RC=$?
note "dex2oat exit=$DEX_RC lines=$(grep -c . "$OUT/verify-dex2oat.log" || true)"
tail -20 "$OUT/verify-dex2oat.log" || true

PATTERN='Hard verification failures|Verifier rejected class|Verification failed|VerifyError|Rejecting class|failed to verify'
cat "$OUT/verify-logcat.txt" "$OUT/verify-compile.log" "$OUT/verify-dex2oat.log" 2>/dev/null \
  | grep -iE "$PATTERN" > "$OUT/verify-failures.txt" || true
FAIL_COUNT=$(grep -c . "$OUT/verify-failures.txt" || true)
note "Hard failure lines: $FAIL_COUNT"
if [ "$FAIL_COUNT" -gt 0 ]; then
  cat "$OUT/verify-failures.txt"
  bad "$FAIL_COUNT hard verification failure line(s)"
fi
grep -iE 'verification failures in.*vetguide|vetguide.*verification failures|VgFix171' \
  "$OUT/verify-logcat.txt" "$OUT/verify-dex2oat.log" 2>/dev/null > "$OUT/verify-own.txt" || true
if grep -qiE 'Hard verification failures|Verifier rejected|failed to verify' "$OUT/verify-own.txt"; then
  cat "$OUT/verify-own.txt"; bad "own-package verification failure"
fi
VERBOSE_LINES=$(cat "$OUT/verify-logcat.txt" "$OUT/verify-dex2oat.log" 2>/dev/null | grep -ciE 'verification failures in|dex2oat took|Soft verification' || true)
note "Verbose verifier evidence lines: $VERBOSE_LINES"
[ "$VERBOSE_LINES" -gt 0 ] || bad "no verbose verifier evidence; gate unproven (empty log != pass)"

ODEX=$(adb shell "ls /data/app/*/$PKG*/oat/*/base.odex 2>/dev/null | head -1" | tr -d '\r')
if [ -n "$ODEX" ]; then
  adb shell "oatdump --oat-file=$ODEX --output=/data/local/tmp/oat.txt" >/dev/null 2>&1 || true
  adb pull /data/local/tmp/oat.txt "$OUT/oat.txt" >/dev/null 2>&1 || true
fi
if [ -s "$OUT/oat.txt" ]; then
  CLASS_COUNT=$(grep -cE '^[0-9]+: L[^;]+; \(type_idx=' "$OUT/oat.txt" || true)
  [ "$CLASS_COUNT" -gt 0 ] || CLASS_COUNT=$(grep -c 'status:' "$OUT/oat.txt" || true)
  note "oatdump class count: $CLASS_COUNT"
  echo "oatdump_class_count=$CLASS_COUNT" >> "$OUT/verify-identity.txt"
  [ "$CLASS_COUNT" -ge 15000 ] || bad "oatdump class count $CLASS_COUNT < 15000, coverage unproven"
  grep -A2 'VgFix171;' "$OUT/oat.txt" | head -5 || true
  if grep -A2 'nativeui/people/VgFix171;' "$OUT/oat.txt" | grep -qiE 'RetryVerificationAtRuntime|NotReady|Error'; then
    bad "VgFix171 not Verified in oatdump"
  fi
else
  note "oatdump output unavailable; relying on verbose dex2oat evidence"
fi

adb shell setprop dalvik.vm.dex2oat-flags '""' >/dev/null 2>&1 || true
if [ "$FAIL" -ne 0 ]; then
  echo "::error::ART verify gate FAIL (v2). APK must not ship."
  exit 1
fi
echo "ART verify gate PASS (v2): identity exact, verbose verifier evidence present, zero hard failures."
exit 0
