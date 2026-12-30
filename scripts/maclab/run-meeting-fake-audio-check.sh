#!/bin/bash
# Headless meeting fake-audio check: synthesized/fixture audio only.
# Compiles the actual Core meeting/audio storage plus the app's archive,
# PCM reader, post-processing and failure-presentation sources in a disposable
# cache. Fake inference is injected; no microphone, screen capture, model
# download, account, AI provider, Keychain or real app data is used.
#
# Usage: run-meeting-fake-audio-check.sh [--output <json>] [--audio <fixture>]
# Exit 0: no failed automated item. Exit 1: failed item. Exit 77: unsupported OS.
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/../.." && pwd)"
output_path="$repo_root/.build/maclab/meeting-fake-audio-check.json"
audio_override=""
while (( $# )); do
    case "$1" in
        --output) output_path="${2:?--output requires a path}"; shift 2 ;;
        --audio) audio_override="${2:?--audio requires a path}"; shift 2 ;;
        -h|--help)
            echo 'Usage: run-meeting-fake-audio-check.sh [--output <json>] [--audio <fixture>]'
            exit 0 ;;
        *) echo "Unknown argument: $1" >&2; exit 2 ;;
    esac
done

write_not_run_json() {
    local reason="$1"
    python3 - "$output_path" "$reason" <<'PY'
import datetime, json, pathlib, sys
path = pathlib.Path(sys.argv[1])
reason = sys.argv[2]
path.parent.mkdir(parents=True, exist_ok=True)
now = datetime.datetime.now(datetime.timezone(datetime.timedelta(hours=9)))
items = [
    ("fake-voice-fixture", "가짜 음성 파일 읽기·PCM 변환"),
    ("post-recording-transcribe-save-reopen", "녹음 이후 가짜 음성 전사 → 저장 → 다시 열기"),
    ("refined-failure-guidance-retry", "정밀 전사 오류 안내와 재시도"),
    ("diarization-failure-guidance-retry", "화자 분리 오류 안내와 재시도"),
    ("missing-original-guidance-recovery", "원본 누락 오류 안내와 복구"),
]
manual = [
    {"id": "manual-real-microphone-recording",
     "title": "실제 마이크 하드웨어 입력으로 녹음 시작 → 실시간 전사 → 중지 → 정밀 전사 → 저장·재열기",
     "reason": "실제 마이크 권한과 입력 장치가 필요하며 자동 검사는 마이크·화면 캡처를 열지 않습니다.",
     "status": "not_run"},
    {"id": "manual-installed-speech-model-accuracy",
     "title": "설치된 Apple 한국어 음성 모델의 실제 전사 정확도와 오프라인 동작",
     "reason": "자동 검사는 가짜 추론으로 저장·오류 경로를 검증하며 모델 다운로드·실제 추론은 실행하지 않습니다.",
     "status": "not_run"},
    {"id": "manual-screen-review",
     "title": "회의록 화면의 전사·오류 안내·저장 재시도 표시 확인",
     "reason": "화면 조작이 필요한 검증은 이 headless 검사에 포함하지 않으며 화면 잠금 해제·사용자 입력 유휴 5분 이상 조건에서 별도로 실행해야 합니다.",
     "status": "not_run"},
]
results = [{"id": i, "title": t, "status": "not_run", "detail": reason} for i, t in items]
results += [{"id": m["id"], "title": m["title"], "status": "not_run",
             "detail": m["reason"], "manual": True} for m in manual]
report = {
    "schemaVersion": 1,
    "generatedAt": now.isoformat(timespec="seconds"),
    "platform": sys.platform,
    "screenRequired": False,
    "audioFixture": {"path": "", "source": "unavailable", "durationSeconds": None, "sampleRate": None},
    "results": results,
    "summary": {"passed": 0, "failed": 0, "notRun": len(results), "total": len(results)},
    "remainingManualChecks": manual,
}
path.write_text(json.dumps(report, ensure_ascii=False, indent=2, sort_keys=True) + "\n")
PY
}

if [[ "$(uname -s)" != Darwin ]]; then
    write_not_run_json "이 검사는 macOS 26 이상에서만 실행할 수 있습니다."
    echo 'SKIP: fake-audio meeting checks require macOS.'
    exit 77
fi
macos_version="$(sw_vers -productVersion)"
if (( ${macos_version%%.*} < 26 )); then
    write_not_run_json "macOS 26 이상이 필요합니다(현재 $macos_version)."
    echo "SKIP: macOS 26 or newer is required for the meeting sources (current $macos_version)."
    exit 77
fi

mkdir -p "$(dirname "$output_path")"
output_path="$(python3 -c 'import os,sys; print(os.path.abspath(sys.argv[1]))' "$output_path")"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/worklog-meeting-fake-audio.XXXXXX")"
cleanup() {
    python3 - "$check_dir" <<'PY'
import pathlib, shutil, sys
folder = pathlib.Path(sys.argv[1])
if folder.name.startswith('worklog-meeting-fake-audio.') and folder.is_dir():
    shutil.rmtree(folder)
PY
}
trap cleanup EXIT

if [[ -n "$audio_override" ]]; then
    audio_path="$audio_override"
    audio_source="provided-fixture"
else
    audio_path="$check_dir/fake-voice.aiff"
    if command -v say >/dev/null 2>&1 \
        && say -v Yuna -o "$audio_path" '오늘 회의에서는 다음 주 출시 계획을 논의했습니다. 민수는 금요일까지 테스트를 완료하고 지수는 회의록을 작성합니다.' >/dev/null 2>&1 \
        && [[ -s "$audio_path" ]]; then
        audio_source="synthesized-yuna"
    else
        audio_path="$check_dir/fake-voice.wav"
        python3 - "$audio_path" <<'PY'
import math, struct, sys, wave
path = sys.argv[1]
rate = 16000
seconds = 3
with wave.open(path, 'wb') as out:
    out.setnchannels(1)
    out.setsampwidth(2)
    out.setframerate(rate)
    frames = bytearray()
    for index in range(rate * seconds):
        value = int(0.18 * 32767 * (math.sin(2 * math.pi * 220 * index / rate)
                  + 0.4 * math.sin(2 * math.pi * 440 * index / rate)))
        frames += struct.pack('<h', max(-32768, min(32767, value)))
    out.writeframes(bytes(frames))
PY
        audio_source="generated-tone-fixture"
    fi
fi

cache_dir="${WORKLOG_FAKE_AUDIO_CACHE_DIR:-$repo_root/.build/maclab/meeting-fake-audio-check}"
mkdir -p "$cache_dir/ModuleCache"
core_sources=(
    Sources/WorkLogCore/Support/Clock.swift
    Sources/WorkLogCore/Support/WorkDate.swift
    Sources/WorkLogCore/Support/Errors.swift
    Sources/WorkLogCore/Support/JSON.swift
    Sources/WorkLogCore/Support/SensitiveText.swift
    Sources/WorkLogCore/Support/MeetingMonotonicClock.swift
    Sources/WorkLogCore/Diagnostics/DiagnosticEvent.swift
    Sources/WorkLogCore/Diagnostics/DiagnosticLogStore.swift
    Sources/WorkLogCore/Domain/Models.swift
    Sources/WorkLogCore/Storage/SQLiteDatabase.swift
    Sources/WorkLogCore/Search/SearchSchema.swift
    Sources/WorkLogCore/Storage/CaptureDraftSchema.swift
    Sources/WorkLogCore/Storage/MemoHistorySchema.swift
    Sources/WorkLogCore/Storage/TaskProjectIntervalSchema.swift
    Sources/WorkLogCore/Storage/WorkSchema.swift
    Sources/WorkLogCore/Storage/WorkRepository.swift
    Sources/WorkLogCore/Storage/WorkRepository+Records.swift
    Sources/WorkLogCore/Storage/WorkRepository+Tasks.swift
    Sources/WorkLogCore/Storage/WorkRepository+Bounds.swift
    Sources/WorkLogCore/Meetings/MeetingModels.swift
    Sources/WorkLogCore/Meetings/MeetingSchema.swift
    Sources/WorkLogCore/Meetings/MeetingAudioModels.swift
    Sources/WorkLogCore/Meetings/MeetingAudioStore.swift
    Sources/WorkLogCore/Meetings/MeetingAudioStore+Decoding.swift
    Sources/WorkLogCore/Meetings/MeetingAudioTimeline.swift
    Sources/WorkLogCore/Meetings/MeetingPreviewPipeline.swift
    Sources/WorkLogCore/Meetings/MeetingFinalWindowing.swift
    Sources/WorkLogCore/Meetings/MeetingProcessingReuse.swift
    Sources/WorkLogCore/Meetings/MeetingSummaryContract.swift
    Sources/WorkLogCore/Meetings/MeetingOperationFailure.swift
    Sources/WorkLogCore/Meetings/MeetingService.swift
    Sources/WorkLogCore/AI/AIOutputGuard.swift
)
app_sources=(
    Sources/WorkLogApp/MeetingAudioArchive.swift
    Sources/WorkLogApp/MeetingPCMReader.swift
    Sources/WorkLogApp/MeetingPostProcessing.swift
    Sources/WorkLogApp/MeetingFailurePresentation.swift
    Sources/WorkLogApp/AppDiagnostics.swift
    Sources/WorkLogApp/MeetingModelRegistry.swift
)
hash_inputs=("${core_sources[@]}" "${app_sources[@]}"
    Sources/WorkLogApp/MeetingLocalModels.swift
    Sources/WorkLogApp/MeetingAudioCapture.swift
    Sources/WorkLogCore/Integrations/ActivityImportStore.swift
    scripts/maclab/meeting-fake-audio-check.swift
    scripts/maclab/extract-meeting-error-contracts.py)
source_hash="$(cd "$repo_root" && shasum -a 256 "${hash_inputs[@]}" | shasum -a 256 | awk '{print $1}')"

build_harness() {
    python3 - "$repo_root" "$cache_dir" <<'PY'
import pathlib, sys
root = pathlib.Path(sys.argv[1])
out = pathlib.Path(sys.argv[2])
src = (root / 'Sources/WorkLogCore/Integrations/ActivityImportStore.swift').read_text()
start = src.index('public enum ActivityImportSchema')
end = src.index('\n}', start) + 2
(out / 'ActivityImportSchema.swift').write_text('import Foundation\n' + src[start:end] + '\n')
src = (root / 'Sources/WorkLogApp/MeetingLocalModels.swift').read_text()
end = src.index('@Observable')
(out / 'MeetingLocalModelsCore.swift').write_text(src[:end] + '\n#endif\n')
PY
    python3 "$repo_root/scripts/maclab/extract-meeting-error-contracts.py" "$repo_root" "$cache_dir/MeetingCaptureError.swift" --capture-only
    cat > "$cache_dir/AIStubs.swift" <<'SW'
import Foundation
public enum AIJobType: String, Codable, Sendable, CaseIterable { case meetingSummary = "meeting_summary" }
public struct SkillRef: Codable, Hashable, Sendable { public var name: String; public var path: String?; public var contentHash: String?; public init(name: String, path: String? = nil, contentHash: String? = nil) { self.name = name; self.path = path; self.contentHash = contentHash } }
public struct AIJobOutput: Codable, Hashable, Sendable { public var rawJSON: String; public var model: String?; public var providerRef: String?; public init(rawJSON: String, model: String? = nil, providerRef: String? = nil) { self.rawJSON = rawJSON; self.model = model; self.providerRef = providerRef } }
public struct AIJobRequest: Sendable, Hashable { public var jobType: AIJobType; public var instructions: String; public var payloadJSON: String; public var regenerationNonce: String?; public init(jobType: AIJobType, periodStart: WorkDate? = nil, periodEndExclusive: WorkDate? = nil, instructions: String, payloadJSON: String, templateVersionId: String? = nil, skill: SkillRef? = nil, regenerationNonce: String? = nil) { self.jobType = jobType; self.instructions = instructions; self.payloadJSON = payloadJSON; self.regenerationNonce = regenerationNonce } }
public struct AIJobResult: Sendable { public var job: AIJob; public var output: AIJobOutput?; public init(job: AIJob, output: AIJobOutput?, reusedExisting: Bool = false) { self.job = job; self.output = output } }
public struct AIProviderError: Error, Equatable, Sendable { public var errorClass: AIErrorClass; public var message: String; public init(_ errorClass: AIErrorClass, _ message: String) { self.errorClass = errorClass; self.message = message } }
public final class AIJobRunner: @unchecked Sendable {
    public let outputGuard = AIOutputGuard()
    public init() {}
    public static func decodingProblem(_ error: Error) -> String { "fixture decode problem" }
    public func submit(_ request: AIJobRequest, preflight: (@Sendable () async throws -> Void)? = nil, check: (AIJobOutput) -> [String]) async throws -> AIJobResult { throw WorkLogError.validation("fixture AI runner is disabled") }
}
extension WorkRepository { public func updateAIJob(_ job: AIJob) throws {} }
extension AIErrorClass { public var userGuidance: String { "fixture guidance" } }
SW
    cat > "$cache_dir/Stubs.swift" <<'SW'
import Foundation
import WorkLogCore
struct MeetingSpeakerTurn: Sendable, Equatable { let start: Double; let end: Double; let speakerID: Int }
struct MeetingDiarizationResult: Sendable { let turns: [MeetingSpeakerTurn]; let centroids: [Int: [Float]] }
actor MeetingWhisperEngine {
    init(models: MeetingLocalModelStore, profile: MeetingModelRole = .live) {}
    func transcribe(samples: [Float], language: String?) async throws -> [MeetingRecognizedSpan] { throw MeetingLocalModelError.missing(.final) }
    func unload() async {}
}
actor MeetingDiarizationEngine {
    init(models: MeetingLocalModelStore) {}
    func diarize(samples: [Float], progress: (@Sendable (Double) -> Void)?) async throws -> MeetingDiarizationResult { throw MeetingLocalModelError.missing(.diarization) }
    func unload() async {}
}
SW
    local target="$(uname -m)-apple-macos26.0"
    local -a core_paths=() app_paths=()
    local source
    for source in "${core_sources[@]}"; do core_paths+=("$repo_root/$source"); done
    for source in "${app_sources[@]}"; do app_paths+=("$repo_root/$source"); done
    xcrun swiftc -module-cache-path "$cache_dir/ModuleCache" -emit-library -emit-module \
        -module-name WorkLogCore -swift-version 5 -target "$target" \
        -I "$repo_root/Sources/CSQLite" -lsqlite3 \
        "${core_paths[@]}" "$cache_dir/ActivityImportSchema.swift" "$cache_dir/AIStubs.swift" \
        -emit-module-path "$cache_dir/WorkLogCore.swiftmodule" -o "$cache_dir/libWorkLogCore.dylib"
    xcrun swiftc -module-cache-path "$cache_dir/ModuleCache" -swift-version 5 -target "$target" \
        -I "$cache_dir" -I "$repo_root/Sources/CSQLite" -L "$cache_dir" -lWorkLogCore \
        -Xlinker -rpath -Xlinker "$cache_dir" -lsqlite3 \
        "${app_paths[@]}" "$cache_dir/MeetingLocalModelsCore.swift" \
        "$cache_dir/MeetingCaptureError.swift" "$cache_dir/Stubs.swift" \
        "$repo_root/scripts/maclab/meeting-fake-audio-check.swift" -o "$cache_dir/check"
}

if [[ ! -x "$cache_dir/check" || ! -f "$cache_dir/sources.sha256" \
      || "$(cat "$cache_dir/sources.sha256")" != "$source_hash" ]]; then
    rm -f "$cache_dir/sources.sha256"
    if ! build_harness > "$check_dir/build.log" 2>&1; then
        tail -40 "$check_dir/build.log" >&2
        write_not_run_json "가짜 음성 검사 하네스를 컴파일하지 못했습니다."
        exit 1
    fi
    printf '%s\n' "$source_hash" > "$cache_dir/sources.sha256"
fi

set +e
if sandbox-exec -p '(version 1)(allow default)' /usr/bin/true >/dev/null 2>&1; then
    WORKLOG_DIAGNOSTICS_DISABLED=1 sandbox-exec -p '(version 1)(allow default)(deny network*)' \
        "$cache_dir/check" --root "$check_dir/run" --audio "$audio_path" \
        --audio-source "$audio_source" --output "$output_path"
else
    WORKLOG_DIAGNOSTICS_DISABLED=1 \
        "$cache_dir/check" --root "$check_dir/run" --audio "$audio_path" \
        --audio-source "$audio_source" --output "$output_path"
fi
status=$?
set -e
if [[ ! -s "$output_path" ]]; then
    write_not_run_json "가짜 음성 검사 하네스가 결과 JSON을 만들지 못했습니다(exit $status)."
fi
exit "$status"
