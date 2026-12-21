import XCTest
@testable import WorkLogCore

final class MeetingFinalWindowingTests: XCTestCase {
    private func span(_ start: Double, _ end: Double) -> MeetingRecognizedSpan { .init(start: start, end: end, text: "말") }

    func testRestartsAtUtteranceCrossingTheWindowEnd() {
        // An utterance from 14 s to the window end must be decoded again from its start, not from 28 s.
        let decision = MeetingFinalWindowing.decide(spans: [span(0, 12), span(14, 30)], windowStart: 100, windowEnd: 130, isLastWindow: false)
        XCTAssertEqual(decision, .init(nextStart: 114, finalizeWindow: false))
    }

    func testKeepsTheUsualOverlapWhenEverySpanIsStable() {
        let decision = MeetingFinalWindowing.decide(spans: [span(0, 10), span(11, 20)], windowStart: 0, windowEnd: 30, isLastWindow: false)
        XCTAssertEqual(decision, .init(nextStart: 28, finalizeWindow: false))
        let silent = MeetingFinalWindowing.decide(spans: [], windowStart: 0, windowEnd: 30, isLastWindow: false)
        XCTAssertEqual(silent, .init(nextStart: 28, finalizeWindow: false))
    }

    func testSpanStartingInsideTheOverlapIsHeardAgainFromTheOverlap() {
        let decision = MeetingFinalWindowing.decide(spans: [span(0, 20), span(29, 30)], windowStart: 0, windowEnd: 30, isLastWindow: false)
        XCTAssertEqual(decision, .init(nextStart: 28, finalizeWindow: false))
    }

    func testNeverDecodesAStableSpanTwice() {
        // Overlapping timestamps: the stable span ends after the unstable one starts.
        let decision = MeetingFinalWindowing.decide(spans: [span(0, 26), span(25, 30)], windowStart: 0, windowEnd: 30, isLastWindow: false)
        XCTAssertEqual(decision, .init(nextStart: 26, finalizeWindow: false))
    }

    func testOneLongSpanIsKeptInsteadOfLoopingOrDropping() {
        let decision = MeetingFinalWindowing.decide(spans: [span(3, 30)], windowStart: 0, windowEnd: 30, isLastWindow: false)
        XCTAssertEqual(decision, .init(nextStart: 30, finalizeWindow: true))
    }

    func testLastWindowIsFinal() {
        let decision = MeetingFinalWindowing.decide(spans: [span(0, 5)], windowStart: 60, windowEnd: 72, isLastWindow: true)
        XCTAssertEqual(decision, .init(nextStart: 72, finalizeWindow: true))
    }

    /// End to end with the merger: consecutive windows built from the decisions keep every utterance once.
    func testWindowsAndMergerKeepUtterancesAcrossBoundaries() {
        // Utterances (file time): 0–12, 14–29.5, 31–44, 46–58.5, 60–66.
        let utterances: [(Double, Double, String)] = [(0, 12, "하나"), (14, 29.5, "둘"), (31, 44, "셋"), (46, 58.5, "넷"), (60, 66, "다섯")]
        let total = 66.0
        var merger = MeetingPreviewMerger(ids: SequentialIDGenerator())
        var start = 0.0
        var windows = 0
        while start < total {
            let end = min(total, start + 30)
            // A decoder hears an utterance only when it starts inside the window; it is cut at the window end.
            let spans = utterances.filter { $0.0 >= start && $0.0 < end }
                .map { MeetingRecognizedSpan(start: $0.0 - start, end: min($0.1, end) - start, text: $0.1 <= end ? $0.2 : $0.2 + "…") }
            let decision = MeetingFinalWindowing.decide(spans: spans, windowStart: start, windowEnd: end, isLastWindow: end >= total)
            merger.merge(spans, request: .init(sessionID: "s", recordingID: "r", generation: 0, trackID: "mic", windowStart: start,
                                              samples: [Float](repeating: 0, count: Int((end - start) * 16_000)), isFinal: decision.finalizeWindow))
            start = decision.nextStart
            windows += 1
            XCTAssertLessThan(windows, 10)
        }
        merger.finish()
        XCTAssertEqual(merger.segments.sorted { $0.start < $1.start }.map(\.text), ["하나", "둘", "셋", "넷", "다섯"])
        XCTAssertTrue(merger.segments.allSatisfy { $0.stability == .stablePreview })
    }
}
