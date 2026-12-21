import Foundation

/// One recognized word with its time on the window's clock (seconds from the window start).
public struct MeetingTimedWord: Equatable, Sendable {
    public var text: String
    public var start: Double
    public var end: Double
    public init(text: String, start: Double, end: Double) { self.text = text; self.start = start; self.end = end }
}

/// Groups a decoder's word timings into sentence- or pause-sized spans so the window merger
/// can keep overlapping windows apart. Models such as Cohere Transcribe return one text per
/// window plus per-word times; one span per window would make every overlap look like a conflict.
///
/// `text` stays authoritative: timings are matched to its words in order, and words without a
/// timing (punctuation-only tokens) stay attached to the surrounding span instead of being dropped.
public enum MeetingWordSpans {
    /// A span closes after sentence-ending punctuation once it is at least this long.
    public static let minimumSentenceSeconds = 1.0
    /// A silence at least this long between two timed words always starts a new span.
    public static let pauseSeconds = 0.8
    /// Past this length a span closes at the next comma.
    public static let softLimitSeconds = 10.0
    /// No span grows past this length.
    public static let hardLimitSeconds = 14.0

    public static func spans(text: String, words: [MeetingTimedWord]?, duration: Double) -> [MeetingRecognizedSpan] {
        let tokens = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty, duration.isFinite, duration > 0 else { return [] }
        let timed = (words ?? []).filter { $0.start.isFinite && $0.end.isFinite && $0.end >= $0.start }
        let spoken = tokens.filter(hasSpokenContent)
        // Without usable timings (or when they do not follow the text) the window is one span.
        guard !timed.isEmpty, timed.count == spoken.count else {
            return [MeetingRecognizedSpan(start: 0, end: duration, text: tokens.joined(separator: " "))]
        }
        var assigned: [(text: String, time: (start: Double, end: Double)?)] = []
        var next = 0
        for token in tokens {
            if hasSpokenContent(token) {
                let word = timed[next]; next += 1
                assigned.append((token, (clamp(word.start, duration), clamp(word.end, duration))))
            } else {
                assigned.append((token, nil))
            }
        }

        var spans: [MeetingRecognizedSpan] = []
        var current: [String] = []
        var start: Double?
        var end: Double?
        func close() {
            guard !current.isEmpty else { return }
            if let start, let end {
                spans.append(MeetingRecognizedSpan(start: start, end: max(end, min(duration, start + 0.05)), text: current.joined(separator: " ")))
            } else if let last = spans.popLast() {
                // Only untimed tokens left: they belong to the previous span.
                spans.append(MeetingRecognizedSpan(start: last.start, end: last.end, text: ([last.text] + current).joined(separator: " ")))
            }
            current = []; start = nil; end = nil
        }
        for (index, item) in assigned.enumerated() {
            current.append(item.text)
            if let time = item.time {
                if start == nil { start = time.start }
                end = max(end ?? time.end, time.end)
            }
            guard let spanStart = start, let spanEnd = end else { continue }
            let length = spanEnd - spanStart
            let following = assigned[(index + 1)...].first { $0.time != nil }?.time
            // Trailing punctuation-only tokens (e.g. a lone "." or "?") stay with this word.
            if index + 1 < assigned.count, assigned[index + 1].time == nil { continue }
            let last = item.text.last.map(String.init) ?? ""
            let sentenceEnd = [".", "?", "!", "…", "。", "？", "！"].contains(last)
            let pause = following.map { $0.start - spanEnd >= pauseSeconds } ?? false
            if (sentenceEnd && length >= minimumSentenceSeconds) || pause
                || (length >= softLimitSeconds && [",", "，", "、"].contains(last)) || length >= hardLimitSeconds {
                close()
            }
        }
        close()
        // Leading untimed tokens attach to the first timed span by construction; sort for safety.
        return spans.sorted { $0.start == $1.start ? $0.end < $1.end : $0.start < $1.start }
    }

    static func hasSpokenContent(_ token: String) -> Bool {
        token.unicodeScalars.contains { CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0) }
    }

    private static func clamp(_ value: Double, _ duration: Double) -> Double { min(duration, max(0, value)) }
}
