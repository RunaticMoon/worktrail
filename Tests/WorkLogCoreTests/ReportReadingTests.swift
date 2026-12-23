import XCTest
@testable import WorkLogCore

final class ReportReadingTests: XCTestCase {
    private var context: ReportReadingContext {
        var context = ReportReadingContext()
        context.taskTitles = ["8F2A-1": "배포 정리"]
        return context
    }

    func testEvidenceAndDateAreSeparatedFromText() {
        let line = ReportListLine.parse("[2026-10-10] 검토했습니다. [근거: activity:a1, memo:8F2A]")
        XCTAssertEqual(line.date, WorkDate("2026-10-10"))
        XCTAssertEqual(line.text, "검토했습니다.")
        XCTAssertEqual(line.evidenceIDs, ["activity:a1", "memo:8F2A"])
    }

    func testStateLineSplitsTaskNameAndStatus() {
        let line = ReportListLine.parse("도구 — 상태: 개선 — 상태: 진행 → 완료; 완료 2026-10-10")
        XCTAssertEqual(line.text, "도구 — 상태: 개선")
        XCTAssertEqual(line.status, "진행 → 완료; 완료 2026-10-10")
    }

    func testUnchangedStateIsShownOnce() {
        XCTAssertEqual(ReportListLine.parse("업무 — 상태: 진행 → 진행; 프로젝트별: G 예정").status, "진행; 프로젝트별: G 예정")
        XCTAssertEqual(ReportListLine.parse("업무 — 상태: 신규 → 완료").status, "신규 → 완료")
    }

    func testMissingEvidenceUsesTaskTitleOnlyWhenKnown() {
        XCTAssertEqual(ReportListLine.parse("8F2A-1: 기록 없음", context: context).text, "배포 정리: 기록 없음")
        XCTAssertEqual(ReportListLine.parse("unknown: 기록 없음", context: context).text, "unknown: 기록 없음")
    }

    func testUnknownFormatsStayVerbatim() {
        for source in ["[근거: 사용자 메모]", "본문 [근거: 회의에서 확인]", "본문 [근거: activity:a1] 뒤 문장", "[2026-13-40] 날짜 아님", "[링크](https://a.b)"] {
            XCTAssertEqual(ReportListLine.parse(source), ReportListLine(text: source))
        }
    }

    func testMemoBlockMarkersAfterDateAreRemoved() {
        XCTAssertEqual(ReportListLine.parse("[2026-10-10] ## 제목").text, "제목")
        XCTAssertEqual(ReportListLine.parse("[2026-10-10] - 항목 [근거: memo:1]").text, "항목")
        XCTAssertEqual(ReportListLine.parse("[2026-10-10] #태그").text, "#태그")
    }

    func testUnparsedStrongFindsOnlyPunctuationAdjacentPairs() {
        func inner(_ text: String) -> [String] {
            let characters = Array(text)
            return MarkdownEmphasis.unparsedStrong(in: text).map { String(characters[$0.inner]) }
        }
        XCTAssertEqual(inner("**“강조”**는 그리고 **(둘)**을"), ["“강조”", "(둘)"])
        XCTAssertEqual(inner("2**3 그리고 4**5"), [])
        XCTAssertEqual(inner("** 공백 ** 과 **미완성"), [])
        XCTAssertEqual(inner("**"), [])
        XCTAssertEqual(inner("****"), [])
    }

    func testTablesAndCheckboxes() {
        let source = "| 환경 | 결과 |\n|:---|---:|\n| 운영 \\| 1 | 정상 |\n| 부족 |\n\n- [ ] 할 일\n- [x] 완료"
        XCTAssertEqual(MarkdownDocumentParser.parse(source), [
            .table(header: ["환경", "결과"], rows: [["운영 | 1", "정상"], ["부족", ""]]),
            .listItem(marker: "☐", text: "할 일", depth: 0), .listItem(marker: "☑", text: "완료", depth: 0)
        ])
        // 열 수가 다르거나 구분 줄이 없으면 원문을 유지한다.
        XCTAssertEqual(MarkdownDocumentParser.parse("| a | b |\n| - |"), [.paragraph("| a | b |\n| - |")])
    }

    func testRenderedPerformanceReportRoundTripsThroughReader() {
        let draft = PerformanceDraft(periodType: .weekly, title: "T", sections: [
            PerformanceSection(heading: "P", projectIds: [], items: [
                PerformanceItem(itemId: "1", taskIds: [], projectIds: [], kind: .activity,
                                text: "[2026-09-29] 했다", evidenceIds: ["activity:a1"])])],
            missingEvidence: [MissingEvidence(taskId: "8F2A-1", field: "result", reason: "확인 필요")], warnings: [])
        let lines = MarkdownDocumentParser.parse(PerformanceComposer.render(draft)).compactMap { block -> ReportListLine? in
            guard case .listItem(_, let text, _) = block else { return nil }
            return ReportListLine.parse(text, context: context)
        }
        XCTAssertEqual(lines.map(\.text), ["했다", "배포 정리: 확인 필요"])
        XCTAssertEqual(lines.first?.evidenceIDs, ["activity:a1"])
    }
}
