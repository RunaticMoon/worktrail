#!/bin/bash
# Repeatable OS-notification + Korean IME regression checks for the disposable
# DEBUG TaskNavigationReview fixture. Never uses baton screen or the production app.
# Usage: bash scripts/maclab/run-notification-hangul-check.sh [--output-dir DIR]
# Output: results.json + screenshots/ in DIR (default outside the git worktree).
# Exit: 0 = all four scenarios passed, 1 = failure/cleanup failure, 2 = blocked.
set -euo pipefail

if [[ "$(uname -s)" != Darwin ]]; then
    echo 'macOS가 필요합니다.' >&2
    exit 1
fi

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
GUARD_SCRIPT="$REPO_ROOT/scripts/maclab/screen-safety-guard.sh"
INPUT_SOURCE_HELPER="$REPO_ROOT/scripts/maclab/input-source-control.js"
HELPER_SCRIPT="$REPO_ROOT/scripts/maclab/task-notification-navigation-check.js"
REPORT_SCRIPT="$REPO_ROOT/scripts/maclab/notification-hangul-report.py"
: "${HOME:?HOME is required}"

OUTPUT_DIR=""
if [[ $# -eq 0 ]]; then
    :
elif [[ $# -eq 2 && "$1" == --output-dir && -n "$2" ]]; then
    OUTPUT_DIR="$2"
else
    echo "Usage: $0 [--output-dir DIR]" >&2
    exit 64
fi
OUTPUT_DIR="${OUTPUT_DIR:-${WORKLOG_NOTIFICATION_HANGUL_OUTPUT_DIR:-}}"
now_kst() { TZ=Asia/Seoul date '+%Y-%m-%dT%H:%M:%S+09:00'; }
KST_STARTED="$(now_kst)"
if [[ -z "$OUTPUT_DIR" ]]; then
    stamp="$(TZ=Asia/Seoul date '+%Y%m%d-%H%M%S')"
    OUTPUT_DIR="$HOME/.local/state/worktrail-notification-hangul/$stamp-$$"
fi
mkdir -p "$OUTPUT_DIR/screenshots"
OUTPUT_DIR="$(cd "$OUTPUT_DIR" && pwd)"
RESULTS_FILE="$OUTPUT_DIR/results.json"
STATE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/worklog-notification-hangul.XXXXXX")"
REVIEW_DIR="$HOME/.local/state/worktrail-issue-52-review"
REVIEW_APP="$REVIEW_DIR/TaskNavigationReview.app"
SCENARIO_IDS=(cancel discard same hangul)

# shellcheck source=scripts/maclab/screen-safety-guard.sh
source "$GUARD_SCRIPT"

INITIAL_SAFE=false
INITIAL_REASON=none
INITIAL_LOCKED=false
INITIAL_CONSOLE=false
INITIAL_IDLE=none
ABORT_REASON=""
INTERRUPTED=false
SIGNALED=false
RUN_STARTED=false
FINALIZED=false
CLEANUP_SKIPPED=true
INPUT_SOURCE_ORIGINAL=""
INPUT_SOURCE_RESTORED=true
REVIEW_APP_REMOVED=true
FIXTURE_TEMP_REMOVED=true
CLEANUP_ERRORS=()
WATCHDOG_PID=""
FINAL_STATUS=blocked
LOCK_DIR="$HOME/.local/state/worktrail-notification-hangul.lock"
LOCK_HELD=false

acquire_lock() {
    local owner=""
    mkdir -p "${LOCK_DIR%/*}" 2>/dev/null || return 1
    if ! mkdir "$LOCK_DIR" 2>/dev/null; then
        # A lock whose owner is gone is stale; a live owner blocks this run.
        owner="$(cat "$LOCK_DIR/pid" 2>/dev/null || true)"
        if [[ -z "$owner" || ! "$owner" =~ ^[0-9]+$ ]] || kill -0 "$owner" 2>/dev/null; then
            return 1
        fi
        rm -rf "$LOCK_DIR" 2>/dev/null || return 1
        mkdir "$LOCK_DIR" 2>/dev/null || return 1
    fi
    printf '%s\n' "$$" > "$LOCK_DIR/pid"
    LOCK_HELD=true
}

record_initial_probe() {
    if [[ "$SCREEN_SAFETY_SAFE" == 1 ]]; then INITIAL_SAFE=true; else INITIAL_SAFE=false; fi
    INITIAL_REASON="${SCREEN_SAFETY_REASON:-none}"
    if [[ "$SCREEN_SAFETY_LOCKED" == 1 ]]; then INITIAL_LOCKED=true; else INITIAL_LOCKED=false; fi
    if [[ "$SCREEN_SAFETY_ON_CONSOLE" == 1 && "$SCREEN_SAFETY_LOGIN_DONE" == 1 ]]; then INITIAL_CONSOLE=true; else INITIAL_CONSOLE=false; fi
    INITIAL_IDLE="${SCREEN_SAFETY_IDLE_SECONDS:-none}"
    [[ -n "$INITIAL_IDLE" ]] || INITIAL_IDLE=none
}

write_blocked() {
    local id="$1" reason="$2" started="${3:-$KST_STARTED}" finished="${4:-$(now_kst)}"
    python3 "$REPORT_SCRIPT" write --state "$STATE_DIR" --output-dir "$OUTPUT_DIR" \
        --id "$id" --status blocked --reason "$reason" --started-at "$started" --finished-at "$finished" >/dev/null
}

scenario_field() {
    python3 - "$STATE_DIR/scenario-$1.json" "$2" <<'PY'
import json, pathlib, sys
path = pathlib.Path(sys.argv[1])
try:
    value = json.loads(path.read_text(encoding='utf-8')).get(sys.argv[2])
except Exception:
    value = None
print('' if value is None else value)
PY
}

fill_remaining_blocked() {
    local start_index="$1" reason="$2" index id
    for (( index = start_index; index < ${#SCENARIO_IDS[@]}; index += 1 )); do
        id="${SCENARIO_IDS[$index]}"
        if [[ ! -f "$STATE_DIR/scenario-$id.json" ]]; then
            write_blocked "$id" "$reason"
        fi
    done
}

snapshot_fixture_temp_dirs() {
    local root="${TMPDIR:-/tmp}"
    root="${root%/}"
    find "$root" -maxdepth 1 -type d -name 'WorkLog-UI-many-*' -print 2>/dev/null | sort > "$STATE_DIR/tmp-before.txt"
}

cleanup_fixture_temp_dirs() {
    local root="${TMPDIR:-/tmp}" dir failed=0
    root="${root%/}"
    while IFS= read -r dir; do
        [[ -n "$dir" ]] || continue
        if grep -Fxq "$dir" "$STATE_DIR/tmp-before.txt" 2>/dev/null; then
            continue
        fi
        case "$(basename "$dir")" in
            WorkLog-UI-many-*)
                rm -rf "$dir" || failed=1
                ;;
        esac
    done < <(find "$root" -maxdepth 1 -type d -name 'WorkLog-UI-many-*' -print 2>/dev/null | sort)
    return "$failed"
}

stop_process_file() {
    local file="$1" pid index
    [[ -f "$file" ]] || return 0
    pid="$(cat "$file" 2>/dev/null || true)"
    if [[ "$pid" =~ ^[0-9]+$ ]]; then
        kill -TERM "$pid" 2>/dev/null || true
        index=0
        while kill -0 "$pid" 2>/dev/null && (( index < 20 )); do
            sleep 0.1
            index=$((index + 1))
        done
        kill -KILL "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null || true
    fi
    rm -f "$file"
}

review_app_pids() {
    local target="$1" output
    if ! output="$(ps -axo pid=,command= 2>/dev/null)"; then
        return 0
    fi
    printf '%s\n' "$output" | awk -v target="$target" 'index($0, target) {print $1}'
}

kill_review_apps() {
    local target="$REVIEW_APP/Contents/MacOS/TaskNavigationReview"
    local pids pid index
    pids="$(review_app_pids "$target")"
    for pid in $pids; do
        [[ "$pid" =~ ^[0-9]+$ ]] && kill -TERM "$pid" 2>/dev/null || true
    done
    index=0
    while [[ -n "$pids" && $index -lt 20 ]]; do
        pids="$(review_app_pids "$target")"
        [[ -z "$pids" ]] && break
        sleep 0.1
        index=$((index + 1))
    done
    for pid in $pids; do
        [[ "$pid" =~ ^[0-9]+$ ]] && kill -KILL "$pid" 2>/dev/null || true
    done
}

cleanup_resources() {
    if [[ "$LOCK_HELD" == true ]]; then
        rm -rf "$LOCK_DIR" 2>/dev/null || true
        LOCK_HELD=false
    fi
    touch "$STATE_DIR/stop" 2>/dev/null || true
    if [[ -n "$WATCHDOG_PID" ]] && kill -0 "$WATCHDOG_PID" 2>/dev/null; then
        kill -TERM "$WATCHDOG_PID" 2>/dev/null || true
        wait "$WATCHDOG_PID" 2>/dev/null || true
    fi
    WATCHDOG_PID=""
    stop_process_file "$STATE_DIR/child.pid"
    stop_process_file "$STATE_DIR/app.pid"
    kill_review_apps
    if [[ -n "$INPUT_SOURCE_ORIGINAL" ]]; then
        if osascript -l JavaScript "$INPUT_SOURCE_HELPER" restore "$INPUT_SOURCE_ORIGINAL" \
            >/dev/null 2>"$STATE_DIR/restore.err"; then
            INPUT_SOURCE_RESTORED=true
        else
            INPUT_SOURCE_RESTORED=false
            CLEANUP_ERRORS+=("INPUT_SOURCE_RESTORE_FAILED")
        fi
    else
        INPUT_SOURCE_RESTORED=true
    fi
    rm -rf "$REVIEW_APP" 2>/dev/null || true
    if [[ ! -e "$REVIEW_APP" ]]; then
        REVIEW_APP_REMOVED=true
    else
        REVIEW_APP_REMOVED=false
        CLEANUP_ERRORS+=("REVIEW_APP_REMOVE_FAILED")
    fi
    rmdir "$REVIEW_DIR" 2>/dev/null || true
    if cleanup_fixture_temp_dirs; then
        FIXTURE_TEMP_REMOVED=true
    else
        FIXTURE_TEMP_REMOVED=false
        CLEANUP_ERRORS+=("FIXTURE_TEMP_REMOVE_FAILED")
    fi
    CLEANUP_SKIPPED=false
}

finalize_results() {
    local args=(finalize --state "$STATE_DIR" --output "$RESULTS_FILE"
        --started-at "$KST_STARTED" --finished-at "$(now_kst)"
        --min-idle "$SCREEN_SAFETY_MIN_IDLE_SECONDS"
        --initial-safe "$INITIAL_SAFE" --initial-reason "${INITIAL_REASON:-none}"
        --initial-locked "$INITIAL_LOCKED" --initial-console "$INITIAL_CONSOLE"
        --initial-idle "${INITIAL_IDLE:-none}" --interrupted "$INTERRUPTED"
        --abort-reason "${ABORT_REASON:-none}" --cleanup-skipped "$CLEANUP_SKIPPED"
        --input-source-original "${INPUT_SOURCE_ORIGINAL:-none}"
        --input-source-restored "$INPUT_SOURCE_RESTORED"
        --review-app-removed "$REVIEW_APP_REMOVED"
        --fixture-temp-removed "$FIXTURE_TEMP_REMOVED")
    local error
    for error in "${CLEANUP_ERRORS[@]:-}"; do
        [[ -n "$error" ]] && args+=(--cleanup-error "$error")
    done
    if FINAL_STATUS="$(python3 "$REPORT_SCRIPT" "${args[@]}")"; then
        :
    else
        FINAL_STATUS=failed
        printf '{"schemaVersion":1,"status":"failed","summary":{"total":4,"passed":0,"failed":0,"blocked":4},"error":"REPORT_WRITE_FAILED"}\n' > "$RESULTS_FILE"
    fi
}

cleanup_and_finalize() {
    if [[ "$FINALIZED" == true ]]; then return 0; fi
    if [[ "$RUN_STARTED" == true ]]; then
        cleanup_resources
        if [[ -n "$ABORT_REASON" ]]; then
            fill_remaining_blocked 0 "$ABORT_REASON"
        fi
    else
        CLEANUP_SKIPPED=true
    fi
    finalize_results
    rm -rf "$STATE_DIR"
    FINALIZED=true
}

on_signal() {
    SIGNALED=true
    INTERRUPTED=true
    if [[ -z "$ABORT_REASON" ]]; then ABORT_REASON="SIGNAL_$1"; fi
    printf '%s\n' "$ABORT_REASON" > "$STATE_DIR/abort.reason" 2>/dev/null || true
    exit 2
}

on_exit() {
    local rc=$?
    trap - EXIT INT TERM HUP
    if [[ "$FINALIZED" == true ]]; then exit "$rc"; fi
    cleanup_and_finalize || true
    if [[ "$SIGNALED" == true ]]; then exit 2; fi
    if [[ "$rc" != 0 ]]; then exit "$rc"; fi
    case "$FINAL_STATUS" in
        passed) exit 0 ;;
        failed) exit 1 ;;
        *) exit 2 ;;
    esac
}

trap 'on_signal INT' INT
trap 'on_signal TERM' TERM
trap 'on_signal HUP' HUP
trap 'on_exit' EXIT

# Wake the display and keep it on until this script exits. This never enters a
# password: a session that needs authentication stays SCREEN_LOCKED.
wake_and_probe() {
    local attempt
    caffeinate -u -t 5 >/dev/null 2>&1 &
    caffeinate -d -i -w "$$" >/dev/null 2>&1 &
    for attempt in 1 2 3 4 5 6 7 8 9 10; do
        if screen_safety_probe; then return 0; fi
        [[ "$SCREEN_SAFETY_REASON" == SCREEN_LOCKED ]] || return 1
        sleep 0.5
    done
    return 1
}

# 1. Never touch the screen unless the console is unlocked and idle >= 5 minutes.
if ! wake_and_probe; then
    record_initial_probe
    for id in "${SCENARIO_IDS[@]}"; do
        write_blocked "$id" "$INITIAL_REASON"
    done
    CLEANUP_SKIPPED=true
    finalize_results
    FINALIZED=true
    rm -rf "$STATE_DIR"
    case "$FINAL_STATUS" in
        passed) exit 0 ;;
        failed) exit 1 ;;
        *) exit 2 ;;
    esac
fi
record_initial_probe
# One runner at a time: two runners would delete and kill each other's review
# bundle and restore the input source while the other is composing.
if ! acquire_lock; then
    for id in "${SCENARIO_IDS[@]}"; do
        write_blocked "$id" "RUNNER_ALREADY_RUNNING"
    done
    CLEANUP_SKIPPED=true
    finalize_results
    FINALIZED=true
    rm -rf "$STATE_DIR"
    case "$FINAL_STATUS" in
        passed) exit 0 ;;
        failed) exit 1 ;;
        *) exit 2 ;;
    esac
fi
RUN_STARTED=true

# Snapshot before any input-source change and before the fixture creates fake data.
if ! INPUT_SOURCE_ORIGINAL="$(osascript -l JavaScript "$INPUT_SOURCE_HELPER" current 2>"$STATE_DIR/input.err")"; then
    INPUT_SOURCE_ORIGINAL=""
    INPUT_SOURCE_RESTORED=false
    for id in "${SCENARIO_IDS[@]}"; do
        write_blocked "$id" "INPUT_SOURCE_UNAVAILABLE"
    done
    cleanup_and_finalize
    case "$FINAL_STATUS" in
        passed) exit 0 ;;
        failed) exit 1 ;;
        *) exit 2 ;;
    esac
fi
INPUT_SOURCE_ORIGINAL="$(printf '%s' "$INPUT_SOURCE_ORIGINAL" | tr -d '\r\n')"
if [[ -z "$INPUT_SOURCE_ORIGINAL" ]]; then
    INPUT_SOURCE_ORIGINAL=""
    INPUT_SOURCE_RESTORED=false
    for id in "${SCENARIO_IDS[@]}"; do
        write_blocked "$id" "INPUT_SOURCE_UNAVAILABLE"
    done
    cleanup_and_finalize
    exit 2
fi
snapshot_fixture_temp_dirs
rm -f "$STATE_DIR/stop" "$STATE_DIR/abort.reason"
# Set only after the strict first probe, so a run never starts on recent input.
SCREEN_SAFETY_OWN_INPUT_FILE="$STATE_DIR/own-input.log"
: > "$SCREEN_SAFETY_OWN_INPUT_FILE"
screen_safety_watch "$STATE_DIR/child.pid" "$STATE_DIR/app.pid" "$STATE_DIR/abort.reason" "$STATE_DIR/stop" &
WATCHDOG_PID=$!

build_review_app() {
    local bin_dir framework version
    if ! run_child swift build -c debug --arch arm64 --product WorkLogApp --disable-sandbox \
        >"$STATE_DIR/build.log" 2>&1; then
        return 1
    fi
    if ! bin_dir="$(run_child swift build -c debug --arch arm64 --show-bin-path --disable-sandbox 2>>"$STATE_DIR/build.log")"; then
        return 1
    fi
    [[ -x "$bin_dir/WorkLogApp" ]] || return 1
    framework="$REPO_ROOT/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
    [[ -d "$framework" ]] || return 1
    version="$(tr -d '[:space:]' < "$REPO_ROOT/VERSION")"
    rm -rf "$REVIEW_APP"
    mkdir -p "$REVIEW_APP/Contents/MacOS" "$REVIEW_APP/Contents/Frameworks"
    cp "$bin_dir/WorkLogApp" "$REVIEW_APP/Contents/MacOS/TaskNavigationReview"
    ditto "$framework" "$REVIEW_APP/Contents/Frameworks/Sparkle.framework"
    cat > "$REVIEW_APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Task Navigation Review</string>
<key>CFBundleDisplayName</key><string>Task Navigation Review</string>
<key>CFBundleIdentifier</key><string>dev.worklog.TaskNavigationReview</string>
<key>CFBundleExecutable</key><string>TaskNavigationReview</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$version</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
    codesign --force --sign - "$REVIEW_APP" >/dev/null 2>&1 || return 1
}

launch_fixture() {
    local mode="$1" deadline=$((SECONDS + 20)) pid=""
    rm -f "$STATE_DIR/app.pid"
    if ! open -n "$REVIEW_APP" --args --ui-test-fixture many --ui-test-task-notification "$mode" \
        >/dev/null 2>&1; then
        return 1
    fi
    while (( SECONDS < deadline )); do
        if [[ -f "$STATE_DIR/abort.reason" ]]; then return 1; fi
        pid="$(review_app_pids "$REVIEW_APP/Contents/MacOS/TaskNavigationReview" | head -n 1)"
        if [[ -n "$pid" ]]; then
            printf '%s\n' "$pid" > "$STATE_DIR/app.pid"
            return 0
        fi
        sleep 0.2
    done
    return 1
}

stop_fixture() {
    stop_process_file "$STATE_DIR/app.pid"
    kill_review_apps
}

run_child() {
    local rc=0
    "$@" &
    local pid=$!
    printf '%s\n' "$pid" > "$STATE_DIR/child.pid"
    if wait "$pid"; then rc=0; else rc=$?; fi
    rm -f "$STATE_DIR/child.pid"
    return "$rc"
}

run_scenario() {
    local id="$1" mode="$2" helper_action="$3" compose="$4"
    local started finished rc status reason helper_json helper_args
    started="$(now_kst)"
    if [[ -f "$STATE_DIR/abort.reason" ]]; then
        reason="$(cat "$STATE_DIR/abort.reason" 2>/dev/null || echo USER_INPUT_DETECTED)"
        ABORT_REASON="$reason"; INTERRUPTED=true
        write_blocked "$id" "$reason" "$started" "$(now_kst)"
        return 2
    fi
    if ! screen_safety_probe; then
        reason="$SCREEN_SAFETY_REASON"
        if [[ "$reason" == IDLE_UNDER_THRESHOLD ]]; then reason=USER_INPUT_DETECTED; fi
        ABORT_REASON="$reason"; INTERRUPTED=true
        printf '%s\n' "$reason" > "$STATE_DIR/abort.reason"
        write_blocked "$id" "$reason" "$started" "$(now_kst)"
        return 2
    fi
    if [[ "$id" == hangul ]]; then
        if ! osascript -l JavaScript "$INPUT_SOURCE_HELPER" select com.apple.inputmethod.Korean.2SetKorean \
            >/dev/null 2>>"$STATE_DIR/input.err"; then
            write_blocked "$id" KOREAN_INPUT_SOURCE_UNAVAILABLE "$started" "$(now_kst)"
            return 0
        fi
    fi
    if ! launch_fixture "$mode"; then
        if [[ -f "$STATE_DIR/abort.reason" ]]; then
            reason="$(cat "$STATE_DIR/abort.reason" 2>/dev/null || echo USER_INPUT_DETECTED)"
            ABORT_REASON="$reason"; INTERRUPTED=true
            write_blocked "$id" "$reason" "$started" "$(now_kst)"
            stop_fixture
            return 2
        fi
        write_blocked "$id" FIXTURE_DID_NOT_START "$started" "$(now_kst)"
        stop_fixture
        return 0
    fi
    helper_json="$STATE_DIR/scenario-$id.helper.json"
    helper_args=(-l JavaScript "$HELPER_SCRIPT" --pid "$(cat "$STATE_DIR/app.pid")" --action "$helper_action")
    if [[ "$compose" == true ]]; then helper_args+=(--compose-hangul); fi
    helper_args+=(--screenshot-dir "$OUTPUT_DIR/screenshots" --input-log "$SCREEN_SAFETY_OWN_INPUT_FILE")
    rc=0
    if run_child osascript "${helper_args[@]}" >"$helper_json" 2>"$STATE_DIR/scenario-$id.stderr"; then
        rc=0
    else
        rc=$?
    fi
    stop_fixture
    if [[ -f "$STATE_DIR/abort.reason" ]]; then
        reason="$(cat "$STATE_DIR/abort.reason" 2>/dev/null || echo USER_INPUT_DETECTED)"
        ABORT_REASON="$reason"; INTERRUPTED=true
        write_blocked "$id" "$reason" "$started" "$(now_kst)"
        return 2
    fi
    finished="$(now_kst)"
    status="$(python3 "$REPORT_SCRIPT" write --state "$STATE_DIR" --output-dir "$OUTPUT_DIR" \
        --id "$id" --status auto --helper-json "$helper_json" --helper-rc "$rc" \
        --helper-stderr "$STATE_DIR/scenario-$id.stderr" \
        --started-at "$started" --finished-at "$finished")"
    printf '%s\n' "$status" > "$STATE_DIR/scenario-$id.status"
    return 0
}

if ! build_review_app; then
    if [[ -f "$STATE_DIR/abort.reason" ]]; then
        ABORT_REASON="$(cat "$STATE_DIR/abort.reason" 2>/dev/null || echo USER_INPUT_DETECTED)"
        INTERRUPTED=true
        for id in "${SCENARIO_IDS[@]}"; do write_blocked "$id" "$ABORT_REASON"; done
    else
        for id in "${SCENARIO_IDS[@]}"; do write_blocked "$id" BUILD_FAILED; done
    fi
    cleanup_and_finalize
    case "$FINAL_STATUS" in
        passed) exit 0 ;;
        failed) exit 1 ;;
        *) exit 2 ;;
    esac
fi

index=0
while (( index < ${#SCENARIO_IDS[@]} )); do
    id="${SCENARIO_IDS[$index]}"
    mode="$id"
    helper_action="$id"
    compose=false
    if [[ "$id" == hangul ]]; then mode=cancel; helper_action=cancel; compose=true; fi
    if run_scenario "$id" "$mode" "$helper_action" "$compose"; then
        scenario_rc=0
    else
        scenario_rc=$?
    fi
    if [[ "$scenario_rc" -eq 2 ]]; then
        fill_remaining_blocked "$((index + 1))" "$ABORT_REASON"
        break
    fi
    status="$(scenario_field "$id" status)"
    if [[ "$status" == blocked ]]; then
        fill_remaining_blocked "$((index + 1))" NOT_RUN_AFTER_BLOCKED
        break
    fi
    index=$((index + 1))
done

cleanup_and_finalize
case "$FINAL_STATUS" in
    passed) exit 0 ;;
    failed) exit 1 ;;
    *) exit 2 ;;
esac
