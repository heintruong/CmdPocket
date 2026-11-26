#!/bin/bash
# CmdPocket perf harness (SPEC §2, ARCHITECTURE §12). Prints a markdown table for docs/PERF.md.
#   scripts/perf.sh [--no-build] [--runs N] [--settle S] [--idle S] [--modules all|none|windows,altTab,…] [--popover]
#   scripts/perf.sh latency [logfile]   per-event latency (keys ending in _ms, or dur=) since the last launch
# Runs the binary straight from this shell so it inherits Accessibility/Screen Recording. Settings are passed
# in the argument domain (-key value), so the user's defaults are never written; CFFIXED_USER_HOME points the
# app's home (hence its diag log) at a temp dir, so other instances' log lines can't mix in. --popover opens/closes the
# menu via Accessibility and closes it with Esc, to check that it is torn down on close.
set -euo pipefail
cd "$(dirname "$0")/.."

LOG="$HOME/Library/Logs/CmdPocket/CmdPocket.log"  # the real one, for `latency`
BIN=build/CmdPocket.app/Contents/MacOS/CmdPocket
MODULES="windows altTab finder screenshot keepAwake"

logsize() { stat -f %z "$LOG" 2>/dev/null || echo 0; }
# Log bytes written after offset $1 (whole file if it was truncated meanwhile).
newlog() {
    [ -f "$LOG" ] || return 0
    if [ "$(logsize)" -ge "$1" ]; then tail -c +$(($1 + 1)) "$LOG"; else cat "$LOG"; fi
}
median() { tr ' ' '\n' | grep . | sort -n | awk '{a[NR]=$1} END{if(NR) print (NR%2 ? a[(NR+1)/2] : (a[NR/2]+a[NR/2+1])/2)}'; }
# "<ms> <event> k=v …" → one row per event.key whose key ends in _ms or is dur: n, median, max.
latency() {
    local rows
    rows=$(awk '{for(i=3;i<=NF;i++){split($i,kv,"="); if(kv[1]~/(_ms|^dur)$/ && kv[2]~/^[0-9.]+$/) print $2"."kv[1], kv[2]}}' |
        sort -k1,1 -k2,2n |
        awk 'function out(){ if(n) printf "| %s | %d | %s | %s |\n", k, n, (n%2 ? a[(n+1)/2] : (a[n/2]+a[n/2+1])/2), a[n] }
             $1!=k{out(); k=$1; n=0} {a[++n]=$2} END{out()}')
    [ -z "$rows" ] || printf '| Event.key | n | median ms | max ms |\n|---|---|---|---|\n%s\n' "$rows"
}

NO_BUILD=0 RUNS=10 SETTLE=10 IDLE=60 MODS=all POPOVER=0
while [ $# -gt 0 ]; do
    case $1 in
        latency) awk '/ ready launch_ms=/{buf=""} {buf=buf $0 "\n"} END{printf "%s", buf}' "${2:-$LOG}" | latency; exit ;;
        --no-build) NO_BUILD=1 ;;
        --runs) RUNS=$2; shift ;;
        --settle) SETTLE=$2; shift ;;
        --idle) IDLE=$2; shift ;;
        --modules) MODS=$2; shift ;;
        --popover) POPOVER=1 ;;
        *) sed -n '2,7p' "$0"; exit 2 ;;
    esac
    shift
done

if pgrep -x CmdPocket >/dev/null; then
    echo "CmdPocket is already running: quit it first (two taps and one shared log would skew every number)." >&2
    exit 1
fi

RUNHOME=$(mktemp -d -t cmdpocket-perf)
LOG=$RUNHOME/Library/Logs/CmdPocket/CmdPocket.log
ARGS="-general.launched YES -diag.log YES"  # no first-run popover, log on
for m in $MODULES; do
    case ",$MODS," in *,all,* | *,$m,*) v=YES ;; *) v=NO ;; esac
    ARGS="$ARGS -module.$m $v"
done

[ "$NO_BUILD" = 1 ] || ./build.sh --no-install >&2
[ -x "$BIN" ] || { echo "$BIN missing: run without --no-build" >&2; exit 1; }

PID=
stop_app() {
    [ -n "$PID" ] || return 0
    kill -TERM "$PID" 2>/dev/null || true  # SIGTERM → NSApp.terminate → modules stop
    for _ in $(seq 30); do kill -0 "$PID" 2>/dev/null || break; sleep 0.1; done
    kill -KILL "$PID" 2>/dev/null || true
    wait "$PID" 2>/dev/null || true
    PID=
}
OTHERS=  # pids of CmdPocket instances we didn't launch, seen during the run
others() { OTHERS="$OTHERS $(pgrep -x CmdPocket | grep -vx "${PID:-0}" | tr '\n' ' ' || true)"; }
trap 'stop_app; rm -rf "$RUNHOME"' EXIT
trap 'exit 130' INT TERM

# Starts the app; sets PID, OFF (log offset) and LAUNCH_MS (empty if no "ready" line within 5 s).
launch() {
    OFF=$(logsize)
    # shellcheck disable=SC2086
    CFFIXED_USER_HOME=$RUNHOME "$BIN" $ARGS >/dev/null 2>&1 &
    PID=$!
    LAUNCH_MS=
    for _ in $(seq 100); do
        LAUNCH_MS=$(newlog "$OFF" | sed -n 's/.* ready launch_ms=\([0-9]*\).*/\1/p' | head -1)
        [ -n "$LAUNCH_MS" ] && return
        sleep 0.05
    done
}

TIMES=
for i in $(seq "$RUNS"); do
    launch
    if [ -z "$LAUNCH_MS" ] && [ "$MODS" != none ]; then
        echo "No 'ready launch_ms' line within 5 s (no Accessibility for this shell?). Log tail:" >&2
        newlog "$OFF" >&2
        exit 1
    fi
    TIMES="$TIMES $LAUNCH_MS"
    others
    [ "$i" = "$RUNS" ] || stop_app
done
read -r FIRST REST <<<"$TIMES"
MED=$(echo "${REST:-$FIRST}" | median)

# Idle, popover closed: CPU %, energy and wakeups from top's 2nd sample (covers the whole window).
sleep "$SETTLE"
cpu_ms() { ps -o time= -p "$PID" | awk -F'[:.]' '{print ($1 * 60 + $2) * 1000 + $3 * 10}'; }
C0=$(cpu_ms)
read -r CPU WAKE POWER <<<"$(top -l 2 -s "$IDLE" -pid "$PID" -stats pid,cpu,idlew,power |
    awk -v p="$PID" '$1 == p {gsub(/\+/, "", $3); w[++n] = $3; c = $2; e = $4} END {print c, w[n] - w[1], e}')"
CPUMS=$(($(cpu_ms) - C0))
others
# The keyboard tap runs for every key the user types, so idle numbers only count if nobody typed meanwhile.
HIDIDLE=$(ioreg -c IOHIDSystem -d 4 | awk '/HIDIdleTime/ {printf "%d", $NF / 1e9; exit}')

mem() {
    RSS=$(ps -o rss= -p "$PID" | awk '{printf "%.1f", $1 / 1024}')
    FP=$(footprint -f bytes --noCategories "$PID" 2>/dev/null | awk '/phys_footprint:/ {printf "%.1f", $2 / 1048576}')
}
mem
IDLE_RSS=$RSS IDLE_FP=$FP

if [ "$POPOVER" = 1 ]; then
    PRESSDIR=$(mktemp -d -t cmdpocket-perf)
    PRESS=$PRESSDIR/press.swift
    cat >"$PRESS" <<'EOF'
import ApplicationServices
// Presses our status item (AXExtrasMenuBar → first child) like a click; `esc` posts Esc to the app (closes its menu).
let pid = pid_t(CommandLine.arguments[1])!
if CommandLine.arguments.count > 2 {
    for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: down)?.postToPid(pid) }
    exit(0)
}
let app = AXUIElementCreateApplication(pid)
var bar: CFTypeRef?, kids: CFTypeRef?
AXUIElementCopyAttributeValue(app, "AXExtrasMenuBar" as CFString, &bar)
guard let bar else { exit(1) }
AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &kids)
guard let item = (kids as? [AXUIElement])?.first else { exit(1) }
exit(AXUIElementPerformAction(item, kAXPressAction as CFString) == .success ? 0 : 1)
EOF
    swift "$PRESS" "$PID" && sleep 2 && mem && OPEN_RSS=$RSS OPEN_FP=$FP &&
        swift "$PRESS" "$PID" esc && sleep 5 && mem && CLOSED_RSS=$RSS CLOSED_FP=$FP ||
        echo "menu press failed (status item not found via AX: hidden by a full menu bar / the notch?)" >&2
    rm -rf "$PRESSDIR"
fi

APP_KB=$(du -sk build/CmdPocket.app | cut -f1)
ZIP_KB=$( [ -f build/CmdPocket.zip ] && du -sk build/CmdPocket.zip | cut -f1 || echo "—")
pass() { awk -v v="$1" -v b="$2" 'BEGIN {print (v != "" && v + 0 < b + 0) ? "PASS" : "FAIL"}'; }
zero() { pass "$1" 0.0001; }

echo
echo "$(sysctl -n hw.model) · $(sysctl -n machdep.cpu.brand_string) · macOS $(sw_vers -productVersion) ($(sw_vers -buildVersion))" \
    "· commit $(git describe --always --dirty 2>/dev/null || echo '?')" \
    "· modules=$MODS · $(date '+%Y-%m-%d %H:%M')"
echo
echo "| Metric | Budget | Measured | Result |"
echo "|---|---|---|---|"
echo "| Launch → hotkeys ready, median of runs 2..$RUNS | < 200 ms | ${MED:-—} ms | $(pass "$MED" 200) |"
# Run 1 of a freshly built binary pays one-time signature/page-cache costs (PERF.md): reported, not judged.
echo "| Launch → hotkeys ready, run 1 (first after build) | info | ${FIRST:-—} ms | — |"
echo "| Idle CPU, ${IDLE} s window after ${SETTLE} s settle (top) | 0.0 % | $CPU % | $(zero "$CPU") |"
echo "| Idle CPU time used in window (ps, 10 ms resolution) | ≤ 10 ms | $CPUMS ms | $(pass "$CPUMS" 11) |"
# A bare NSStatusItem app gets ~1 system-driven wakeup per minute (PERF.md), so allow that floor.
echo "| Idle wakeups in window (top idlew) | ≤ 1 per 60 s | $WAKE | $(pass "$(awk -v w="$WAKE" -v s="$IDLE" 'BEGIN {print w * 60 / s}')" 1.0001) |"
echo "| Energy impact (top power) | 0 | $POWER | $(zero "$POWER") |"
echo "| No user input during the idle window (HIDIdleTime ≥ window) | yes | last input ${HIDIDLE:-?} s ago | $(awk -v h="${HIDIDLE:-0}" -v w="$IDLE" 'BEGIN {print ((h + 0 >= w + 0) ? "PASS" : "INVALID: user input, re-run hands off")}') |"
echo "| Memory idle: phys_footprint (Activity Monitor \"Memory\") | < 40 MB | $IDLE_FP MB | $(pass "$IDLE_FP" 40) |"
echo "| Memory idle: RSS (ps), SPEC literal — see PERF.md | < 40 MB | $IDLE_RSS MB | $(pass "$IDLE_RSS" 40) |"
if [ -n "${CLOSED_FP:-}" ]; then
    echo "| Memory, menu open: footprint / RSS | — | $OPEN_FP / $OPEN_RSS MB | — |"
    echo "| Memory, 5 s after menu close: footprint / RSS | < 40 MB | $CLOSED_FP / $CLOSED_RSS MB | $(pass "$CLOSED_FP" 40) |"
fi
echo "| .app size (du -sk) | < 8 MB | $APP_KB KB | $(pass "$APP_KB" 8192) |"
echo "| .zip size (du -sk) | — | $ZIP_KB KB | — |"
OTHERS=$(echo $OTHERS | tr ' ' '\n' | sort -u | tr '\n' ' ')
[ -z "${OTHERS// /}" ] || echo "WARNING: other CmdPocket instance(s) ran during the measurement (pid $OTHERS): their tap and synthetic keys skew launch/idle numbers. Re-run."
LAT=$(newlog "$OFF" | latency)
[ -z "$LAT" ] || printf '\nLatency lines logged during the last run:\n\n%s\n' "$LAT"
