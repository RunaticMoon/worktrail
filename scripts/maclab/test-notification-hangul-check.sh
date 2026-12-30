#!/bin/bash
# Non-screen verification for the notification + Hangul runner. Uses fake
# osascript/ioreg/swift/open commands and fake HOME/TMPDIR; never touches the
# real screen, input source, TCC database, production app or user data.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
RUNNER="$REPO_ROOT/scripts/maclab/run-notification-hangul-check.sh"
GUARD="$REPO_ROOT/scripts/maclab/screen-safety-guard.sh"
HELPER="$REPO_ROOT/scripts/maclab/task-notification-navigation-check.js"
INPUT_SOURCE="$REPO_ROOT/scripts/maclab/input-source-control.js"
REPORT="$REPO_ROOT/scripts/maclab/notification-hangul-report.py"

if ! command -v node >/dev/null 2>&1; then
    echo 'node is required for JavaScript syntax checks.' >&2
    exit 1
fi
bash -n "$RUNNER" "$GUARD" "$REPO_ROOT/scripts/maclab/test-notification-hangul-check.sh"
node --check "$HELPER"
node --check "$INPUT_SOURCE"
python3 - "$REPORT" <<'PY'
import ast, pathlib, sys
ast.parse(pathlib.Path(sys.argv[1]).read_text(encoding='utf-8'))
PY

WORK="$(mktemp -d "${TMPDIR:-/tmp}/worklog-notification-hangul-test.XXXXXX")"
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT
FAKE_BIN="$WORK/bin"
mkdir -p "$FAKE_BIN"

cat > "$FAKE_BIN/osascript" <<'SH'
#!/bin/bash
log="${FAKE_LOG:-/dev/null}"
if [[ "$*" == *"input-source-control.js"* ]]; then
    args=("$@")
    count=${#args[@]}
    last="${args[$((count - 1))]}"
    if [[ "$last" == current ]]; then
        printf '%s\n' "${FAKE_INPUT_SOURCE:-com.apple.keylayout.ABC}"
        exit 0
    fi
    action="${args[$((count - 2))]}"
    printf '%s %s\n' "$action" "$last" >> "$log"
    printf '{"ok":true,"action":"%s","selected":"%s"}\n' "$action" "$last"
    exit 0
fi
if [[ "$*" == *"task-notification-navigation-check.js"* ]]; then
    printf 'helper called\n' >> "$log"
    sleep 30
    exit 0
fi
cat "${FAKE_SESSION_FILE:?}"
SH
cat > "$FAKE_BIN/ioreg" <<'SH'
#!/bin/bash
state="${FAKE_IDLE_STATE:?}"
mkdir -p "$state"
count_file="$state/count"
count=0
[[ -f "$count_file" ]] && count="$(cat "$count_file")"
count=$((count + 1))
printf '%s\n' "$count" > "$count_file"
idle="${FAKE_IDLE_NS:-999999999999999}"
if [[ -n "${FAKE_IDLE_AFTER_CALLS:-}" && "$count" -gt "$FAKE_IDLE_AFTER_CALLS" ]]; then
    idle=0
fi
printf '  "HIDIdleTime" = %s\n' "$idle"
# The real output continues long after HIDIdleTime; a reader that stops early
# breaks the pipe and must not turn into IDLE_PROBE_FAILED under pipefail.
/usr/bin/seq 1 40000
exit $?
SH
cat > "$FAKE_BIN/caffeinate" <<'SH'
#!/bin/bash
printf 'caffeinate %s\n' "$*" >> "${FAKE_LOG:?}"
if [[ "$1" == -u && -n "${FAKE_UNLOCK_ON_WAKE:-}" ]]; then printf '1 1 0\n' > "${FAKE_SESSION_FILE:?}"; fi
SH
cat > "$FAKE_BIN/swift" <<'SH'
#!/bin/bash
printf 'swift %s\n' "$*" >> "${FAKE_LOG:?}"
mkdir -p "${FAKE_TMPDIR:?}/WorkLog-UI-many-fake-$$"
printf '%s\n' "$$" > "${FAKE_SWIFT_PID_FILE:?}"
exec /bin/sleep 30
SH
cat > "$FAKE_BIN/open" <<'SH'
#!/bin/bash
printf 'open %s\n' "$*" >> "${FAKE_LOG:?}"
exit 0
SH
chmod +x "$FAKE_BIN/osascript" "$FAKE_BIN/ioreg" "$FAKE_BIN/swift" "$FAKE_BIN/open" "$FAKE_BIN/caffeinate"

fail() { echo "FAIL: $*" >&2; exit 1; }

new_case() {
    CASE="$WORK/$1"
    rm -rf "$CASE"
    mkdir -p "$CASE/home" "$CASE/tmp" "$CASE/state" "$CASE/out"
    FAKE_LOG="$CASE/fake.log"
    FAKE_SESSION_FILE="$CASE/session"
    FAKE_IDLE_STATE="$CASE/idle"
    FAKE_TMPDIR="$CASE/tmp"
    FAKE_SWIFT_PID_FILE="$CASE/swift.pid"
    FAKE_IDLE_NS=999999999999999
    FAKE_IDLE_AFTER_CALLS=""
    : > "$FAKE_LOG"
}

run_guard() {
    local out rc
    if out="$(env PATH="$FAKE_BIN:$PATH" HOME="$CASE/home" TMPDIR="$CASE/tmp" \
        FAKE_LOG="$FAKE_LOG" FAKE_SESSION_FILE="$FAKE_SESSION_FILE" \
        FAKE_IDLE_STATE="$FAKE_IDLE_STATE" FAKE_IDLE_NS="$FAKE_IDLE_NS" \
        FAKE_IDLE_AFTER_CALLS="$FAKE_IDLE_AFTER_CALLS" \
        bash "$GUARD" check)"; then rc=0; else rc=$?; fi
    GUARD_OUT="$out"
    GUARD_RC="$rc"
}

run_runner() {
    local rc
    if env PATH="$FAKE_BIN:$PATH" HOME="$CASE/home" TMPDIR="$CASE/tmp" \
        FAKE_LOG="$FAKE_LOG" FAKE_SESSION_FILE="$FAKE_SESSION_FILE" \
        FAKE_IDLE_STATE="$FAKE_IDLE_STATE" FAKE_IDLE_NS="$FAKE_IDLE_NS" \
        FAKE_IDLE_AFTER_CALLS="$FAKE_IDLE_AFTER_CALLS" \
        FAKE_TMPDIR="$FAKE_TMPDIR" FAKE_SWIFT_PID_FILE="$FAKE_SWIFT_PID_FILE" \
        WORKLOG_NOTIFICATION_HANGUL_OUTPUT_DIR="$CASE/out" \
        bash "$RUNNER" >"$CASE/runner.stdout" 2>"$CASE/runner.stderr"; then rc=0; else rc=$?; fi
    RUNNER_RC="$rc"
}

assert_guard() {
    local expected_safe="$1" expected_reason="$2" expected_rc="$3"
    python3 - "$GUARD_OUT" "$expected_safe" "$expected_reason" <<'PY'
import json, sys
data = json.loads(sys.argv[1])
assert data['safe'] is (sys.argv[2] == 'true'), data
assert data['reason'] == (None if sys.argv[3] == 'none' else sys.argv[3]), data
assert data['minIdleSeconds'] == 300, data
PY
    [[ "$GUARD_RC" == "$expected_rc" ]] || fail "guard exit $GUARD_RC != $expected_rc"
}

assert_blocked_results() {
    local expected_reason="$1" expected_interrupted="$2"
    python3 - "$CASE/out/results.json" "$expected_reason" "$expected_interrupted" <<'PY'
import json, pathlib, sys
data = json.loads(pathlib.Path(sys.argv[1]).read_text(encoding='utf-8'))
assert data['status'] == 'blocked', data['status']
assert data['summary'] == {'total': 4, 'passed': 0, 'failed': 0, 'blocked': 4}, data['summary']
assert data['guard']['minIdleSeconds'] == 300, data['guard']
assert data['guard']['interrupted'] is (sys.argv[3] == 'true'), data['guard']
assert [item['id'] for item in data['scenarios']] == ['cancel', 'discard', 'same', 'hangul'], data['scenarios']
for item in data['scenarios']:
    assert item['status'] == 'blocked', item
    assert item['reason'] == sys.argv[2], item
assert data['cleanup']['errors'] == [], data['cleanup']
PY
}

# 1. Guard blocks a locked screen and idle < 300s, and allows idle >= 300s.
new_case guard-locked
printf '1 1 1\n' > "$FAKE_SESSION_FILE"
run_guard
assert_guard false SCREEN_LOCKED 2

new_case guard-idle-short
printf '1 1 0\n' > "$FAKE_SESSION_FILE"
FAKE_IDLE_NS=299000000000
run_guard
assert_guard false IDLE_UNDER_THRESHOLD 2

new_case guard-idle-edge
printf '1 1 0\n' > "$FAKE_SESSION_FILE"
FAKE_IDLE_NS=300000000000
run_guard
assert_guard true none 0

# 1b. Only input inside the check's own marks is ignored; other input still blocks.
new_case guard-own-input
printf '1 1 0\n' > "$FAKE_SESSION_FILE"
FAKE_IDLE_NS=0
export SCREEN_SAFETY_OWN_INPUT_FILE="$CASE/own-input.log"
perl -MTime::HiRes=time -e 'printf "b %.3f\n", time' > "$SCREEN_SAFETY_OWN_INPUT_FILE"
run_guard
assert_guard true none 0
perl -MTime::HiRes=time -e 'printf "b %.3f\ne %.3f\n", time - 5, time - 4.9' > "$SCREEN_SAFETY_OWN_INPUT_FILE"
run_guard
assert_guard false IDLE_UNDER_THRESHOLD 2
perl -MTime::HiRes=time -e 'printf "b %.3f\n", time - 5' > "$SCREEN_SAFETY_OWN_INPUT_FILE"
run_guard
assert_guard false IDLE_UNDER_THRESHOLD 2
unset SCREEN_SAFETY_OWN_INPUT_FILE

# 2. Runner writes blocked JSON and does not launch/build when locked.
new_case runner-locked
printf '1 1 1\n' > "$FAKE_SESSION_FILE"
run_runner
[[ "$RUNNER_RC" == 2 ]] || fail "runner locked exit $RUNNER_RC"
assert_blocked_results SCREEN_LOCKED false
if grep -Eq '^(open|swift|restore) ' "$FAKE_LOG"; then fail 'locked runner touched app/build/input source'; fi
[[ ! -e "$CASE/home/.local/state/worktrail-issue-52-review/TaskNavigationReview.app" ]] || fail 'locked runner created review bundle'

grep -Fxq 'caffeinate -u -t 5' "$FAKE_LOG" || fail 'locked runner did not try to wake the display'

# 2b. A display lock that needs no password clears on wake and the run goes on.
new_case runner-wake
printf '1 1 1\n' > "$FAKE_SESSION_FILE"
FAKE_IDLE_AFTER_CALLS=4
export FAKE_UNLOCK_ON_WAKE=1
run_runner
unset FAKE_UNLOCK_ON_WAKE
[[ "$RUNNER_RC" == 2 ]] || fail "wake runner exit $RUNNER_RC"
assert_blocked_results USER_INPUT_DETECTED true
grep -Eq '^swift ' "$FAKE_LOG" || fail 'runner did not continue after the display woke'

# 3. Runner blocks when user idle is under five minutes.
new_case runner-idle-short
printf '1 1 0\n' > "$FAKE_SESSION_FILE"
FAKE_IDLE_NS=120000000000
run_runner
[[ "$RUNNER_RC" == 2 ]] || fail "runner short idle exit $RUNNER_RC"
assert_blocked_results IDLE_UNDER_THRESHOLD false
if grep -Eq '^(open|swift|restore) ' "$FAKE_LOG"; then fail 'short-idle runner touched app/build/input source'; fi

# 4. User input during execution aborts, kills the child, restores input source,
# removes fake temp data/review bundle and never counts blocked as passed.
new_case runner-input
printf '1 1 0\n' > "$FAKE_SESSION_FILE"
FAKE_IDLE_AFTER_CALLS=4
mkdir -p "$CASE/tmp/WorkLog-UI-many-preexisting"
printf 'keep\n' > "$CASE/tmp/WorkLog-UI-many-preexisting/keep.txt"
run_runner
[[ "$RUNNER_RC" == 2 ]] || fail "input runner exit $RUNNER_RC"
assert_blocked_results USER_INPUT_DETECTED true
python3 - "$CASE/out/results.json" <<'PY'
import json, pathlib, sys
data = json.loads(pathlib.Path(sys.argv[1]).read_text(encoding='utf-8'))
assert data['guard']['abortReason'] == 'USER_INPUT_DETECTED', data['guard']
cleanup = data['cleanup']
assert cleanup['skipped'] is False, cleanup
assert cleanup['inputSourceOriginal'] == 'com.apple.keylayout.ABC', cleanup
assert cleanup['inputSourceRestored'] is True, cleanup
assert cleanup['reviewAppRemoved'] is True, cleanup
assert cleanup['fixtureTempRemoved'] is True, cleanup
PY
grep -Fxq 'restore com.apple.keylayout.ABC' "$FAKE_LOG" || fail 'input source was not restored'
if grep -Eq '^(open|helper) ' "$FAKE_LOG"; then fail 'runner reached app launch after input abort'; fi
[[ -f "$CASE/tmp/WorkLog-UI-many-preexisting/keep.txt" ]] || fail 'cleanup removed pre-existing temp data'
if find "$CASE/tmp" -maxdepth 1 -type d -name 'WorkLog-UI-many-fake-*' | grep -q .; then fail 'fake temp data was not removed'; fi
[[ -f "$FAKE_SWIFT_PID_FILE" ]] || fail 'fake build did not start'
swift_pid="$(cat "$FAKE_SWIFT_PID_FILE")"
if kill -0 "$swift_pid" 2>/dev/null; then fail 'child build process survived abort'; fi
[[ ! -e "$CASE/home/.local/state/worktrail-issue-52-review/TaskNavigationReview.app" ]] || fail 'review bundle survived cleanup'

# 5. A termination signal follows the same cleanup and JSON path.
new_case runner-signal
printf '1 1 0\n' > "$FAKE_SESSION_FILE"
env PATH="$FAKE_BIN:$PATH" HOME="$CASE/home" TMPDIR="$CASE/tmp" \
    FAKE_LOG="$FAKE_LOG" FAKE_SESSION_FILE="$FAKE_SESSION_FILE" \
    FAKE_IDLE_STATE="$FAKE_IDLE_STATE" FAKE_IDLE_NS="$FAKE_IDLE_NS" \
    FAKE_IDLE_AFTER_CALLS="$FAKE_IDLE_AFTER_CALLS" \
    FAKE_TMPDIR="$FAKE_TMPDIR" FAKE_SWIFT_PID_FILE="$FAKE_SWIFT_PID_FILE" \
    WORKLOG_NOTIFICATION_HANGUL_OUTPUT_DIR="$CASE/out" \
    bash "$RUNNER" >"$CASE/runner.stdout" 2>"$CASE/runner.stderr" &
runner_pid=$!
for _ in $(seq 1 60); do
    [[ -f "$FAKE_SWIFT_PID_FILE" ]] && break
    sleep 0.1
done
[[ -f "$FAKE_SWIFT_PID_FILE" ]] || fail 'signal test build did not start'
kill -TERM "$runner_pid"
for _ in $(seq 1 60); do
    kill -0 "$runner_pid" 2>/dev/null || break
    sleep 0.1
done
if kill -0 "$runner_pid" 2>/dev/null; then
    kill -KILL "$runner_pid" 2>/dev/null || true
    fail 'runner did not exit after SIGTERM'
fi
if wait "$runner_pid"; then signal_rc=0; else signal_rc=$?; fi
[[ "$signal_rc" == 2 ]] || fail "signal runner exit $signal_rc"
assert_blocked_results SIGNAL_TERM true
grep -Fxq 'restore com.apple.keylayout.ABC' "$FAKE_LOG" || fail 'signal cleanup did not restore input source'
swift_pid="$(cat "$FAKE_SWIFT_PID_FILE")"
if kill -0 "$swift_pid" 2>/dev/null; then fail 'child build process survived SIGTERM'; fi
if find "$CASE/tmp" -maxdepth 1 -type d -name 'WorkLog-UI-many-fake-*' | grep -q .; then fail 'signal cleanup left fake temp data'; fi

# 6. Report writer refuses to mark a missing helper result as passed.
new_case report
printf '1 1 0\n' > "$FAKE_SESSION_FILE"
python3 "$REPORT" write --state "$CASE/state" --output-dir "$CASE/out" --id cancel \
    --status passed --reason '' --helper-json "$CASE/missing.json" --helper-rc 1 \
    --started-at 2026-01-01T00:00:00+09:00 --finished-at 2026-01-01T00:00:00+09:00 >/dev/null
python3 - "$CASE/state/scenario-cancel.json" <<'PY'
import json, pathlib, sys
entry = json.loads(pathlib.Path(sys.argv[1]).read_text(encoding='utf-8'))
assert entry['status'] == 'failed', entry
assert entry['reason'] == 'INVALID_HELPER_RESULT', entry
PY

# 6b. A failed helper reports its own error code, which osascript puts on stderr.
printf '%s\n' '{"ok":false,"stage":"fixture_guard","error":"CHECKLIST_FIELD_MISSING"}' \
    'execution error: Error: Error: CHECKLIST_FIELD_MISSING (-2700)' > "$CASE/helper.stderr"
: > "$CASE/helper.json"
python3 "$REPORT" write --state "$CASE/state" --output-dir "$CASE/out" --id cancel \
    --status auto --helper-json "$CASE/helper.json" --helper-stderr "$CASE/helper.stderr" --helper-rc 1 \
    --started-at 2026-01-01T00:00:00+09:00 --finished-at 2026-01-01T00:00:00+09:00 >/dev/null
python3 - "$CASE/state/scenario-cancel.json" <<'PY'
import json, pathlib, sys
entry = json.loads(pathlib.Path(sys.argv[1]).read_text(encoding='utf-8'))
assert entry['status'] == 'failed', entry
assert entry['reason'] == 'CHECKLIST_FIELD_MISSING', entry
assert entry['stage'] == 'fixture_guard', entry
PY

# 7. A second runner while one is active is blocked and does not touch the
# active runner's bundle, input source or lock. A stale lock is taken over.
new_case runner-concurrent
printf '1 1 0\n' > "$FAKE_SESSION_FILE"
LOCK="$CASE/home/.local/state/worktrail-notification-hangul.lock"
mkdir -p "$LOCK" "$CASE/home/.local/state/worktrail-issue-52-review" && printf '%s\n' "$$" > "$LOCK/pid"
printf 'keep\n' > "$CASE/home/.local/state/worktrail-issue-52-review/TaskNavigationReview.app"
run_runner
[[ "$RUNNER_RC" == 2 ]] || fail "concurrent runner exit $RUNNER_RC"
assert_blocked_results RUNNER_ALREADY_RUNNING false
grep -Eq '^(restore|swift) ' "$FAKE_LOG" && fail 'blocked runner touched input source or started a build'
[[ -f "$LOCK/pid" && "$(cat "$LOCK/pid")" == "$$" ]] || fail 'blocked runner removed the active lock'
[[ -f "$CASE/home/.local/state/worktrail-issue-52-review/TaskNavigationReview.app" ]] || fail 'blocked runner removed the active review bundle'
printf '%s\n' 999999 > "$LOCK/pid"
FAKE_IDLE_AFTER_CALLS=4
run_runner
[[ "$RUNNER_RC" == 2 ]] || fail "stale-lock runner exit $RUNNER_RC"
[[ ! -e "$LOCK" ]] || fail 'runner did not release its own lock'
grep -Eq '^restore ' "$FAKE_LOG" || fail 'stale-lock runner did not restore the input source'

echo 'PASS: notification-hangul non-screen checks (syntax, guard lock/idle, input abort+cleanup, signal cleanup, concurrent runner, blocked JSON)'
