#!/usr/bin/env python3
"""Write per-scenario and aggregate JSON for notification-hangul checks."""
import argparse
import json
import os
import pathlib
import sys

SCENARIOS = [
    ("cancel", "알림 클릭 후 이동 취소"),
    ("discard", "알림 클릭 후 입력 버리고 이동"),
    ("same", "같은 업무 알림 클릭"),
    ("hangul", "두벌식 한글 조합 중 알림 클릭"),
]
TITLES = dict(SCENARIOS)
BLOCKED_CODES = {
    "CONSOLE_UNAVAILABLE", "ACCESSIBILITY_UNAVAILABLE", "SCREEN_LOCKED",
    "SYNTHETIC_NOTIFICATION_NOT_VISIBLE", "FIXTURE_NOT_RUNNING", "FIXTURE_NOT_ACTIVE",
    "INITIAL_TASK_A_MISSING", "KOREAN_INPUT_SOURCE_REQUIRED", "SCREENSHOT_UNAVAILABLE",
    "NOTIFICATION_AUTHORIZATION_REQUIRED", "FIXTURE_DID_NOT_START",
}


def parse_helper(path):
    if not path or not os.path.isfile(path):
        return None
    try:
        text = pathlib.Path(path).read_text(encoding="utf-8", errors="replace")
    except OSError:
        return None
    candidates = [text.strip()] + [line.strip() for line in reversed(text.splitlines())]
    for candidate in candidates:
        if not candidate.startswith("{"):
            continue
        try:
            value = json.loads(candidate)
            if isinstance(value, dict):
                return value
        except ValueError:
            continue
    return None


def screenshot_paths(helper, output_dir):
    if not helper:
        return []
    paths = []
    for item in helper.get("screenshots") or []:
        if not isinstance(item, str) or not item:
            continue
        absolute = pathlib.Path(item)
        if not absolute.is_absolute():
            absolute = pathlib.Path(output_dir) / absolute
        try:
            relative = absolute.resolve().relative_to(pathlib.Path(output_dir).resolve())
        except ValueError:
            relative = pathlib.Path(absolute.name)
        paths.append(str(relative))
    return paths


def screenshots_available(helper, output_dir):
    if not helper:
        return False
    items = helper.get("screenshots") or []
    if not items or helper.get("screenshotUnavailable") is True:
        return False
    for item in items:
        path = pathlib.Path(item)
        if not path.is_absolute():
            path = pathlib.Path(output_dir) / path
        try:
            if path.is_file() and path.stat().st_size > 0:
                continue
        except OSError:
            pass
        return False
    return True


def auto_status(args, helper):
    if args.abort_reason:
        return "blocked", args.abort_reason
    if args.helper_rc != 0 or helper is None:
        code = "HELPER_FAILED"
        if helper and isinstance(helper.get("error"), str):
            code = helper["error"]
        elif args.helper_rc == 0 and helper is None:
            code = "INVALID_HELPER_OUTPUT"
        return ("blocked" if code in BLOCKED_CODES else "failed"), code
    if helper.get("ok") is not True:
        code = helper.get("error") if isinstance(helper.get("error"), str) else "HELPER_NOT_OK"
        return ("blocked" if code in BLOCKED_CODES else "failed"), code
    if not screenshots_available(helper, args.output_dir):
        return "blocked", "SCREENSHOT_UNAVAILABLE"
    if helper.get("actualNotificationClicked") is not True or helper.get("callbackInvoked") is not False \
            or helper.get("realDataRead") is not False:
        return "failed", "NOT_ACTUAL_OS_NOTIFICATION"
    if args.id == "hangul" and helper.get("composeHangul") is not True:
        return "failed", "HANGUL_NOT_VERIFIED"
    return "passed", None


def command_write(args):
    helper = parse_helper(args.helper_json)
    if helper is None and args.helper_rc != 0:
        # On failure osascript prints the helper's console.log JSON to stderr.
        helper = parse_helper(args.helper_stderr)
    status, reason = auto_status(args, helper) if args.status == "auto" else (args.status, args.reason or None)
    if status == "passed":
        if helper is None or helper.get("ok") is not True:
            status, reason = "failed", "INVALID_HELPER_RESULT"
        elif not screenshots_available(helper, args.output_dir):
            status, reason = "blocked", "SCREENSHOT_UNAVAILABLE"
        elif helper.get("actualNotificationClicked") is not True or helper.get("callbackInvoked") is not False \
                or helper.get("realDataRead") is not False:
            status, reason = "failed", "NOT_ACTUAL_OS_NOTIFICATION"
        elif args.id == "hangul" and helper.get("composeHangul") is not True:
            status, reason = "failed", "HANGUL_NOT_VERIFIED"
    if status not in {"passed", "failed", "blocked"}:
        raise SystemExit("invalid scenario status")
    entry = {
        "id": args.id,
        "title": TITLES.get(args.id, args.id),
        "status": status,
        "reason": reason if status != "passed" else None,
        "stage": helper.get("stage") if helper else None,
        "error": helper.get("error") if helper else None,
        "checks": helper.get("checks") if helper and isinstance(helper.get("checks"), dict) else {},
        "actualNotificationClicked": helper.get("actualNotificationClicked") if helper else False,
        "callbackInvoked": helper.get("callbackInvoked") if helper else False,
        "realDataRead": helper.get("realDataRead") if helper else False,
        "composeHangul": helper.get("composeHangul") if helper else False,
        "screenshots": screenshot_paths(helper, args.output_dir),
        "startedAt": args.started_at,
        "finishedAt": args.finished_at,
    }
    target = pathlib.Path(args.state) / ("scenario-" + args.id + ".json")
    target.write_text(json.dumps(entry, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(status)


def command_finalize(args):
    entries = []
    for identifier, title in SCENARIOS:
        path = pathlib.Path(args.state) / ("scenario-" + identifier + ".json")
        if path.is_file():
            entry = json.loads(path.read_text(encoding="utf-8"))
        else:
            entry = {
                "id": identifier, "title": title, "status": "blocked", "reason": "NOT_RUN",
                "stage": None, "error": None, "checks": {}, "actualNotificationClicked": False,
                "callbackInvoked": False, "realDataRead": False, "composeHangul": False,
                "screenshots": [], "startedAt": args.started_at, "finishedAt": args.finished_at,
            }
        entries.append(entry)
    counts = {"passed": 0, "failed": 0, "blocked": 0}
    for entry in entries:
        counts[entry.get("status", "blocked")] = counts.get(entry.get("status", "blocked"), 0) + 1
    cleanup_errors = list(args.cleanup_error or [])
    if counts["failed"] or cleanup_errors:
        overall = "failed"
    elif counts["blocked"] or counts["passed"] != len(SCENARIOS):
        overall = "blocked"
    else:
        overall = "passed"
    guard = {
        "minIdleSeconds": args.min_idle,
        "initial": {
            "safe": args.initial_safe == "true",
            "reason": None if args.initial_reason in ("", "none") else args.initial_reason,
            "screenLocked": args.initial_locked == "true",
            "consoleActive": args.initial_console == "true",
            "idleSeconds": None if args.initial_idle in ("", "none") else args.initial_idle,
        },
        "interrupted": args.interrupted == "true",
        "abortReason": None if args.abort_reason in ("", "none") else args.abort_reason,
    }
    cleanup = {
        "skipped": args.cleanup_skipped == "true",
        "inputSourceOriginal": None if args.input_source_original in ("", "none") else args.input_source_original,
        "inputSourceRestored": args.input_source_restored == "true",
        "reviewAppRemoved": args.review_app_removed == "true",
        "fixtureTempRemoved": args.fixture_temp_removed == "true",
        "errors": cleanup_errors,
    }
    document = {
        "schemaVersion": 1,
        "generatedAt": args.finished_at,
        "timezone": "Asia/Seoul",
        "command": "scripts/maclab/run-notification-hangul-check.sh",
        "status": overall,
        "summary": {
            "total": len(SCENARIOS),
            "passed": counts["passed"],
            "failed": counts["failed"],
            "blocked": counts["blocked"],
        },
        "guard": guard,
        "cleanup": cleanup,
        "scenarios": entries,
        "artifacts": {"json": str(pathlib.Path(args.output).resolve()),
                      "screenshotsDirectory": str((pathlib.Path(args.output).parent / "screenshots").resolve())},
    }
    output = pathlib.Path(args.output)
    temporary = output.with_suffix(output.suffix + ".tmp")
    temporary.write_text(json.dumps(document, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    os.replace(temporary, output)
    print(overall)


def main():
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="command", required=True)
    write = sub.add_parser("write")
    write.add_argument("--state", required=True)
    write.add_argument("--output-dir", required=True)
    write.add_argument("--id", required=True, choices=[item[0] for item in SCENARIOS])
    write.add_argument("--status", required=True, choices=["auto", "passed", "failed", "blocked"])
    write.add_argument("--reason", default="")
    write.add_argument("--helper-json", default="")
    write.add_argument("--helper-stderr", default="")
    write.add_argument("--helper-rc", type=int, default=1)
    write.add_argument("--abort-reason", default="")
    write.add_argument("--started-at", default="")
    write.add_argument("--finished-at", default="")
    write.set_defaults(func=command_write)
    finalize = sub.add_parser("finalize")
    finalize.add_argument("--state", required=True)
    finalize.add_argument("--output", required=True)
    finalize.add_argument("--started-at", default="")
    finalize.add_argument("--finished-at", default="")
    finalize.add_argument("--min-idle", type=int, default=300)
    finalize.add_argument("--initial-safe", default="false")
    finalize.add_argument("--initial-reason", default="none")
    finalize.add_argument("--initial-locked", default="false")
    finalize.add_argument("--initial-console", default="false")
    finalize.add_argument("--initial-idle", default="none")
    finalize.add_argument("--interrupted", default="false")
    finalize.add_argument("--abort-reason", default="none")
    finalize.add_argument("--cleanup-skipped", default="false")
    finalize.add_argument("--input-source-original", default="none")
    finalize.add_argument("--input-source-restored", default="false")
    finalize.add_argument("--review-app-removed", default="false")
    finalize.add_argument("--fixture-temp-removed", default="false")
    finalize.add_argument("--cleanup-error", action="append", default=[])
    finalize.set_defaults(func=command_finalize)
    args = parser.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
