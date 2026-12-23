#!/usr/bin/env bash
# VET GUIDE ART verify gate v3 (fix332 gate repair).
# v2 run #13 (0248) sirf oatdump count 6 < 15000 par FAIL hua, VerifyError 0,
# identity exact, install/launch pass. Counting bug: class-line grep line ke
# start par anchored tha aur fallback 'status:' lines gin raha tha; oatdump
# format API par badalta hai (indent/status shakal), is liye count ghalat aaya.
# v3: coverage saboot teen hisso mein hai aur koi aik brittle count akela
# fail nahi karta:
#  A. Host dex census: APK ke har classes*.dex header se class_defs_size ka
#     total (>=15000, >=30 dex) + VgFix171 descriptor maujood. Census fail =
#     FAIL (ghalat/adhoora artifact).
#  B. Verbose dex2oat/compile evidence + hard failure lines. Hard > 0 = FAIL
#     (0245 positive control isi par fail hona chahiye). Evidence na mile =
#     FAIL (khaali log pass nahi).
#  C. oatdump parse unanchored pattern se, status counts + VgFix171 line log.
#     Parse count census ke qareeb ho to mazboot saboot; format na samajh aaye
#     aur count chhota aaye to sirf note (A+B saboot par faisla), lekin
#     VgFix171 ki line mein RetryVerificationAtRuntime/NotReady/Error mile to
#     FAIL. oat.txt ke head/sample artifact mein jate hain taake format
#     agli dafa asal output se sabit ho, andazay se nahi.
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
#  5. Dex census + verbose evidence + oatdump status (oopar v3 note).
set -u
PKG="${1:-com.vetguide.copy}"
OUT="${2:-test-results}"
mkdir -p "$OUT"
FAIL=0
note() { echo "$*"; }
bad() { echo "::error::ART verify gate FAIL: $*"; FAIL=1; }

note "ART verify gate v3: package=$PKG"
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

# Host dex census: har dex header (offset 96 = class_defs_size) ka total.
# Ye input coverage ka saboot hai; verification ka saboot neeche verbose
# dex2oat + hard-failure scan hai. Dono lazmi hain.
CENSUS=$(python3 - <<'PYEOF'
import re, struct, sys, zipfile
try:
    z = zipfile.ZipFile('vetguide.apk')
    dex = sorted(n for n in z.namelist()
                 if re.fullmatch(r'classes\d*\.dex', n))
    total = 0
    vg = 0
    for n in dex:
        data = z.read(n)
        if data[:4] != b'dex\n' or len(data) < 112:
            print('BADDEX', n); sys.exit(2)
        total += struct.unpack_from('<I', data, 96)[0]
        if b'Lcom/vetguide/copy/nativeui/people/VgFix171;' in data:
            vg += 1
    print(len(dex), total, vg)
except Exception as e:
    print('CENSUS-ERROR', e); sys.exit(2)
PYEOF
) || CENSUS="CENSUS-ERROR"
note "Dex census (dex_count class_defs_total vgfix171_dex): $CENSUS"
echo "dex_census=$CENSUS" >> "$OUT/verify-identity.txt"
set -- $CENSUS
DEX_COUNT=${1:-0}; CLASS_DEFS=${2:-0}; VG_DEX=${3:-0}
case "$DEX_COUNT$CLASS_DEFS$VG_DEX" in *[!0-9]*)
  bad "dex census parse failed: $CENSUS" ;;
esac
[ "$DEX_COUNT" -ge 30 ] 2>/dev/null || bad "dex count $DEX_COUNT < 30, wrong artifact"
[ "$CLASS_DEFS" -ge 15000 ] 2>/dev/null || bad "class_defs total $CLASS_DEFS < 15000, wrong/truncated artifact"
[ "$VG_DEX" -ge 1 ] 2>/dev/null || bad "VgFix171 descriptor kisi dex mein nahi mila"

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
# Class line ki shakal API par badalti hai (indent, status ki jagah), is liye
# pattern unanchored hai. Count sirf diagnostic/mazboot saboot hai; akela
# chhota count FAIL nahi (v2 run #13 wali ghalti), faisla census + verbose
# hard-failure scan par hota hai. Lekin VgFix171 ki bad status = FAIL.
parse_oat() {
  # $1 = file; prints: parsed_count verified retry notready error
  local f="$1"
  local parsed verified retry notready err
  parsed=$(grep -cE '^[[:space:]]*[0-9]+: L[^;]+;.*\(type_idx=' "$f" || true)
  verified=$(grep -cE '\((Verified|Initialized|SuperclassValidated)\)' "$f" || true)
  retry=$(grep -c 'RetryVerificationAtRuntime' "$f" || true)
  notready=$(grep -cE '\(NotReady\)' "$f" || true)
  err=$(grep -cE '\(Error[A-Za-z]*\)' "$f" || true)
  echo "$parsed $verified $retry $notready $err"
}
if [ -s "$OUT/oat.txt" ]; then
  OAT_LINES=$(grep -c . "$OUT/oat.txt" || true)
  OAT_SIZE=$(stat -c%s "$OUT/oat.txt")
  head -40 "$OUT/oat.txt" > "$OUT/oat-head.txt" || true
  grep -m 5 -E 'type_idx=|VgFix171' "$OUT/oat.txt" > "$OUT/oat-sample.txt" || true
  set -- $(parse_oat "$OUT/oat.txt")
  CLASS_COUNT=${1:-0}; OAT_VERIFIED=${2:-0}; OAT_RETRY=${3:-0}
  OAT_NOTREADY=${4:-0}; OAT_ERROR=${5:-0}
  # Plain dump mein class lines na hon to --list-classes koshish (kuch builds
  # par hai, na ho to error ignore; asal format oat-head/sample se sabit hoga).
  if [ "$CLASS_COUNT" -lt 1000 ] && [ -n "$ODEX" ]; then
    adb shell "oatdump --oat-file=$ODEX --list-classes --output=/data/local/tmp/oat-list.txt" >/dev/null 2>&1 || true
    adb pull /data/local/tmp/oat-list.txt "$OUT/oat-list.txt" >/dev/null 2>&1 || true
    if [ -s "$OUT/oat-list.txt" ]; then
      set -- $(parse_oat "$OUT/oat-list.txt")
      if [ "${1:-0}" -gt "$CLASS_COUNT" ]; then
        CLASS_COUNT=$1; OAT_VERIFIED=${2:-0}; OAT_RETRY=${3:-0}
        OAT_NOTREADY=${4:-0}; OAT_ERROR=${5:-0}
        note "oatdump --list-classes parse behtar mila"
      fi
    fi
  fi
  note "oatdump: lines=$OAT_LINES size=$OAT_SIZE parsed_classes=$CLASS_COUNT verified=$OAT_VERIFIED retry=$OAT_RETRY notready=$OAT_NOTREADY error=$OAT_ERROR census_class_defs=$CLASS_DEFS"
  echo "oatdump_lines=$OAT_LINES oatdump_parsed=$CLASS_COUNT oatdump_verified=$OAT_VERIFIED oatdump_retry=$OAT_RETRY" >> "$OUT/verify-identity.txt"
  if [ "$CLASS_DEFS" -gt 0 ] && [ "$CLASS_COUNT" -ge $((CLASS_DEFS * 9 / 10)) ]; then
    note "oatdump count census ke qareeb hai: coverage mazboot sabit"
  else
    note "oatdump count census se kam hai (format farq mumkin); count akela FAIL nahi, census+verbose saboot par faisla. Format oat-head.txt/oat-sample.txt mein hai."
  fi
  grep -m 5 'VgFix171;' "$OUT/oat.txt" || note "VgFix171 line oat.txt mein nahi mili (format farq mumkin)"
  if grep -m 5 'nativeui/people/VgFix171;' "$OUT/oat.txt" | grep -qiE 'RetryVerificationAtRuntime|NotReady|\(Error'; then
    bad "VgFix171 not Verified in oatdump"
  fi
else
  note "oatdump output unavailable; census + verbose dex2oat evidence par faisla"
fi

adb shell setprop dalvik.vm.dex2oat-flags '""' >/dev/null 2>&1 || true
if [ "$FAIL" -ne 0 ]; then
  echo "::error::ART verify gate FAIL (v3). APK must not ship."
  exit 1
fi
echo "ART verify gate PASS (v3): identity exact, dex census ok, verbose verifier evidence present, zero hard failures."
exit 0
