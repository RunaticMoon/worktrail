#!/bin/bash
# scripts/release.sh가 새로 꺼낸 소스 안에서만 호출한다. 직접 실행하지 않는다.
set -euo pipefail
TAG="$1" COMMIT="$2" MODE="$3"
cd "$(dirname "$0")/.."
VERSION="$(python3 distribution/release.py version "$TAG" VERSION)"
DMG="release/WorkLog-$VERSION-arm64.dmg"
test -s distribution/sparkle-public-key.txt

# 여기까지는 릴리즈 키를 읽지 않는다. 앱은 아직 ad-hoc 서명이다.
scripts/check-macos.sh
rm -f "$DMG"

export WORKLOG_REQUIRE_STABLE_SIGNATURE=1
python3 distribution/code_signing.py sign .build/app/WorkLog.app
scripts/build-dmg.sh --skip-build
python3 distribution/code_signing.py sign-dmg "$DMG"
# 공증 티켓 첨부는 DMG 바이트를 바꾸므로 manifest·Ed25519 서명보다 먼저 한다.
python3 distribution/notarize.py "$DMG"
bash distribution/verify-dmg.sh "$DMG" "$VERSION"
spctl --assess --type open --context context:primary-signature "$DMG"
python3 distribution/release.py manifest "$TAG" release
python3 distribution/release.py verify "$TAG" release
[[ "$MODE" != verify ]] || exit 0

KEY_FILE="$(python3 -c 'import sys; sys.path.insert(0, "distribution"); import code_signing; print(code_signing.credential("sparkle-update.key"))')"
RELEASE_TAG="$TAG" WORKLOG_SPARKLE_PRIVATE_KEY="$(cat "$KEY_FILE")" bash distribution/sign-update.sh
PROMOTE=false; [[ "$MODE" != publish ]] || PROMOTE=true
GH_TOKEN="$(gh auth token)" GITHUB_REPOSITORY=RunaticMoon/worktrail GITHUB_SHA="$COMMIT" \
    RELEASE_TAG="$TAG" PROMOTE="$PROMOTE" bash distribution/publish-release.sh
