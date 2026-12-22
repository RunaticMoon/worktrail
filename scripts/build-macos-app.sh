#!/bin/bash
# macOS에서 WorkLogApp 실행 파일을 .app 번들로 묶는다 (Xcode 프로젝트 없이 SwiftPM만 사용, decisions T03).
#
# 사용법: scripts/build-macos-app.sh [debug|release]   (기본 release)
# 결과:   .build/app/WorkLog.app
#
# 버전: 저장소 루트 VERSION 파일(한 줄, 예: 0.1.0)이 표시 버전과 Sparkle 비교 버전.
# macOS 26(arm64), Xcode 26 이상 SDK로 빌드한다.
# 조립 단계에서는 로컬 실행용 ad-hoc 서명. 릴리즈 workflow는 조립 후
# distribution/code_signing.py로 Developer ID 서명하고 distribution/notarize.py로 공증한다.
set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "macOS에서만 실행할 수 있습니다." >&2
    exit 1
fi

CONFIG="${1:-release}"
APP_NAME="WorkLog"
BUNDLE_ID="dev.worklog.WorkLog"   # AppIdentity.default와 같아야 한다
MIN_MACOS="26.0"                  # Package.swift platforms(.macOS("26.0"))와 같아야 한다

SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version)"
if (( ${SDK_VERSION%%.*} < 26 )); then
    echo "Liquid Glass 빌드에는 macOS 26 이상 SDK가 필요합니다. Xcode 선택을 확인하세요." >&2
    exit 1
fi

if [[ "$CONFIG" != "debug" && "$CONFIG" != "release" ]]; then
    echo "빌드 구성은 debug 또는 release만 가능합니다: $CONFIG" >&2
    exit 1
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

VERSION="$(tr -d '[:space:]' < VERSION)"
if [[ ! "$VERSION" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
    echo "VERSION 형식이 잘못되었습니다: $VERSION" >&2
    exit 1
fi

swift build -c "$CONFIG" --arch arm64 --product WorkLogApp
BIN_DIR="$(swift build -c "$CONFIG" --arch arm64 --show-bin-path)"

APP="$ROOT/.build/app/$APP_NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/WorkLogApp" "$APP/Contents/MacOS/$APP_NAME"
"$ROOT/scripts/build-icon.sh" "$ROOT/distribution/assets/AppIcon.png" "$APP/Contents/Resources/WorkLog.icns"

# SwiftPM links Sparkle; a standalone .app must also embed the complete framework.
# ditto preserves framework symlinks, executable permissions and nested helper signatures.
SPARKLE_FRAMEWORK="$ROOT/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
if [[ ! -d "$SPARKLE_FRAMEWORK" ]]; then
    echo "Sparkle framework가 없습니다: $SPARKLE_FRAMEWORK" >&2
    exit 1
fi
mkdir -p "$APP/Contents/Frameworks"
ditto "$SPARKLE_FRAMEWORK" "$APP/Contents/Frameworks/Sparkle.framework"
cp "$ROOT/.build/artifacts/sparkle/Sparkle/LICENSE" "$APP/Contents/Resources/Sparkle-LICENSE.txt"

# WhisperKit/SpeakerKit are distributed by the pinned Argmax OSS package. Preserve
# both its own license and incorporated third-party notices in every app bundle.
ARGMAX_SOURCE="$ROOT/.build/checkouts/argmax-oss-swift"
ARGMAX_NOTICES="$APP/Contents/Resources/ThirdParty/ArgmaxOSS"
mkdir -p "$ARGMAX_NOTICES"
for NOTICE_FILE in LICENSE NOTICES; do
    if [[ ! -f "$ARGMAX_SOURCE/$NOTICE_FILE" ]]; then
        echo "Argmax OSS 고지 파일이 없습니다: $ARGMAX_SOURCE/$NOTICE_FILE" >&2
        exit 1
    fi
    cp "$ARGMAX_SOURCE/$NOTICE_FILE" "$ARGMAX_NOTICES/$NOTICE_FILE"
done
cp "$ROOT/docs/meeting-models.md" "$ARGMAX_NOTICES/Meeting-Models.md"

# FluidAudio (Cohere Transcribe pipeline) is linked with traits [] (no TTS, diarizer or
# NeMo text processing). Keep its Apache-2.0 license and the always-linked fastcluster notice.
FLUID_SOURCE="$ROOT/.build/checkouts/FluidAudio"
FLUID_NOTICES="$APP/Contents/Resources/ThirdParty/FluidAudio"
mkdir -p "$FLUID_NOTICES"
for NOTICE_FILE in LICENSE ThirdPartyLicenses/fastcluster-LICENSE.md; do
    if [[ ! -f "$FLUID_SOURCE/$NOTICE_FILE" ]]; then
        echo "FluidAudio 고지 파일이 없습니다: $FLUID_SOURCE/$NOTICE_FILE" >&2
        exit 1
    fi
    cp "$FLUID_SOURCE/$NOTICE_FILE" "$FLUID_NOTICES/$(basename "$NOTICE_FILE")"
done

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>$APP_NAME</string>
    <key>CFBundleDisplayName</key><string>$APP_NAME</string>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleExecutable</key><string>$APP_NAME</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleIconFile</key><string>WorkLog.icns</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSMinimumSystemVersion</key><string>$MIN_MACOS</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSMicrophoneUsageDescription</key><string>사용자가 시작한 회의 녹음을 Mac에서 전사하기 위해 마이크를 사용합니다.</string>
    <key>NSScreenCaptureUsageDescription</key><string>사용자가 선택한 회의 앱의 출력 음성만 로컬 녹음합니다. 화면 영상은 저장하지 않습니다.</string>
    <key>NSSpeechRecognitionUsageDescription</key><string>회의 음성을 Mac의 한국어 모델로 전사합니다. 음성 파일은 AI 서버로 보내지 않습니다.</string>
    <key>SUFeedURL</key><string>https://github.com/RunaticMoon/worktrail/releases/latest/download/appcast.xml</string>
    <key>SUEnableAutomaticChecks</key><true/>
    <key>SUScheduledCheckInterval</key><integer>86400</integer>
    <key>SUAutomaticallyUpdate</key><false/>
    <key>SUAllowsAutomaticUpdates</key><true/>
    <key>SUEnableSystemProfiling</key><false/>
    <key>SUVerifyUpdateBeforeExtraction</key><true/>
    <key>SURequireSignedFeed</key><true/>
</dict>
</plist>
PLIST

PUBLIC_KEY_FILE="$ROOT/distribution/sparkle-public-key.txt"
if [[ -f "$PUBLIC_KEY_FILE" ]]; then
    python3 - "$PUBLIC_KEY_FILE" "$APP/Contents/Info.plist" <<'PY'
import base64, pathlib, plistlib, sys
key = pathlib.Path(sys.argv[1]).read_text().strip()
assert len(base64.b64decode(key, validate=True)) == 32, 'Invalid Sparkle public key'
plist = pathlib.Path(sys.argv[2])
data = plistlib.loads(plist.read_bytes())
data['SUPublicEDKey'] = key
plist.write_bytes(plistlib.dumps(data))
PY
fi

# 로컬 실행용 임시 서명. 이 상태로 배포하면 업데이트마다 Keychain 재승인이 필요하다.
# 릴리즈에서는 별도 격리 step에서 Developer ID 서명을 적용해야 한다.
codesign --force --sign - "$APP"

echo "$APP"
