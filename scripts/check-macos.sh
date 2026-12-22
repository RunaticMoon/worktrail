#!/bin/bash
# 이 Mac에서 실행하는 전체 macOS 검사. PR 머지 전에 실행하며 scripts/release.sh도 같은 검사를 쓴다.
# GitHub PR CI는 Linux에서 Core·배포 도구만 검사하므로, 앱 빌드·서명·DMG는 여기서만 검증된다.
#
# 사용법: scripts/check-macos.sh
# 가짜 데이터와 새로 만든 가짜 인증서만 쓴다. 릴리즈 키·사용자 Keychain 항목·네트워크 계정은 읽지 않는다.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

[[ "$(uname -sm)" == "Darwin arm64" ]] || { echo 'Apple Silicon Mac에서만 실행할 수 있습니다.' >&2; exit 1; }
sdk_version="$(xcrun --sdk macosx --show-sdk-version)"
[[ "${sdk_version%%.*}" -ge 26 ]] || { echo "macOS 26 이상 SDK가 필요합니다: $sdk_version" >&2; exit 1; }

LOGS="$(mktemp -d "${TMPDIR:-/tmp}/worklog-check.XXXXXX")"
SECONDS=0

# 이름과 명령을 받아 실행하고, 실패하면 로그 끝부분을 보여준다. 성공해도 로그는 남기지 않는다.
step() {
    local name="$1" began=$SECONDS; shift
    if "$@" > "$LOGS/$name.log" 2>&1; then
        printf '통과  %-28s %4d초\n' "$name" "$((SECONDS - began))"
    else
        printf '실패  %-28s 로그: %s\n' "$name" "$LOGS/$name.log" >&2
        tail -40 "$LOGS/$name.log" >&2
        return 1
    fi
}

# 서로 독립적이고 가벼운 검사만 동시에 실행한다.
together() {
    local pids=() failed=0
    while (( $# )); do step "$1" bash "scripts/maclab/$1.sh" & pids+=($!); shift; done
    for pid in "${pids[@]}"; do wait "$pid" || failed=1; done
    return "$failed"
}

package() {
    local version; version="$(cat VERSION)"
    scripts/build-dmg.sh --skip-build
    bash distribution/verify-dmg.sh "release/WorkLog-$version-arm64.dmg" "$version"
}

# 이 검사는 항상 ad-hoc 앱을 다룬다. 릴리즈 서명 검증은 scripts/release.sh가 따로 한다.
unset WORKLOG_REQUIRE_STABLE_SIGNATURE

step build swift build --build-tests
step core-tests swift test --skip-build --parallel --num-workers 6
grep -qE '\[([1-9][0-9]*)/\1\]' "$LOGS/core-tests.log" || { echo 'Core 테스트가 실행되지 않았습니다.' >&2; exit 1; }
together run-chatgpt-identity-check run-chatgpt-loopback-check run-meeting-recording-recovery-check
together run-meeting-termination-check run-meeting-audio-check run-diagnostics-privacy-check
step release-build scripts/build-macos-app.sh release
step distribution-and-signing env WORKLOG_MACOS_SIGNING_CHECKS=1 \
    WORKLOG_SIGNING_SMOKE_APP="$ROOT/.build/app/WorkLog.app" python3 -m unittest discover -s distribution/tests -v
step package-dmg package

rm -rf "$LOGS"
printf '전체 통과: %d초\n' "$SECONDS"
