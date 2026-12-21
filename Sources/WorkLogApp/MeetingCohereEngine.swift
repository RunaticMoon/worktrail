#if os(macOS)
import CoreML
import FluidAudio
import Foundation
import WorkLogCore

/// Cohere Transcribe 2.0 Nano through FluidAudio's public `CoherePipeline`.
/// Offline only: `CoherePipeline.loadModels` reads the verified local directory and never
/// downloads. One bounded window (at most 30 s of 16 kHz mono PCM) at a time, like the
/// Whisper final engine, so the existing window merger and cancellation rules apply unchanged.
actor MeetingCohereEngine: MeetingFileTranscribing {
    static let transcriptMode: CohereAsrConfig.TranscriptMode = .clean
    static let chunking: CoherePipeline.ChunkingMode = .pauseAligned(maxSeconds: 15, searchSeconds: 5)
    private let models: MeetingLocalModelStore
    private let pipeline = CoherePipeline()
    private var loaded: CoherePipeline.LoadedModels?
    private var busy = false
    private var generation = 0
    private var unloadRequested = false

    init(models: MeetingLocalModelStore) { self.models = models }

    func transcribe(samples: [Float], language: String?) async throws -> [MeetingRecognizedSpan] {
        guard !busy else { throw classified(MeetingLocalModelError.busy, phase: .inference) }
        guard !samples.isEmpty, samples.count <= 30 * 16_000, samples.allSatisfy(\.isFinite) else {
            throw classified(MeetingLocalModelError.invalidAudio, phase: .inference)
        }
        busy = true
        let expectedGeneration = generation
        defer { busy = false }
        do {
            try Task.checkCancellation()
            let models = try await loadedModels()
            guard generation == expectedGeneration else { throw CancellationError() }
            // Pause-aligned chunks of at most 15 s keep each decode well inside the 256-slot token
            // budget (a capped window drops its tail) and make repetition loops less likely.
            // Silent chunks are skipped instead of being decoded into hallucinated text.
            let result = try await pipeline.transcribeLong(audio: samples, models: models,
                                                           language: language.flatMap(CohereAsrConfig.Language.init(rawValue:)),
                                                           transcriptMode: Self.transcriptMode, chunking: Self.chunking,
                                                           skipSilentWindows: true)
            try Task.checkCancellation()
            guard generation == expectedGeneration else { throw CancellationError() }
            let words = result.wordTimings?.map { MeetingTimedWord(text: $0.word, start: $0.startTime, end: $0.endTime) }
            let spans = MeetingWordSpans.spans(text: result.text.trimmingCharacters(in: .whitespacesAndNewlines),
                                               words: words, duration: Double(samples.count) / 16_000)
            await finishUnloadIfRequested()
            return spans
        } catch {
            await finishUnloadIfRequested()
            throw classified(error, phase: .inference)
        }
    }

    func unload() async {
        generation += 1
        unloadRequested = true
        if !busy { await finishUnloadIfRequested() }
    }

    private func finishUnloadIfRequested() async {
        guard unloadRequested else { return }
        unloadRequested = false
        loaded = nil
    }

    private func classified(_ error: Error, phase: DiagnosticState) -> Error {
        if error is CancellationError || Task.isCancelled { return CancellationError() }
        let failure = MeetingFailurePresentation.failure(for: error, phase: phase)
        return failure.reason == .cancelled ? CancellationError() : failure
    }

    private func loadedModels() async throws -> CoherePipeline.LoadedModels {
        if let loaded { return loaded }
        let directory: URL
        do { directory = try await models.verifiedDirectory(for: .cohereFinal) }
        catch { throw classified(error, phase: .modelValidation) }
        try Task.checkCancellation()
        let folder = directory.appendingPathComponent("model", isDirectory: true)
        do {
            // INT8 encoder stays on the Neural Engine (FluidAudio default) to avoid the GPU
            // materialising full-precision weights; word timestamp heads load from the same folder.
            let value = try await CoherePipeline.loadModels(encoderDir: folder, decoderDir: folder, vocabDir: folder,
                                                           model: .transcribe2Nano)
            try Task.checkCancellation()
            loaded = value
            return value
        } catch {
            throw classified(error, phase: .modelLoading)
        }
    }
}
#endif
