#if os(macOS)
import Foundation
import CryptoKit
import WorkLogCore

protocol MeetingFileTranscribing: Sendable {
    func transcribe(samples: [Float], language: String?) async throws -> [MeetingRecognizedSpan]
    func unload() async
}
extension MeetingWhisperEngine: MeetingFileTranscribing {}
protocol MeetingFileDiarizing: Sendable {
    func diarize(samples: [Float], progress: (@Sendable (Double) -> Void)?) async throws -> MeetingDiarizationResult
    func unload() async
}
extension MeetingDiarizationEngine: MeetingFileDiarizing {}

struct MeetingRunConfiguration: Encodable {
    let preferences: MeetingAudioPreferences
    let stage: String
    var sourceFingerprint: String = ""
    let language = "ko"
    let task = "transcribe"
    let sampleRate = 16_000
    let maximumConcurrentInference = 1
    let automaticDownload = false
    let cloudFallback = false
    let llmCorrection = false
}

enum MeetingProcessingMode { case refinedOnly, refinedAndDiarized, diarizationOnly }

enum MeetingFinalizationPhase { case refined, diarization }

/// Retry advice is tied to the persisted source used by this attempt, never to an
/// unrelated older completed run. The underlying error is classified before display/logging.
struct MeetingFinalizationFailure: Error {
    let phase: MeetingFinalizationPhase
    let underlying: Error
    let retryRefinedRunID: String?

    var diagnostic: MeetingOperationFailure {
        MeetingFailurePresentation.failure(for: underlying, phase: phase == .refined ? .refined : .diarization)
    }

    var message: String {
        let remedy = MeetingFailurePresentation.modelRemedy(for: diagnostic).map { " " + $0 } ?? ""
        switch phase {
        case .refined:
            return "정밀 전사를 완료하지 못했습니다. 원본과 기존 전사·메모는 보존했습니다." + remedy
                + " 원본 상태를 확인한 뒤 ‘정밀 전사만’ 새로 실행해 주세요."
        case .diarization where retryRefinedRunID != nil:
            return "화자 분리를 완료하지 못했습니다. 완료된 정밀 전사와 원본·메모는 보존했습니다." + remedy
                + " 저장된 정밀 전사에 화자 분리만 재시도할 수 있습니다."
        case .diarization:
            return "화자 분리를 완료하지 못했습니다. 현재 원본·모델·설정에 맞는 정밀 전사를 재사용할 수 없습니다." + remedy
                + " 원본 상태를 확인한 뒤 ‘정밀 전사만’ 새로 실행해 주세요. 기존 전사·메모는 보존했습니다."
        }
    }
}

/// Bounded file windows; the final transcription model is completely unloaded before SpeakerKit loads.
/// `finalRole` selects the refined-transcription model (Whisper large-v3 or Cohere Transcribe).
/// Non-Whisper roles need an injected `transcriber`; this file never links their SDKs.
enum MeetingPostProcessing {
    static func run(recordingID: String, store: MeetingAudioStore, archive: MeetingAudioArchive,
                    models: MeetingLocalModelStore, preferences: MeetingAudioPreferences,
                    mode: MeetingProcessingMode = .refinedAndDiarized, sourceRunID: String? = nil,
                    finalRole: MeetingModelRole = .final,
                    transcriber: (any MeetingFileTranscribing)? = nil, speakerEngine: (any MeetingFileDiarizing)? = nil,
                    progress: @escaping @Sendable (String) async -> Void) async throws {
        var completedRefined: MeetingTranscriptRun?
        do {
            try await process(recordingID: recordingID, store: store, archive: archive, models: models,
                preferences: preferences, mode: mode, sourceRunID: sourceRunID, finalRole: finalRole,
                transcriber: transcriber, speakerEngine: speakerEngine,
                didCompleteRefined: { completedRefined = $0 }, progress: progress)
        } catch {
            if isCancellation(error) { throw CancellationError() }
            let retrySource: MeetingTranscriptRun?
            if let completedRefined, mode != .refinedOnly {
                retrySource = try? await reusableRefinedRun(recordingID: recordingID, store: store,
                    archive: archive, models: models, preferences: preferences, finalRole: finalRole,
                    sourceRunID: completedRefined.id, expectedRevision: completedRefined.revision)
            } else {
                retrySource = nil
            }
            try Task.checkCancellation()
            throw MeetingFinalizationFailure(
                phase: completedRefined != nil || mode == .diarizationOnly ? .diarization : .refined,
                underlying: error, retryRefinedRunID: retrySource?.id)
        }
    }

    private static func process(recordingID: String, store: MeetingAudioStore, archive: MeetingAudioArchive,
                                models: MeetingLocalModelStore, preferences: MeetingAudioPreferences,
                                mode: MeetingProcessingMode, sourceRunID: String?, finalRole: MeetingModelRole,
                                transcriber: (any MeetingFileTranscribing)?, speakerEngine: (any MeetingFileDiarizing)?,
                                didCompleteRefined: (MeetingTranscriptRun) -> Void,
                                progress: @escaping @Sendable (String) async -> Void) async throws {
        guard let recording = try store.recording(id: recordingID) else { throw WorkLogError.notFound("녹음") }
        let allTracks = try store.tracks(recordingID: recordingID)
        guard !allTracks.isEmpty, allTracks.allSatisfy({ $0.fileState == .available }) else {
            throw WorkLogError.validation("일부 원본 음성이 없거나 준비되지 않았습니다. 원본을 확인한 뒤 재시도하세요.")
        }
        let tracks = allTracks
        guard MeetingModelRole.finalRoles.contains(finalRole) else { throw MeetingLocalModelError.missing(finalRole) }
        let descriptor = try await models.descriptor(for: finalRole)
        let hashes = try tracks.map { try sourceHash($0, archive: archive) }
        let fingerprint = try sourceFingerprint(tracks, hashes: hashes)
        let settings = try refinedSettings(preferences: preferences, fingerprint: fingerprint)
        let accepted = try acceptedRefinedSettings(preferences: preferences, tracks: tracks, hashes: hashes, current: settings)
        let existing = try store.runs(meetingID: recording.meetingID)
        let reusable = try reusableRefinedRun(in: existing, store: store, recordingID: recordingID,
            descriptor: descriptor, acceptedSettings: accepted, sourceRunID: sourceRunID)
        let refined: MeetingTranscriptRun
        let total = tracks.reduce(0) { $0 + ($1.duration ?? 0) }
        if mode != .refinedOnly, let reusable {
            refined = reusable
            await progress("완료된 정밀 전사 v\(reusable.version) 재사용 · 원본 해시·모델·설정 검증됨")
        } else {
            guard mode != .diarizationOnly else {
                throw WorkLogError.conflict("저장된 정밀 전사의 원본·모델·설정 또는 수정 상태가 달라 재사용할 수 없습니다. 정밀 전사를 새로 실행해 주세요.")
            }
            if !existing.isEmpty { await progress("일치하는 완료 결과가 없어 정밀 전사를 새 버전으로 실행합니다.") }
            let created = try store.createRun(meetingID: recording.meetingID, recordingID: recordingID, stage: .refined,
                engine: finalRole.engineName, modelIdentifier: descriptor.modelID, modelRevision: descriptor.revision, settingsJSON: settings)
            let whisper: any MeetingFileTranscribing
            if let transcriber { whisper = transcriber }
            else if finalRole == .final { whisper = MeetingWhisperEngine(models: models, profile: .final) }
            else {
                _ = try? store.finishRun(id: created.id, status: .failed)
                throw MeetingLocalModelError.missing(finalRole)
            }
            do {
                for (index, track) in tracks.enumerated() {
                    try Task.checkCancellation()
                    let preceding = tracks.prefix(index).reduce(0) { $0 + ($1.duration ?? 0) }
                    let accumulator = MeetingFinalWindowAccumulator(track: track, run: created, store: store, engine: whisper)
                    try await MeetingPCMReader.readChunks(url: audioURL(track, archive: archive), seconds: 28) { chunk in
                        try Task.checkCancellation()
                        let samples = try MeetingPCMReader.convert(chunk.buffer)
                        try await accumulator.append(samples, at: chunk.relativeStartSeconds)
                        await progress(progressText("정밀 전사", done: preceding + chunk.relativeStartSeconds + Double(samples.count) / 16_000, total: total))
                    }
                    try await accumulator.finish()
                }
                guard try sourceFingerprint(store.tracks(recordingID: recordingID), archive: archive) == fingerprint else {
                    throw WorkLogError.conflict("정밀 전사 도중 원본이 변경되었습니다. 기존 결과와 합치지 않고 원본을 다시 확인해 주세요.")
                }
                refined = try store.finishRun(id: created.id)
            } catch {
                _ = try? store.finishRun(id: created.id, status: isCancellation(error) ? .cancelled : .failed)
                await whisper.unload(); throw error
            }
            await whisper.unload()
        }
        didCompleteRefined(refined)
        guard mode != .refinedOnly else { return }
        try Task.checkCancellation()
        await progress("정밀 전사 저장됨 · 로컬 화자 분리 중…")
        let speakerDescriptor = try await models.descriptor(for: .diarization)
        let diarizationSettings = try StableJSON.string(DiarizationConfiguration(sourceRevision: refined.revision, sourceFingerprint: fingerprint))
        let diarized = try store.createRun(meetingID: recording.meetingID, recordingID: recordingID, stage: .diarized,
            engine: "SpeakerKit + " + finalRole.engineName, modelIdentifier: descriptor.modelID + " + " + speakerDescriptor.modelID,
            modelRevision: descriptor.revision + "/" + speakerDescriptor.revision,
            settingsJSON: diarizationSettings, sourceRunID: refined.id)
        let diarizer: any MeetingFileDiarizing = speakerEngine ?? MeetingDiarizationEngine(models: models)
        do {
            for (index, track) in tracks.enumerated() {
                try Task.checkCancellation()
                guard try store.run(id: refined.id)?.revision == refined.revision else {
                    throw WorkLogError.conflict("처리 중 정밀 전사가 수정되었습니다. 새 수정본을 확인해 주세요.")
                }
                let source = try store.segments(runID: refined.id).filter { $0.trackID == track.id }
                let preceding = tracks.prefix(index).reduce(0) { $0 + ($1.duration ?? 0) }
                let accumulator = MeetingDiarizationAccumulator(track: track, run: diarized, segments: source, store: store, engine: diarizer)
                try await MeetingPCMReader.readChunks(url: audioURL(track, archive: archive), seconds: 120) { chunk in
                    try Task.checkCancellation()
                    let samples = try MeetingPCMReader.convert(chunk.buffer)
                    try await accumulator.append(samples, at: chunk.relativeStartSeconds)
                    await progress(progressText("화자 분리", done: preceding + chunk.relativeStartSeconds + Double(samples.count) / 16_000, total: total))
                }
                try await accumulator.finish()
            }
            guard try store.run(id: refined.id)?.revision == refined.revision,
                  try sourceFingerprint(store.tracks(recordingID: recordingID), archive: archive) == fingerprint else {
                throw WorkLogError.conflict("처리 중 원본 또는 전사가 변경되어 결과를 활성화할 수 없습니다.")
            }
            _ = try store.finishRun(id: diarized.id)
        } catch {
            _ = try? store.finishRun(id: diarized.id, status: isCancellation(error) ? .cancelled : .failed)
            await diarizer.unload(); throw error
        }
        await diarizer.unload()
    }
    private static func isCancellation(_ error: Error) -> Bool {
        Task.isCancelled || MeetingOperationFailure.sanitized(error, phase: .refined).reason == .cancelled
    }

    /// Performs the same authoritative checks as the processing entry point.
    /// A supplied revision pins retry advice to the exact completed source of a failed attempt.
    static func reusableRefinedRun(recordingID: String, store: MeetingAudioStore, archive: MeetingAudioArchive,
                                   models: MeetingLocalModelStore, preferences: MeetingAudioPreferences,
                                   finalRole: MeetingModelRole = .final,
                                   sourceRunID: String? = nil, expectedRevision: Int? = nil) async throws -> MeetingTranscriptRun? {
        guard let recording = try store.recording(id: recordingID) else { return nil }
        let tracks = try store.tracks(recordingID: recordingID)
        guard !tracks.isEmpty, tracks.allSatisfy({ $0.fileState == .available }) else { return nil }
        let descriptor = try await models.descriptor(for: finalRole)
        let hashes = try tracks.map { try sourceHash($0, archive: archive) }
        let fingerprint = try sourceFingerprint(tracks, hashes: hashes)
        let settings = try refinedSettings(preferences: preferences, fingerprint: fingerprint)
        let accepted = try acceptedRefinedSettings(preferences: preferences, tracks: tracks, hashes: hashes, current: settings)
        return try reusableRefinedRun(in: store.runs(meetingID: recording.meetingID), store: store,
            recordingID: recordingID, descriptor: descriptor, acceptedSettings: accepted,
            sourceRunID: sourceRunID, expectedRevision: expectedRevision)
    }

    private static func reusableRefinedRun(in runs: [MeetingTranscriptRun], store: MeetingAudioStore,
                                          recordingID: String, descriptor: MeetingModelDescriptor,
                                          acceptedSettings: [String], sourceRunID: String?, expectedRevision: Int? = nil) throws -> MeetingTranscriptRun? {
        try runs.first { run in
            if let sourceRunID, run.id != sourceRunID { return false }
            if let expectedRevision, run.revision != expectedRevision { return false }
            guard run.stage == .refined, run.status == .completed, run.recordingID == recordingID,
                  run.modelIdentifier == descriptor.modelID, run.modelRevision == descriptor.revision,
                  acceptedSettings.contains(run.settingsJSON) else { return false }
            return MeetingProcessingReuse.isReusable(run, recordingID: recordingID, modelIdentifier: descriptor.modelID,
                modelRevision: descriptor.revision, settingsJSON: run.settingsJSON,
                hasUserEdits: try store.segments(runID: run.id).contains(where: \.isUserEdited))
        }
    }

    private struct DiarizationConfiguration: Encodable {
        let sourceRevision: Int
        let sourceFingerprint: String
        let speakerLabels = "provisional"
        let chunkSeconds = 120
    }
    /// Content-only identity of one source track. The track ID is deliberately excluded so an archive imported
    /// as a new copy (all IDs replaced) of the same audio keeps the same fingerprint and its completed result stays reusable.
    private struct SourceContent: Encodable {
        let hash: String
        let startOffset: Double
        let duration: Double?
        let sampleRate: Double
        let channels: Int
        let kind: MeetingTrackKind
        let interruptions: [MeetingTrackInterruption]
    }
    /// Identity used before this fix; kept only to recognise already completed runs (same IDs).
    private struct LegacySourceIdentity: Encodable {
        let id: String
        let hash: String
        let startOffset: Double
        let duration: Double?
        let sampleRate: Double
        let channels: Int
        let kind: MeetingTrackKind
        let interruptions: [MeetingTrackInterruption]
    }
    private static func sourceHash(_ track: MeetingAudioTrack, archive: MeetingAudioArchive) throws -> String {
        let handle = try FileHandle(forReadingFrom: audioURL(track, archive: archive))
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 1_048_576), !data.isEmpty {
            try Task.checkCancellation(); hash.update(data: data)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
    private static func sourceFingerprint(_ tracks: [MeetingAudioTrack], archive: MeetingAudioArchive) throws -> String {
        try sourceFingerprint(tracks, hashes: tracks.map { try sourceHash($0, archive: archive) })
    }
    private static func sourceFingerprint(_ tracks: [MeetingAudioTrack], hashes: [String]) throws -> String {
        let sources = zip(tracks, hashes).map { track, hash in
            SourceContent(hash: hash,
                startOffset: track.startOffset, duration: track.duration, sampleRate: track.sampleRate,
                channels: track.channels, kind: track.kind, interruptions: track.interruptions)
        }.sorted { ($0.kind.rawValue, $0.startOffset, $0.hash) < ($1.kind.rawValue, $1.startOffset, $1.hash) }
        return SHA256.hash(data: Data(try StableJSON.string(sources).utf8)).map { String(format: "%02x", $0) }.joined()
    }
    private static func legacySourceFingerprint(_ tracks: [MeetingAudioTrack], hashes: [String]) throws -> String {
        let sources = zip(tracks, hashes).map { track, hash in
            LegacySourceIdentity(id: track.id, hash: hash,
                startOffset: track.startOffset, duration: track.duration, sampleRate: track.sampleRate,
                channels: track.channels, kind: track.kind, interruptions: track.interruptions)
        }
        return SHA256.hash(data: Data(try StableJSON.string(sources).utf8)).map { String(format: "%02x", $0) }.joined()
    }
    private static func refinedSettings(preferences: MeetingAudioPreferences, fingerprint: String) throws -> String {
        try StableJSON.string(MeetingRunConfiguration(preferences: preferences, stage: "refined", sourceFingerprint: fingerprint))
    }
    /// Current settings plus the pre-fix (ID-bound) form, so results completed before this change remain reusable in place.
    private static func acceptedRefinedSettings(preferences: MeetingAudioPreferences, tracks: [MeetingAudioTrack],
                                                hashes: [String], current: String) throws -> [String] {
        let legacy = try refinedSettings(preferences: preferences, fingerprint: legacySourceFingerprint(tracks, hashes: hashes))
        return legacy == current ? [current] : [current, legacy]
    }
    private static func progressText(_ stage: String, done: Double, total: Double) -> String {
        return total > 0 ? String(format: "%@ · %.0f / %.0f초 · %.0f%% · 취소 가능", stage, min(done, total), total, min(100, done / total * 100))
            : String(format: "%@ · %.0f초 처리 · 전체 길이 확인 중 · 취소 가능", stage, done)
    }

    static func audioURL(_ track: MeetingAudioTrack, archive: MeetingAudioArchive) throws -> URL {
        try archive.resolveTrackURL(relativePath: track.relativePath)
    }

}

/// Up to 30 s windows in file time. Each window after the first restarts where
/// `MeetingFinalWindowing` says, so an utterance crossing a window end is decoded again in full
/// instead of losing everything before the 2 s overlap.
private actor MeetingFinalWindowAccumulator {
    static let windowSamples = 30 * 16_000
    let track: MeetingAudioTrack
    let run: MeetingTranscriptRun
    let store: MeetingAudioStore
    let engine: any MeetingFileTranscribing
    private var buffer: [Float] = []
    private var bufferStart: Double?
    private var merger: MeetingPreviewMerger
    init(track: MeetingAudioTrack, run: MeetingTranscriptRun, store: MeetingAudioStore, engine: any MeetingFileTranscribing) {
        self.track = track; self.run = run; self.store = store; self.engine = engine
        merger = MeetingPreviewMerger(ids: store.repo.ids)
    }
    func append(_ samples: [Float], at fileStart: Double) async throws {
        if bufferStart == nil || buffer.isEmpty { bufferStart = fileStart - Double(buffer.count) / 16_000 }
        buffer.append(contentsOf: samples)
        while buffer.count >= Self.windowSamples { try await decodeWindow(isLast: false) }
    }
    func finish() async throws {
        while !buffer.isEmpty { try await decodeWindow(isLast: buffer.count <= Self.windowSamples) }
        try save(merger.finish())
    }
    private func decodeWindow(isLast: Bool) async throws {
        let start = bufferStart ?? 0
        let window = Array(buffer.prefix(Self.windowSamples))
        let end = start + Double(window.count) / 16_000
        let spans = try await engine.transcribe(samples: window, language: "ko")
        try Task.checkCancellation()
        let decision = MeetingFinalWindowing.decide(spans: spans, windowStart: start, windowEnd: end, isLastWindow: isLast)
        // Merge in file time first: discontinuities are projected only when saving the segment.
        let request = MeetingPreviewRequest(sessionID: run.id, recordingID: track.recordingID, generation: 0,
            trackID: track.id, windowStart: start, samples: window, isFinal: decision.finalizeWindow)
        let changes = merger.merge(spans, request: request)
        try save(changes)
        let consumed = min(buffer.count, max(1, Int(((decision.nextStart - start) * 16_000).rounded())))
        buffer.removeFirst(consumed)
        bufferStart = start + Double(consumed) / 16_000
    }
    private func save(_ segments: [MeetingPreviewSegment]) throws {
        _ = try store.checkpointLiveSegments(runID: run.id, trackID: track.id, segments: segments.map {
            MeetingSegmentInput(trackID: track.id, sourceKey: $0.id,
                start: MeetingAudioTimeline.sessionTime(fileTime: $0.start, startOffset: track.startOffset, interruptions: track.interruptions),
                end: MeetingAudioTimeline.sessionTime(fileTime: $0.end, startOffset: track.startOffset, interruptions: track.interruptions),
                text: $0.text, isFinal: $0.stability == .stablePreview)
        }, activePartialKeys: merger.segments.filter { $0.stability == .partial }.map(\.id))
        for gap in merger.drainDiscardedGaps() {
            _ = try store.recordPreviewGap(runID: run.id, trackID: track.id,
                start: MeetingAudioTimeline.sessionTime(fileTime: gap.start, startOffset: track.startOffset, interruptions: track.interruptions),
                end: MeetingAudioTimeline.sessionTime(fileTime: gap.end, startOffset: track.startOffset, interruptions: track.interruptions), reason: gap.reason)
        }
    }
}

private actor MeetingDiarizationAccumulator {
    let track: MeetingAudioTrack
    let run: MeetingTranscriptRun
    let segments: [MeetingTranscriptSegment]
    let store: MeetingAudioStore
    let engine: any MeetingFileDiarizing
    private var centroids: [(key: String, vector: [Float])] = []
    private var saved = Set<String>()
    private var chunkIndex = 0
    private var buffered: [Float] = []
    private var bufferStart: Double = 0
    init(track: MeetingAudioTrack, run: MeetingTranscriptRun, segments: [MeetingTranscriptSegment],
         store: MeetingAudioStore, engine: any MeetingFileDiarizing) {
        self.track = track; self.run = run; self.segments = segments; self.store = store; self.engine = engine
    }
    func append(_ samples: [Float], at fileStart: Double) async throws {
        if buffered.isEmpty { bufferStart = fileStart }
        buffered.append(contentsOf: samples)
        if buffered.count >= 120 * 16_000 {
            let window = Array(buffered.prefix(120 * 16_000))
            buffered.removeFirst(window.count)
            let start = bufferStart; bufferStart += 120
            try await process(window, at: start)
        }
    }
    private func process(_ samples: [Float], at fileStart: Double) async throws {
        let result = try await engine.diarize(samples: samples, progress: nil)
        try Task.checkCancellation()
        var identities: [Int: String] = [:]
        var used = Set<String>()
        for localID in Set(result.turns.map(\.speakerID)).sorted() {
            var key: String?
            if let vector = result.centroids[localID] {
                let scores = centroids.filter { !used.contains($0.key) }.map { ($0.key, Self.cosine($0.vector, vector)) }.sorted { $0.1 > $1.1 }
                if let best = scores.first, best.1 >= 0.85,
                   scores.count == 1 || best.1 - scores[1].1 >= 0.05 { key = best.0 }
                if key == nil, centroids.count < 64 {
                    key = "\(track.id)-cluster-\(centroids.count + 1)"
                    centroids.append((key!, vector))
                }
            }
            let sourceKey = key ?? "\(track.id)-window-\(chunkIndex)-speaker-\(localID)"
            used.insert(sourceKey)
            let speaker = try store.upsertSpeaker(runID: run.id, sourceKey: sourceKey,
                displayName: "화자 \(centroids.firstIndex(where: { $0.key == sourceKey }).map { String($0 + 1) } ?? "미확인") · 추정")
            identities[localID] = speaker.id
        }
        let turns = result.turns.compactMap { turn -> MeetingTimedSpeaker? in
            guard let id = identities[turn.speakerID] else { return nil }
            return .init(start: sessionTime(fileStart + turn.start), end: sessionTime(fileStart + turn.end), id: id)
        }
        let start = sessionTime(fileStart), end = sessionTime(fileStart + Double(samples.count) / 16_000)
        let covered = segments.filter { !saved.contains($0.id) && $0.start >= start && $0.end <= end }
        try save(covered, turns: turns)
        chunkIndex += 1
    }
    func finish() async throws {
        if !buffered.isEmpty {
            let remainder = buffered; buffered = []
            try await process(remainder, at: bufferStart)
        }
        // Window-boundary utterances and unassigned/overlapping speech remain available with unknown speaker.
        try save(segments.filter { !saved.contains($0.id) }, turns: [])
    }
    private func save(_ covered: [MeetingTranscriptSegment], turns: [MeetingTimedSpeaker]) throws {
        guard !covered.isEmpty else { return }
        _ = try store.upsertSegments(runID: run.id, segments: covered.map {
            .init(trackID: track.id, sourceKey: $0.id, start: $0.start, end: $0.end, text: $0.originalText,
                  speakerID: MeetingSpeakerAlignment.speaker(start: $0.start, end: $0.end, turns: turns), isFinal: $0.isFinal)
        })
        saved.formUnion(covered.map(\.id))
    }
    private func sessionTime(_ file: Double) -> Double {
        MeetingAudioTimeline.sessionTime(fileTime: file, startOffset: track.startOffset, interruptions: track.interruptions)
    }
    private static func cosine(_ lhs: [Float], _ rhs: [Float]) -> Double {
        guard lhs.count == rhs.count, !lhs.isEmpty else { return -1 }
        var dot = 0.0, a = 0.0, b = 0.0
        for (x, y) in zip(lhs, rhs) { dot += Double(x * y); a += Double(x * x); b += Double(y * y) }
        return a > 0 && b > 0 ? dot / sqrt(a * b) : -1
    }
}
#endif
