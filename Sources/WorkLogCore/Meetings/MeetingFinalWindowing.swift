import Foundation

/// Where the next offline (refined) transcription window starts.
///
/// The live preview re-decodes most of its short window every few seconds, so a span that is
/// still `partial` at a window's tail is heard again almost entirely. The refined pass moves in
/// ~30 s windows; restarting only `overlap` seconds before the end dropped the earlier part of
/// any utterance that crossed the boundary. Like Whisper's own long-form decoding, the next
/// window instead restarts at the first span that may continue past this window, so that span
/// is decoded again in full and replaces its partial copy in `MeetingPreviewMerger`.
public enum MeetingFinalWindowing {
    public struct Decision: Equatable, Sendable {
        /// File time (seconds) where the next window starts.
        public var nextStart: Double
        /// Merge this window with `isFinal`, keeping every span. Used for the last window and
        /// when one span fills almost the whole window and cannot be heard again in full.
        public var finalizeWindow: Bool
        public init(nextStart: Double, finalizeWindow: Bool) { self.nextStart = nextStart; self.finalizeWindow = finalizeWindow }
    }

    /// - Parameters:
    ///   - spans: The decoder's spans relative to `windowStart`.
    ///   - overlap: Spans ending within this many seconds of the window end are unstable
    ///     (the same rule as `MeetingPreviewMerger`).
    ///   - minimumAdvance: The next window starts at least this far after `windowStart`.
    public static func decide(spans: [MeetingRecognizedSpan], windowStart: Double, windowEnd: Double,
                              isLastWindow: Bool, overlap: Double = 2, minimumAdvance: Double = 10) -> Decision {
        guard !isLastWindow, windowEnd - windowStart > overlap else {
            return Decision(nextStart: windowEnd, finalizeWindow: true)
        }
        let stableLimit = windowEnd - overlap
        let absolute = spans.filter { $0.start.isFinite && $0.end.isFinite && $0.end > $0.start }
            .map { (start: windowStart + max(0, $0.start), end: min(windowEnd, windowStart + $0.end)) }
        let unstableStart = absolute.filter { $0.end > stableLimit }.map(\.start).min()
        // A stable span never gets decoded twice: the next window starts after it.
        let stableEnd = absolute.filter { $0.end <= stableLimit }.map(\.end).max() ?? windowStart
        let candidate = max(unstableStart ?? stableLimit, min(stableEnd, stableLimit))
        guard candidate >= windowStart + minimumAdvance else {
            return Decision(nextStart: windowEnd, finalizeWindow: true)
        }
        return Decision(nextStart: min(candidate, stableLimit), finalizeWindow: false)
    }
}
