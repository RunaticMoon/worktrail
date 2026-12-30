#!/bin/bash
# Reusable screen-safety guard for maclab GUI checks.
#
# Source this file to use screen_safety_probe / screen_safety_watch, or run:
#   bash scripts/maclab/screen-safety-guard.sh check
# Exit codes: 0 = safe, 2 = blocked (locked screen, short idle, probe failure).
# Screen operations must not start unless safe. While a check is running,
# screen_safety_watch writes an abort reason and terminates the recorded
# child/app process as soon as the screen locks or user input resets idle.

SCREEN_SAFETY_MIN_IDLE_SECONDS=300
SCREEN_SAFETY_POLL_SECONDS=0.25

# Synthetic events reset HIDIdleTime too. A running check may set
# SCREEN_SAFETY_OWN_INPUT_FILE and append "b <epoch>" before and "e <epoch>" after
# each event it sends. Only a last input inside such an interval is its own; any
# other input still aborts. An unfinished "b" counts for at most two seconds.
screen_safety_own_input() {
    [[ -n "${SCREEN_SAFETY_OWN_INPUT_FILE:-}" && -f "$SCREEN_SAFETY_OWN_INPUT_FILE" ]] || return 1
    perl -MTime::HiRes=time -e '
        my $last = time - $ARGV[0]; my ($begin, $own) = (undef, 0); my $slack = 0.35;
        open(my $f, "<", $ARGV[1]) or exit 1;
        while (<$f>) {
            next unless /^([be]) ([0-9.]+)$/;
            if ($1 eq "b") { $begin = $2; }
            elsif (defined $begin) { $own = 1 if $last >= $begin - $slack && $last <= $2 + $slack; undef $begin; }
        }
        $own = 1 if defined $begin && $last >= $begin - $slack && $last <= $begin + 2;
        exit($own ? 0 : 1);
    ' "$1" "$SCREEN_SAFETY_OWN_INPUT_FILE"
}

screen_safety_probe() {
    SCREEN_SAFETY_SAFE=0
    SCREEN_SAFETY_REASON=""
    SCREEN_SAFETY_ON_CONSOLE=0
    SCREEN_SAFETY_LOGIN_DONE=0
    SCREEN_SAFETY_LOCKED=0
    SCREEN_SAFETY_IDLE_SECONDS=""

    local session onconsole logindone locked ns
    if ! session="$(osascript -l JavaScript <<'JXA'
ObjC.import('AppKit');
var session = ObjC.deepUnwrap(ObjC.castRefToObject($.CGSessionCopyCurrentDictionary()));
var onConsole = session && session.kCGSSessionOnConsoleKey ? 1 : 0;
var loginDone = session && session.kCGSessionLoginDoneKey ? 1 : 0;
var locked = session && session.CGSSessionScreenIsLocked ? 1 : 0;
onConsole + ' ' + loginDone + ' ' + locked;
JXA
)"; then
        SCREEN_SAFETY_REASON="SESSION_PROBE_FAILED"
        return 1
    fi
    read -r onconsole logindone locked _ <<< "$session" || true
    if [[ ! "$onconsole" =~ ^[01]$ || ! "$logindone" =~ ^[01]$ || ! "$locked" =~ ^[01]$ ]]; then
        SCREEN_SAFETY_REASON="SESSION_PROBE_FAILED"
        return 1
    fi
    SCREEN_SAFETY_ON_CONSOLE="$onconsole"
    SCREEN_SAFETY_LOGIN_DONE="$logindone"
    SCREEN_SAFETY_LOCKED="$locked"

    if [[ "$onconsole" != 1 || "$logindone" != 1 ]]; then
        SCREEN_SAFETY_REASON="CONSOLE_UNAVAILABLE"
        return 1
    fi
    if [[ "$locked" == 1 ]]; then
        SCREEN_SAFETY_REASON="SCREEN_LOCKED"
        return 1
    fi

    # Read all of ioreg: exiting early sends it SIGPIPE, which pipefail reports as failure.
    if ! ns="$(ioreg -c IOHIDSystem 2>/dev/null | awk '/HIDIdleTime/ && !found {print $NF; found = 1}')"; then
        SCREEN_SAFETY_REASON="IDLE_PROBE_FAILED"
        return 1
    fi
    if [[ ! "$ns" =~ ^[0-9]+$ ]]; then
        SCREEN_SAFETY_REASON="IDLE_PROBE_FAILED"
        return 1
    fi
    SCREEN_SAFETY_IDLE_SECONDS="$(awk -v ns="$ns" 'BEGIN { printf "%.3f", ns / 1000000000 }')"
    if ! awk -v idle="$SCREEN_SAFETY_IDLE_SECONDS" -v minimum="$SCREEN_SAFETY_MIN_IDLE_SECONDS" \
        'BEGIN { exit (idle >= minimum ? 0 : 1) }' \
        && ! screen_safety_own_input "$SCREEN_SAFETY_IDLE_SECONDS"; then
        SCREEN_SAFETY_REASON="IDLE_UNDER_THRESHOLD"
        return 1
    fi
    SCREEN_SAFETY_SAFE=1
    return 0
}

screen_safety_json() {
    local safe=false reason=null
    if [[ "$SCREEN_SAFETY_SAFE" == 1 ]]; then
        safe=true
    else
        reason="\"${SCREEN_SAFETY_REASON:-UNKNOWN}\""
    fi
    local idle=null
    if [[ -n "$SCREEN_SAFETY_IDLE_SECONDS" ]]; then idle="$SCREEN_SAFETY_IDLE_SECONDS"; fi
    printf '{"safe":%s,"reason":%s,"screenLocked":%s,"consoleActive":%s,"idleSeconds":%s,"minIdleSeconds":%s}\n' \
        "$safe" "$reason" "$([[ "$SCREEN_SAFETY_LOCKED" == 1 ]] && echo true || echo false)" \
        "$([[ "$SCREEN_SAFETY_ON_CONSOLE" == 1 && "$SCREEN_SAFETY_LOGIN_DONE" == 1 ]] && echo true || echo false)" \
        "$idle" "$SCREEN_SAFETY_MIN_IDLE_SECONDS"
}

screen_safety_watch() {
    local child_file="$1" app_file="$2" abort_file="$3" stop_file="$4"
    local reason pid file
    while [[ ! -f "$stop_file" ]]; do
        if ! screen_safety_probe; then
            reason="$SCREEN_SAFETY_REASON"
            if [[ "$reason" == "IDLE_UNDER_THRESHOLD" ]]; then
                reason="USER_INPUT_DETECTED"
            fi
            printf '%s\n' "$reason" > "$abort_file"
            for file in "$child_file" "$app_file"; do
                if [[ -f "$file" ]]; then
                    pid="$(cat "$file" 2>/dev/null || true)"
                    if [[ "$pid" =~ ^[0-9]+$ ]]; then kill -TERM "$pid" 2>/dev/null || true; fi
                fi
            done
            sleep 0.2
            for file in "$child_file" "$app_file"; do
                if [[ -f "$file" ]]; then
                    pid="$(cat "$file" 2>/dev/null || true)"
                    if [[ "$pid" =~ ^[0-9]+$ ]]; then kill -KILL "$pid" 2>/dev/null || true; fi
                fi
            done
            return 0
        fi
        sleep "$SCREEN_SAFETY_POLL_SECONDS"
    done
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    set -uo pipefail
    if [[ "${1:-check}" != "check" ]]; then
        echo "Usage: $0 [check]" >&2
        exit 64
    fi
    if screen_safety_probe; then
        screen_safety_json
        exit 0
    fi
    screen_safety_json
    exit 2
fi
