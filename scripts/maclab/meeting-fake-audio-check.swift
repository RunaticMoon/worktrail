#if os(macOS)
import AVFoundation
import Foundation
import WorkLogCore

private struct CheckFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

private func require(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
    guard try condition() else { throw CheckFailure(message) }
}

private actor FakeTranscriber: MeetingFileTranscribing {
    let texts: [String]
    let missingRole: MeetingModelRole?
    private var calls = 0
    private var unloads = 0
    private var samplesSeen = 0
    private var sawSignal = false

    init(texts: [String], missingRole: MeetingModelRole? = nil) {
        self.texts = texts
        self.missingRole = missingRole
    }

    func transcribe(samples: [Float], language: String?) async throws -> [MeetingRecognizedSpan] {
        calls += 1
        samplesSeen += samples.count
        if samples.contains(where: { abs($0) > 0.0001 }) { sawSignal = true }
        if let missingRole { throw MeetingLocalModelError.missing(missingRole) }
        guard language == "ko", !samples.isEmpty, samples.count <= 30 * 16_000,
              samples.allSatisfy(\.isFinite) else {
            throw CheckFailure("가짜 전사기가 잘못된 음성 구간을 받았습니다.")
        }
        let duration = Double(samples.count) / 16_000
        let step = duration / Double(max(1, texts.count))
        return texts.enumerated().map { index, text in
            MeetingRecognizedSpan(start: Double(index) * step, end: Double(index + 1) * step, text: text)
        }
    }

    func unload() async { unloads += 1 }

    func stats() -> (calls: Int, unloads: Int, samples: Int, sawSignal: Bool) {
        (calls, unloads, samplesSeen, sawSignal)
    }
}

private actor FakeDiarizer: MeetingFileDiarizing {
    let missingRole: MeetingModelRole?
    private var calls = 0
    private var unloads = 0

    init(missingRole: MeetingModelRole? = nil) { self.missingRole = missingRole }

    func diarize(samples: [Float], progress: (@Sendable (Double) -> Void)?) async throws -> MeetingDiarizationResult {
        calls += 1
        if let missingRole { throw MeetingLocalModelError.missing(missingRole) }
        guard !samples.isEmpty, samples.count <= 120 * 16_000, samples.allSatisfy(\.isFinite) else {
            throw CheckFailure("가짜 화자 분리기가 잘못된 음성 구간을 받았습니다.")
        }
        return .init(turns: [.init(start: 0, end: Double(samples.count) / 16_000, speakerID: 1)],
                     centroids: [1: [1, 0, 0]])
    }

    func unload() async { unloads += 1 }

    func stats() -> (calls: Int, unloads: Int) { (calls, unloads) }
}

private struct AudioFixtureInfo: Codable {
    let path: String
    let source: String
    let durationSeconds: Double?
    let sampleRate: Double?
}

private struct ItemResult: Codable {
    let id: String
    let title: String
    let status: String
    let detail: String
    let durationSeconds: Double?
    let manual: Bool?
}

private struct ManualCheck: Codable {
    let id: String
    let title: String
    let reason: String
    let status: String
}

private struct Summary: Codable {
    let passed: Int
    let failed: Int
    let notRun: Int
    let total: Int
}

private struct Report: Codable {
    let schemaVersion: Int
    let generatedAt: String
    let platform: String
    let screenRequired: Bool
    let audioFixture: AudioFixtureInfo
    let results: [ItemResult]
    let summary: Summary
    let remainingManualChecks: [ManualCheck]
}

private struct Fixture {
    let root: URL
    let repo: WorkRepository
    let store: MeetingAudioStore
    let archive: MeetingAudioArchive
    let meeting: Meeting
    let recording: MeetingRecording
    let trackURL: URL
    let originalBytes: Data
}

private func kstNow() -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withColonSeparatorInTimeZone]
    formatter.timeZone = TimeZone(identifier: "Asia/Seoul")!
    return formatter.string(from: Date())
}

private func makeRepo(root: URL) throws -> (repo: WorkRepository, dbPath: String) {
    let dbPath = root.appendingPathComponent("data/work/work.sqlite").path
    let db = try SQLiteDatabase(path: dbPath)
    let repo = try WorkRepository(db: db,
        clock: FixedClock(Date(timeIntervalSince1970: 1_700_000_000)),
        ids: SequentialIDGenerator(prefix: "fake-audio"), calendar: WorkCalendar())
    return (repo, dbPath)
}

private func makeRecordingFixture(root: URL, audioURL: URL) async throws -> Fixture {
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let (repo, _) = try makeRepo(root: root)
    let service = MeetingService(repo: repo)
    let meeting = try service.create(title: "가짜 음성 회의", workDate: WorkDate("2026-10-10")!)
    let store = MeetingAudioStore(repo: repo)
    let recording = try store.createRecording(meetingID: meeting.id)
    let archive = MeetingAudioArchive(root: root.appendingPathComponent("data/meeting-recordings", isDirectory: true))
    let writer = try MeetingAudioArchiveWriter(archive: archive, recordingID: recording.id, meetingID: meeting.id,
        clock: FixedClock(Date(timeIntervalSince1970: 1_700_000_000)),
        onPCM: { _ in }, onLevel: { _, _ in }, onFailure: { _ in })
    try await MeetingPCMReader.readChunks(url: audioURL, seconds: 1) { chunk in
        let packet = try MeetingCapturedPCM.copy(track: .microphone, buffer: chunk.buffer,
                                                relativeStartSeconds: chunk.relativeStartSeconds)
        try await writer.appendForImport(packet)
    }
    let snapshot = await writer.finish()
    try require(snapshot.status == .archived && snapshot.error == nil && !snapshot.tracks.isEmpty,
                "가짜 음성 원본을 보관하지 못했습니다: \(snapshot.error ?? snapshot.status.rawValue)")
    for item in snapshot.tracks {
        let track = try store.addTrack(recordingID: recording.id, kind: .microphone,
            relativePath: item.relativePath, sampleRate: item.sampleRate,
            channels: Int(item.channelCount), startOffset: item.startOffset)
        _ = try store.updateTrack(id: track.id, expectedRevision: track.revision, fileState: .available,
                                  duration: item.duration, startOffset: item.startOffset)
    }
    _ = try store.updateRecordingState(id: recording.id, expectedRevision: recording.revision, state: .completed)
    let tracks = try store.tracks(recordingID: recording.id)
    guard let savedTrack = tracks.first else { throw CheckFailure("저장된 음성 트랙이 없습니다.") }
    let trackURL = try archive.resolveTrackURL(relativePath: savedTrack.relativePath)
    let bytes = try Data(contentsOf: trackURL)
    try require(!bytes.isEmpty, "보관된 가짜 음성 파일이 비어 있습니다.")
    return Fixture(root: root, repo: repo, store: store, archive: archive, meeting: meeting,
                   recording: recording, trackURL: trackURL, originalBytes: bytes)
}

private func checkAudioFixture(_ url: URL, source: String) async throws -> (String, AudioFixtureInfo) {
    try require(FileManager.default.fileExists(atPath: url.path), "가짜 음성 파일이 없습니다: \(url.path)")
    let file = try AVAudioFile(forReading: url)
    try require(file.length > 0 && file.processingFormat.sampleRate > 0, "가짜 음성 파일을 읽을 수 없습니다.")
    final class Probe: @unchecked Sendable {
        let lock = NSLock()
        var chunks = 0
        var samples = 0
        var peak: Float = 0
    }
    let probe = Probe()
    try await MeetingPCMReader.readChunks(url: url, seconds: 1) { chunk in
        let converted = try MeetingPCMReader.convert(chunk.buffer)
        probe.lock.lock()
        probe.chunks += 1
        probe.samples += converted.count
        probe.peak = max(probe.peak, converted.map { abs($0) }.max() ?? 0)
        probe.lock.unlock()
    }
    probe.lock.lock()
    let chunks = probe.chunks, samples = probe.samples, peak = probe.peak
    probe.lock.unlock()
    try require(chunks > 0 && samples > 0 && peak > 0.0001, "가짜 음성이 무음이거나 변환되지 않았습니다.")
    let duration = Double(file.length) / file.processingFormat.sampleRate
    let info = AudioFixtureInfo(path: url.path, source: source, durationSeconds: duration,
                                sampleRate: file.processingFormat.sampleRate)
    return ("가짜 음성 \(String(format: "%.2f", duration))초를 실제 PCM 리더로 읽고 16kHz 모노로 변환했습니다.", info)
}

private func transcribeAndSaveReopen(root: URL, audioURL: URL) async throws -> String {
    let fixture = try await makeRecordingFixture(root: root, audioURL: audioURL)
    let models = MeetingLocalModelStore(root: fixture.root.appendingPathComponent("models", isDirectory: true))
    let transcriber = FakeTranscriber(texts: [
        "오늘 회의에서는 다음 주 출시 계획을 논의했습니다.",
        "민수는 금요일까지 테스트를 완료하고 지수는 회의록을 작성합니다."
    ])
    var progress: [String] = []
    try await MeetingPostProcessing.run(recordingID: fixture.recording.id, store: fixture.store,
        archive: fixture.archive, models: models, preferences: MeetingAudioPreferences(),
        mode: .refinedOnly, transcriber: transcriber, speakerEngine: nil) { message in progress.append(message) }
    let stats = await transcriber.stats()
    try require(stats.calls > 0 && stats.unloads == 1 && stats.samples > 0 && stats.sawSignal,
                "가짜 음성에서 실제 추론 입력이 만들어지지 않았습니다.")
    let runs = try fixture.store.runs(meetingID: fixture.meeting.id)
    guard let refined = runs.first(where: { $0.stage == .refined && $0.status == .completed }) else {
        throw CheckFailure("정밀 전사 버전이 저장되지 않았습니다.")
    }
    let segments = try fixture.store.segments(runID: refined.id)
    try require(segments.count == 2 && segments.allSatisfy { !$0.text.isEmpty },
                "정밀 전사 구간이 저장되지 않았습니다.")
    try require(try Data(contentsOf: fixture.trackURL) == fixture.originalBytes,
                "전사 과정에서 원본 가짜 음성이 변경되었습니다.")
    let activated = try fixture.store.activateRun(meetingID: fixture.meeting.id, runID: refined.id,
                                                   expectedMeetingRevision: fixture.meeting.revision)
    let saved = try MeetingService(repo: fixture.repo).update(id: fixture.meeting.id,
        expectedRevision: activated.revision, title: "가짜 음성 회의 · 저장 확인",
        workDate: activated.workDate, transcript: activated.transcript, notes: "가짜 음성 검사 메모")
    try require(!saved.transcript.isEmpty && saved.notes == "가짜 음성 검사 메모",
                "활성 전사와 메모를 저장하지 못했습니다.")

    let dbPath = fixture.root.appendingPathComponent("data/work/work.sqlite").path
    let reopenedRepo = try WorkRepository(db: SQLiteDatabase(path: dbPath),
        clock: FixedClock(Date(timeIntervalSince1970: 1_700_000_000)),
        ids: SequentialIDGenerator(prefix: "reopen"), calendar: WorkCalendar())
    let reopenedMeeting = try MeetingService(repo: reopenedRepo).meeting(id: fixture.meeting.id)
    try require(reopenedMeeting?.title == saved.title && reopenedMeeting?.transcript == saved.transcript
                && reopenedMeeting?.notes == saved.notes && reopenedMeeting?.activeTranscriptRunID == refined.id,
                "새 저장소에서 회의·전사·메모를 다시 열지 못했습니다.")
    let reopenedStore = MeetingAudioStore(repo: reopenedRepo)
    let reopenedSegments = try reopenedStore.segments(runID: refined.id)
    try require(reopenedSegments.map(\.text) == segments.map(\.text),
                "재열기 후 전사 구간이 달라졌습니다.")
    let reopenedTracks = try reopenedStore.tracks(recordingID: fixture.recording.id)
    try require(reopenedTracks.count == 1 && reopenedTracks.allSatisfy { $0.fileState == .available },
                "재열기 후 원본 음성 트랙 상태가 올바르지 않습니다.")
    let reopenedURL = try fixture.archive.resolveTrackURL(relativePath: reopenedTracks[0].relativePath)
    try require(try Data(contentsOf: reopenedURL) == fixture.originalBytes,
                "재열기 후 원본 가짜 음성 바이트가 달라졌습니다.")
    return "가짜 음성 \(String(format: "%.2f", segments.map(\.end).max() ?? 0))초 구간을 전사(\(progress.count)단계) → 활성 전사·메모 저장 → 새 저장소에서 재열기; 원본 바이트 보존"
}

private func refinedFailureGuidanceRetry(root: URL, audioURL: URL) async throws -> String {
    let fixture = try await makeRecordingFixture(root: root, audioURL: audioURL)
    let models = MeetingLocalModelStore(root: fixture.root.appendingPathComponent("models", isDirectory: true))
    let failing = FakeTranscriber(texts: [], missingRole: .final)
    var failure: MeetingFinalizationFailure?
    do {
        try await MeetingPostProcessing.run(recordingID: fixture.recording.id, store: fixture.store,
            archive: fixture.archive, models: models, preferences: MeetingAudioPreferences(),
            mode: .refinedOnly, transcriber: failing, speakerEngine: nil, progress: { _ in })
    } catch let caught as MeetingFinalizationFailure { failure = caught } catch { throw error }
    guard let failure else { throw CheckFailure("모델 누락 실패가 오류로 전달되지 않았습니다.") }
    try require(failure.phase == .refined && failure.retryRefinedRunID == nil,
                "정밀 전사 실패 단계가 올바르지 않습니다.")
    let diagnostic = MeetingFailurePresentation.failure(for: failure.underlying, phase: .refined)
    try require(diagnostic.reason == .modelMissing, "모델 누락 원인이 분류되지 않았습니다.")
    let message = failure.message
    try require(message.contains("정밀 전사를 완료하지 못했습니다")
                && message.contains("원본과 기존 전사·메모는 보존했습니다")
                && message.contains("회의록 화면의 ‘로컬 모델 준비’")
                && message.contains("‘정밀 전사만’ 새로 실행해 주세요")
                && !message.contains("설정에서"), "모델 누락 안내가 복구 경로를 설명하지 않습니다: \(message)")
    try require(try Data(contentsOf: fixture.trackURL) == fixture.originalBytes,
                "정밀 전사 실패 후 원본 가짜 음성이 변경되었습니다.")
    let failedRuns = try fixture.store.runs(meetingID: fixture.meeting.id)
    try require(failedRuns.contains { $0.stage == .refined && $0.status == .failed }
                && !failedRuns.contains { $0.stage == .refined && $0.status == .completed },
                "실패한 전사 버전이 독립적으로 보존되지 않았습니다.")
    let retry = FakeTranscriber(texts: ["재시도한 가짜 정밀 전사 원문"])
    try await MeetingPostProcessing.run(recordingID: fixture.recording.id, store: fixture.store,
        archive: fixture.archive, models: models, preferences: MeetingAudioPreferences(),
        mode: .refinedOnly, transcriber: retry, speakerEngine: nil, progress: { _ in })
    let retryStats = await retry.stats()
    let runs = try fixture.store.runs(meetingID: fixture.meeting.id)
    guard let completed = runs.first(where: { $0.stage == .refined && $0.status == .completed }) else {
        throw CheckFailure("정밀 전사 재시도가 완료되지 않았습니다.")
    }
    let texts = try fixture.store.segments(runID: completed.id).map(\.text)
    try require(retryStats.calls > 0 && texts == ["재시도한 가짜 정밀 전사 원문"],
                "정밀 전사 재시도 결과가 저장되지 않았습니다.")
    try require(try Data(contentsOf: fixture.trackURL) == fixture.originalBytes,
                "정밀 전사 재시도 후 원본 가짜 음성이 변경되었습니다.")
    return "모델 누락 안내(‘로컬 모델 준비’·‘정밀 전사만’·보존) 확인, 실패 버전·원본 보존, 같은 원본으로 재시도 성공"
}

private func diarizationFailureGuidanceRetry(root: URL, audioURL: URL) async throws -> String {
    let fixture = try await makeRecordingFixture(root: root, audioURL: audioURL)
    let models = MeetingLocalModelStore(root: fixture.root.appendingPathComponent("models", isDirectory: true))
    let transcriber = FakeTranscriber(texts: ["화자 분리 실패 전 정밀 전사 원문"])
    let failing = FakeDiarizer(missingRole: .diarization)
    var failure: MeetingFinalizationFailure?
    do {
        try await MeetingPostProcessing.run(recordingID: fixture.recording.id, store: fixture.store,
            archive: fixture.archive, models: models, preferences: MeetingAudioPreferences(),
            mode: .refinedAndDiarized, transcriber: transcriber, speakerEngine: failing, progress: { _ in })
    } catch let caught as MeetingFinalizationFailure { failure = caught } catch { throw error }
    guard let failure else { throw CheckFailure("화자 분리 실패가 오류로 전달되지 않았습니다.") }
    try require(failure.phase == .diarization && failure.retryRefinedRunID != nil,
                "화자 분리 실패가 완료된 정밀 전사 재사용 안내로 이어지지 않았습니다.")
    let message = failure.message
    try require(message.contains("화자 분리를 완료하지 못했습니다")
                && message.contains("완료된 정밀 전사와 원본·메모는 보존했습니다")
                && message.contains("화자 분리만 재시도할 수 있습니다"),
                "화자 분리 실패 안내가 복구 경로를 설명하지 않습니다: \(message)")
    let runs = try fixture.store.runs(meetingID: fixture.meeting.id)
    guard let refined = runs.first(where: { $0.stage == .refined && $0.status == .completed }) else {
        throw CheckFailure("화자 분리 실패 전에 완료된 정밀 전사가 없습니다.")
    }
    try require(runs.contains { $0.stage == .diarized && $0.status == .failed },
                "실패한 화자 분리 버전이 보존되지 않았습니다.")
    try require(try Data(contentsOf: fixture.trackURL) == fixture.originalBytes,
                "화자 분리 실패 후 원본 가짜 음성이 변경되었습니다.")
    let retryTranscriber = FakeTranscriber(texts: ["호출되면 안 됨"])
    let retryDiarizer = FakeDiarizer()
    try await MeetingPostProcessing.run(recordingID: fixture.recording.id, store: fixture.store,
        archive: fixture.archive, models: models, preferences: MeetingAudioPreferences(),
        mode: .diarizationOnly, sourceRunID: refined.id,
        transcriber: retryTranscriber, speakerEngine: retryDiarizer, progress: { _ in })
    let transcriberStats = await retryTranscriber.stats()
    let diarizerStats = await retryDiarizer.stats()
    try require(transcriberStats.calls == 0 && diarizerStats.calls == 1,
                "화자 분리만 재시도해야 하는데 정밀 전사를 다시 호출했습니다.")
    let after = try fixture.store.runs(meetingID: fixture.meeting.id)
    guard let diarized = after.first(where: { $0.stage == .diarized && $0.status == .completed }) else {
        throw CheckFailure("화자 분리 재시도가 완료되지 않았습니다.")
    }
    let diarizedSegments = try fixture.store.segments(runID: diarized.id)
    try require(diarizedSegments.count == 1 && diarizedSegments[0].speakerID != nil,
                "화자 분리 재시도 결과에 화자가 저장되지 않았습니다.")
    try require(try Data(contentsOf: fixture.trackURL) == fixture.originalBytes,
                "화자 분리 재시도 후 원본 가짜 음성이 변경되었습니다.")
    return "화자 분리 실패 안내(완료 전사·원본 보존, 화자 분리만 재시도) 확인, 정밀 전사 재호출 0회·재시도 성공"
}

private func missingOriginalGuidanceRecovery(root: URL, audioURL: URL) async throws -> String {
    let fixture = try await makeRecordingFixture(root: root, audioURL: audioURL)
    let models = MeetingLocalModelStore(root: fixture.root.appendingPathComponent("models", isDirectory: true))
    try FileManager.default.removeItem(at: fixture.trackURL)
    let failing = FakeTranscriber(texts: ["호출되면 안 됨"])
    var failure: MeetingFinalizationFailure?
    do {
        try await MeetingPostProcessing.run(recordingID: fixture.recording.id, store: fixture.store,
            archive: fixture.archive, models: models, preferences: MeetingAudioPreferences(),
            mode: .refinedOnly, transcriber: failing, speakerEngine: nil, progress: { _ in })
    } catch let caught as MeetingFinalizationFailure { failure = caught } catch { throw error }
    guard let failure else { throw CheckFailure("원본 누락 실패가 오류로 전달되지 않았습니다.") }
    let message = failure.message
    try require(failure.phase == .refined && message.contains("원본과 기존 전사·메모는 보존했습니다")
                && message.contains("원본 상태를 확인한 뒤 ‘정밀 전사만’ 새로 실행해 주세요"),
                "원본 누락 안내가 복구 경로를 설명하지 않습니다: \(message)")
    let failedStats = await failing.stats()
    try require(failedStats.calls == 0, "원본이 없는데 추론을 시도했습니다.")
    try FileManager.default.createDirectory(at: fixture.trackURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try fixture.originalBytes.write(to: fixture.trackURL, options: .atomic)
    let retry = FakeTranscriber(texts: ["원본 복원 후 정밀 전사 원문"])
    try await MeetingPostProcessing.run(recordingID: fixture.recording.id, store: fixture.store,
        archive: fixture.archive, models: models, preferences: MeetingAudioPreferences(),
        mode: .refinedOnly, transcriber: retry, speakerEngine: nil, progress: { _ in })
    let retryStats = await retry.stats()
    let runs = try fixture.store.runs(meetingID: fixture.meeting.id)
    guard let completed = runs.first(where: { $0.stage == .refined && $0.status == .completed }) else {
        throw CheckFailure("원본 복원 후 정밀 전사가 완료되지 않았습니다.")
    }
    let texts = try fixture.store.segments(runID: completed.id).map(\.text)
    try require(retryStats.calls > 0 && texts == ["원본 복원 후 정밀 전사 원문"],
                "원본 복원 후 정밀 전사 결과가 저장되지 않았습니다.")
    try require(try Data(contentsOf: fixture.trackURL) == fixture.originalBytes,
                "원본 복원 후 가짜 음성 바이트가 달라졌습니다.")
    return "원본 누락 시 안내·추론 미호출 확인, 원본 복원 후 재시도 성공 및 바이트 보존"
}

@main struct MeetingFakeAudioCheck {
    static func main() async {
        var rootPath = ""
        var audioPath = ""
        var audioSource = "unknown"
        var outputPath = ""
        var index = 1
        let args = CommandLine.arguments
        while index < args.count {
            switch args[index] {
            case "--root" where index + 1 < args.count: rootPath = args[index + 1]; index += 2
            case "--audio" where index + 1 < args.count: audioPath = args[index + 1]; index += 2
            case "--audio-source" where index + 1 < args.count: audioSource = args[index + 1]; index += 2
            case "--output" where index + 1 < args.count: outputPath = args[index + 1]; index += 2
            default: index += 1
            }
        }
        guard !rootPath.isEmpty, !audioPath.isEmpty, !outputPath.isEmpty else {
            fputs("Usage: meeting-fake-audio-check --root <dir> --audio <file> --audio-source <source> --output <json>\n", stderr)
            exit(2)
        }
        let root = URL(fileURLWithPath: rootPath, isDirectory: true).resolvingSymlinksInPath()
        let audioURL = URL(fileURLWithPath: audioPath)
        var results: [ItemResult] = []
        var fixtureInfo = AudioFixtureInfo(path: audioURL.path, source: audioSource, durationSeconds: nil, sampleRate: nil)
        let started = Date()

        func record(_ id: String, _ title: String, status: String, detail: String,
                    started: Date, manual: Bool = false) {
            results.append(ItemResult(id: id, title: title, status: status, detail: detail,
                durationSeconds: Date().timeIntervalSince(started), manual: manual ? true : nil))
        }

        let fixtureStart = Date()
        var fixturePassed = false
        do {
            let (detail, info) = try await checkAudioFixture(audioURL, source: audioSource)
            fixtureInfo = info
            record("fake-voice-fixture", "가짜 음성 파일 읽기·PCM 변환", status: "passed", detail: detail, started: fixtureStart)
            fixturePassed = true
        } catch {
            record("fake-voice-fixture", "가짜 음성 파일 읽기·PCM 변환", status: "failed",
                   detail: error.localizedDescription, started: fixtureStart)
        }

        let scenarios: [(String, String, (URL, URL) async throws -> String)] = [
            ("post-recording-transcribe-save-reopen", "녹음 이후 가짜 음성 전사 → 저장 → 다시 열기", transcribeAndSaveReopen),
            ("refined-failure-guidance-retry", "정밀 전사 오류 안내와 재시도", refinedFailureGuidanceRetry),
            ("diarization-failure-guidance-retry", "화자 분리 오류 안내와 재시도", diarizationFailureGuidanceRetry),
            ("missing-original-guidance-recovery", "원본 누락 오류 안내와 복구", missingOriginalGuidanceRecovery)
        ]
        for (id, title, body) in scenarios {
            let itemStart = Date()
            if !fixturePassed {
                record(id, title, status: "not_run", detail: "가짜 음성 파일 준비 실패로 실행하지 않았습니다.", started: itemStart)
                continue
            }
            do {
                let detail = try await body(root.appendingPathComponent(id, isDirectory: true), audioURL)
                record(id, title, status: "passed", detail: detail, started: itemStart)
            } catch {
                record(id, title, status: "failed", detail: error.localizedDescription, started: itemStart)
            }
        }

        let manualChecks = [
            ManualCheck(id: "manual-real-microphone-recording",
                title: "실제 마이크 하드웨어 입력으로 녹음 시작 → 실시간 전사 → 중지 → 정밀 전사 → 저장·재열기",
                reason: "실제 마이크 권한과 입력 장치가 필요하며 자동 검사는 마이크·화면 캡처를 열지 않습니다.",
                status: "not_run"),
            ManualCheck(id: "manual-installed-speech-model-accuracy",
                title: "설치된 Apple 한국어 음성 모델의 실제 전사 정확도와 오프라인 동작",
                reason: "자동 검사는 가짜 추론으로 저장·오류 경로를 검증하며 모델 다운로드·실제 추론은 실행하지 않습니다.",
                status: "not_run"),
            ManualCheck(id: "manual-screen-review",
                title: "회의록 화면의 전사·오류 안내·저장 재시도 표시 확인",
                reason: "화면 조작이 필요한 검증은 이 headless 검사에 포함하지 않으며 화면 잠금 해제·사용자 입력 유휴 5분 이상 조건에서 별도로 실행해야 합니다.",
                status: "not_run")
        ]
        for check in manualChecks {
            record(check.id, check.title, status: "not_run", detail: check.reason, started: Date(), manual: true)
        }

        let passed = results.filter { $0.status == "passed" }.count
        let failed = results.filter { $0.status == "failed" }.count
        let notRun = results.filter { $0.status == "not_run" }.count
        let report = Report(schemaVersion: 1, generatedAt: kstNow(),
            platform: "macOS \(ProcessInfo.processInfo.operatingSystemVersionString) \(unameMachine())",
            screenRequired: false, audioFixture: fixtureInfo, results: results,
            summary: Summary(passed: passed, failed: failed, notRun: notRun, total: results.count),
            remainingManualChecks: manualChecks)
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(report)
            try data.write(to: URL(fileURLWithPath: outputPath), options: .atomic)
        } catch {
            fputs("결과 JSON을 쓰지 못했습니다: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
        for item in results {
            let label = item.status == "passed" ? "통과" : item.status == "failed" ? "실패" : "실행 못 함"
            print("[\(label)] \(item.id): \(item.detail)")
        }
        print("요약: 통과 \(passed) · 실패 \(failed) · 실행 못 함 \(notRun) · 전체 \(results.count)")
        for check in manualChecks { print("남은 수동 확인: \(check.id) — \(check.reason)") }
        print("결과 JSON: \(outputPath)")
        print("화면 조작 필요: 아니오 (headless 가짜 음성 검사)")
        exit(failed == 0 && fixturePassed && passed > 0 ? 0 : 1)
    }

    private static func unameMachine() -> String {
        var info = utsname()
        uname(&info)
        return withUnsafePointer(to: &info.machine) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: Int(_SYS_NAMELEN)) { String(cString: $0) }
        }
    }
}
#endif
