import XCTest
@testable import WorkLogCore

final class MeetingWordSpansTests: XCTestCase {
    private func word(_ text: String, _ start: Double, _ end: Double) -> MeetingTimedWord { .init(text: text, start: start, end: end) }

    func testSplitsAtSentenceEndAndKeepsTextVerbatim() {
        let spans = MeetingWordSpans.spans(text: "오늘 회의를 시작합니다. 첫 안건은 예산입니다.", words: [
            word("오늘", 0.2, 0.5), word("회의를", 0.6, 1.0), word("시작합니다", 1.1, 1.8),
            word("첫", 2.0, 2.2), word("안건은", 2.3, 2.7), word("예산입니다", 2.8, 3.5),
        ], duration: 4)
        XCTAssertEqual(spans.map(\.text), ["오늘 회의를 시작합니다.", "첫 안건은 예산입니다."])
        XCTAssertEqual(spans.map(\.start), [0.2, 2.0])
        XCTAssertEqual(spans.map(\.end), [1.8, 3.5])
    }

    func testShortSentenceStaysWithNextOneButPauseAlwaysSplits() {
        let spans = MeetingWordSpans.spans(text: "네. 그럼 진행하죠 다음 주에 다시 봬요", words: [
            word("네", 0, 0.3), word("그럼", 0.4, 0.7), word("진행하죠", 0.8, 1.4),
            word("다음", 2.5, 2.8), word("주에", 2.9, 3.1), word("다시", 3.2, 3.4), word("봬요", 3.5, 3.9),
        ], duration: 5)
        XCTAssertEqual(spans.map(\.text), ["네. 그럼 진행하죠", "다음 주에 다시 봬요"])
    }

    func testPunctuationOnlyTokensAttachToTheirWord() {
        let spans = MeetingWordSpans.spans(text: "정말요 ? 네 , 맞습니다 .", words: [
            word("정말요", 0, 1.2), word("네", 2.5, 2.7), word("맞습니다", 2.8, 3.6),
        ], duration: 4)
        XCTAssertEqual(spans.map(\.text), ["정말요 ?", "네 , 맞습니다 ."])
    }

    func testLongRunOnSpeechIsCapped() {
        let words = (0..<40).map { word("단어\($0)", Double($0) * 0.5, Double($0) * 0.5 + 0.4) }
        let spans = MeetingWordSpans.spans(text: words.map(\.text).joined(separator: " "), words: words, duration: 20)
        XCTAssertGreaterThan(spans.count, 1)
        XCTAssertTrue(spans.allSatisfy { $0.end - $0.start <= MeetingWordSpans.hardLimitSeconds + 0.5 })
        XCTAssertEqual(spans.map(\.text).joined(separator: " "), words.map(\.text).joined(separator: " "))
    }

    func testMissingOrMismatchedTimingsFallBackToOneWindowSpan() {
        let none = MeetingWordSpans.spans(text: "타이밍 없는 결과", words: nil, duration: 6)
        XCTAssertEqual(none, [MeetingRecognizedSpan(start: 0, end: 6, text: "타이밍 없는 결과")])
        let mismatched = MeetingWordSpans.spans(text: "세 단어 결과", words: [word("세", 0, 1)], duration: 6)
        XCTAssertEqual(mismatched.count, 1)
        XCTAssertEqual(mismatched.first?.text, "세 단어 결과")
    }

    func testEmptyTextAndInvalidTimesAreSafe() {
        XCTAssertTrue(MeetingWordSpans.spans(text: "  ", words: [], duration: 3).isEmpty)
        let clamped = MeetingWordSpans.spans(text: "끝", words: [word("끝", 2.9, 9)], duration: 3)
        XCTAssertEqual(clamped.first?.end, 3)
        XCTAssertEqual(clamped.first?.start, 2.9)
    }
}
