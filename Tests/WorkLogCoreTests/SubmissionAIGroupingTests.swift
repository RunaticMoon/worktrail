import Foundation
import XCTest
@testable import WorkLogCore

/// 제출용 주간보고 AI 단계가 문장 다듬기와 연결되지 않은 PR·이슈 묶음 제안만 수행하고,
/// 앱이 구조·링크·근거를 검증해 지키는지 확인한다. 모두 가짜 데이터와 가짜 URL만 쓴다.
final class SubmissionAIGroupingTests: XCTestCase {
    private let calendar = WorkCalendar()
    private let monday = WorkDate("2026-10-12")!
    private let workDay = WorkDate("2026-10-07")!
    private let prURL = "https://git.example.test/org/web/pull/3"
    private let jiraURL = "https://jira.example.test/browse/PAY-12"

    private func environment(_ provider: IssueScriptedProvider = IssueScriptedProvider()) throws -> AppEnvironment {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("wl-ai-group-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let env = try AppEnvironment.open(AppEnvironmentOptions(
            paths: AppPaths(dataRoot: root.appendingPathComponent("data"), backupRoot: root.appendingPathComponent("backup")),
            keyStore: InMemoryVaultKeyStore(), authenticator: MockDeviceAuthenticator(), pasteboard: InMemoryPasteboard(),
            aiProvider: provider, clock: FixedClock(calendar.startOfDay(monday).addingTimeInterval(36_000)),
            ids: SequentialIDGenerator()))
        try env.templates.seedDefaults()
        return env
    }

    private func connection(_ source: ActivitySource) -> ActivityConnection {
        var value = ActivityConnection(source: source)
        value.baseURL = source == .github ? "https://git.example.test" : "https://jira.example.test"
        value.account = "fixture"
        return value
    }

    private func add(_ env: AppEnvironment, _ source: ActivitySource, _ id: String, hour: Double = 10,
                     _ display: ActivityDisplayMetadata) throws {
        let url = source == .jira ? "https://jira.example.test/browse/\(display.issueKey ?? "")"
            : "https://git.example.test/\(display.repository ?? "")/pull/\(display.number ?? 0)"
        try env.repo.importActivities([ImportedActivity(id: id, occurredAt: calendar.startOfDay(workDay).addingTimeInterval(hour * 3_600),
            title: display.title ?? id, detail: "가짜 상세", url: url, display: display)], connection: connection(source))
    }

    private func seedDraft(_ env: AppEnvironment) throws -> SubmissionDraft {
        let facts = try env.factsBuilder.submissionFacts(reportDate: monday, knownAt: env.repo.clock.now())
            .reportable().facts
        return SubmissionComposer.compose(facts)
    }

    /// 앱 초안의 항목·상태·근거를 그대로 둔 AI 응답을 만든다.
    private func aiOutput(from seed: SubmissionDraft,
                          texts: [String: String] = [:],
                          subitemTexts: [String: [String]] = [:],
                          evidenceOverrides: [String: [String]] = [:],
                          groupings: [SubmissionAIGrouping] = []) -> SubmissionAIOutput {
        let groups = seed.groups.map { group in
            SubmissionAIGroup(heading: group.heading, items: group.items.map { item in
                SubmissionAIItem(
                    itemId: item.itemId, category: item.category,
                    text: texts[item.itemId] ?? item.text,
                    taskIds: item.taskIds, projectIds: item.projectIds,
                    planItemIds: item.planItemIds,
                    evidenceIds: evidenceOverrides[item.itemId] ?? item.evidenceIds,
                    links: item.links,
                    subitems: subitemTexts[item.itemId].map { values in
                        values.map { SubmissionAISubitem(text: $0) }
                    } ?? item.subitems.map { SubmissionAISubitem(text: $0.text) })
            })
        }
        return SubmissionAIOutput(groups: groups, groupings: groupings)
    }

    private func created(_ result: ReportGenerationResult,
                         file: StaticString = #filePath, line: UInt = #line) throws -> ReportVersion {
        guard case .created(let version) = result.outcome else {
            XCTFail("새 주간보고가 저장되어야 합니다: \(result.outcome)", file: file, line: line)
            throw WorkLogError.storage("report not created")
        }
        return version
    }

    private func taskWithChecklist(_ env: AppEnvironment, title: String = "결제 이관",
                                   status: TaskStatus = .inProgress) throws -> WorkTask {
        let task = try env.tasks.createTask(
            title: title, initialStatus: status, workDate: workDay,
            checklist: ["다리 제거 https://git.example.test/org/repo/pull/218"],
            links: ["https://git.example.test/org/repo/pull/217"])
        let checklist = try XCTUnwrap(try env.repo.checklistItems(taskId: task.id).first)
        try env.tasks.setChecklistItem(itemId: checklist.id, done: true, workDate: workDay)
        return task
    }

    private func addUnlinkedIssues(_ env: AppEnvironment) throws {
        try add(env, .github, "pr-3", hour: 9, .init(kind: .githubPullRequest, repository: "org/web",
            title: "로그인 개선", number: 3, action: "merged", authoredByMe: true))
        try add(env, .jira, "jira-pay", hour: 10, .init(kind: .jiraTransition, title: "결제 재시도",
            issueKey: "PAY-12", statusFrom: "진행 중", statusTo: "리뷰", statusCategory: "indeterminate"))
        try add(env, .github, "issue-4", hour: 11, .init(kind: .githubIssue, repository: "org/web",
            title: "문서 보강", number: 4, action: "closed"))
    }

    // MARK: - 문장 다듬기와 묶음 제안

    func testAIPolishesTaskAndSubtaskTextWhileKeepingStructureAndLinks() async throws {
        let provider = IssueScriptedProvider()
        let env = try environment(provider)
        let task = try taskWithChecklist(env)
        let seed = try seedDraft(env)
        let item = try XCTUnwrap(seed.groups.flatMap(\.items).first { $0.taskIds == [task.id] })
        XCTAssertEqual(item.subitems.count, 1)

        provider.outputs = [try StableJSON.string(aiOutput(
            from: seed, texts: [item.itemId: "결제 이관 마무리"],
            subitemTexts: [item.itemId: ["다리 제거 완료"]]))]
        let result = try await env.reports.generateSubmission(reportDate: monday, mode: .userRequested, useAI: true)

        XCTAssertFalse(result.usedFallback, "\(result.findings)")
        let version = try created(result)
        let saved = try StableJSON.decode(SubmissionDraft.self, from: XCTUnwrap(version.structuredJSON))
        let savedItem = try XCTUnwrap(saved.groups.flatMap(\.items).first { $0.taskIds == [task.id] })
        XCTAssertEqual(savedItem.text, "결제 이관 마무리")
        XCTAssertEqual(savedItem.links, item.links)
        XCTAssertEqual(savedItem.subitems.count, 1)
        XCTAssertEqual(savedItem.subitems[0].text, "다리 제거 완료")
        XCTAssertEqual(savedItem.subitems[0].category, item.subitems[0].category)
        XCTAssertEqual(savedItem.subitems[0].links, item.subitems[0].links)
        XCTAssertEqual(savedItem.subitems[0].evidenceIds, item.subitems[0].evidenceIds)
        XCTAssertTrue(version.content.contains("진행 결제 이관 마무리"))
        XCTAssertTrue(version.content.contains(
            "  ㄴ 완료 다리 제거 완료 [pr](https://git.example.test/org/repo/pull/218)"))
    }

    func testAIAttachesUnlinkedIssueUnderTaskWithoutChangingTaskStatusOrCreatingTask() async throws {
        let provider = IssueScriptedProvider()
        let env = try environment(provider)
        let task = try taskWithChecklist(env)
        try add(env, .github, "pr-3", .init(kind: .githubPullRequest, repository: "org/web",
            title: "로그인 개선", number: 3, action: "merged", authoredByMe: true))
        let seed = try seedDraft(env)
        let items = seed.groups.flatMap(\.items)
        let taskItem = try XCTUnwrap(items.first { $0.taskIds == [task.id] })
        let issueItem = try XCTUnwrap(items.first { $0.taskIds.isEmpty })
        let tasksBefore = try env.repo.tasks().count

        provider.outputs = [try StableJSON.string(aiOutput(
            from: seed, texts: [issueItem.itemId: "로그인 흐름 개선"],
            groupings: [SubmissionAIGrouping(parentItemId: taskItem.itemId,
                                             childItemIds: [issueItem.itemId])]))]
        let result = try await env.reports.generateSubmission(reportDate: monday, mode: .userRequested, useAI: true)

        XCTAssertFalse(result.usedFallback, "\(result.findings)")
        let version = try created(result)
        let saved = try StableJSON.decode(SubmissionDraft.self, from: XCTUnwrap(version.structuredJSON))
        let savedItems = saved.groups.flatMap(\.items)
        XCTAssertEqual(savedItems.count, items.count - 1, "묶인 이슈는 상위 작업의 세부작업 줄로 들어간다")
        XCTAssertFalse(savedItems.contains { $0.taskIds.isEmpty })
        let savedTask = try XCTUnwrap(savedItems.first { $0.taskIds == [task.id] })
        XCTAssertEqual(savedTask.category, .inProgress, "묶음 때문에 업무 상태가 바뀌지 않는다")
        XCTAssertEqual(savedTask.links, taskItem.links)
        XCTAssertEqual(savedTask.subitems.count, 2, "기존 체크리스트 세부작업을 유지하고 이슈를 하나 붙인다")
        let moved = try XCTUnwrap(savedTask.subitems.first { $0.text == "로그인 흐름 개선" })
        XCTAssertEqual(moved.category, issueItem.category)
        XCTAssertEqual(moved.links, issueItem.links)
        XCTAssertEqual(moved.evidenceIds, issueItem.evidenceIds)
        XCTAssertTrue(moved.taskIds.isEmpty)
        XCTAssertEqual(try env.repo.tasks().count, tasksBefore, "묶음이 업무를 새로 만들지 않는다")
        XCTAssertTrue(version.content.contains("  ㄴ 완료 로그인 흐름 개선 [pr](\(prURL))"))
        XCTAssertFalse(result.findings.contains { $0.code == "missing_reportable" },
                       "묶인 이슈의 근거가 있으므로 누락 경고가 나오면 안 된다")
        let rows = try env.repo.reportEvidence(versionId: version.id)
        for sourceId in issueItem.evidenceIds {
            XCTAssertTrue(rows.contains { row in
                row.itemId == savedTask.itemId && row.taskId == nil && row.sourceId == sourceId
            }, "묶인 이슈 근거가 상위 줄의 report_evidence로 남아야 한다: \(sourceId)")
        }
    }

    func testAIGroupsTwoUnlinkedIssuesUnderOneOfThemKeepingEachStatusAndEvidence() async throws {
        let provider = IssueScriptedProvider()
        let env = try environment(provider)
        try addUnlinkedIssues(env)
        let seed = try seedDraft(env)
        let items = seed.groups.flatMap(\.items)
        XCTAssertEqual(items.count, 3)
        let prItem = try XCTUnwrap(items.first { $0.links.contains { $0.url == prURL } })
        let jiraItem = try XCTUnwrap(items.first { $0.links.contains { $0.url == jiraURL } })
        XCTAssertNotEqual(prItem.category, jiraItem.category)

        provider.outputs = [try StableJSON.string(aiOutput(
            from: seed, groupings: [SubmissionAIGrouping(parentItemId: prItem.itemId,
                                                         childItemIds: [jiraItem.itemId])]))]
        let result = try await env.reports.generateSubmission(reportDate: monday, mode: .userRequested, useAI: true)

        XCTAssertFalse(result.usedFallback, "\(result.findings)")
        let version = try created(result)
        let saved = try StableJSON.decode(SubmissionDraft.self, from: XCTUnwrap(version.structuredJSON))
        let savedItems = saved.groups.flatMap(\.items)
        XCTAssertEqual(savedItems.count, 2)
        let parent = try XCTUnwrap(savedItems.first { $0.links.contains { $0.url == prURL } })
        XCTAssertEqual(parent.category, prItem.category)
        XCTAssertEqual(parent.subitems.count, 1)
        XCTAssertEqual(parent.subitems[0].category, jiraItem.category, "세부작업은 자기 상태를 유지한다")
        XCTAssertEqual(parent.subitems[0].text, jiraItem.text)
        XCTAssertEqual(parent.subitems[0].links, jiraItem.links)
        XCTAssertEqual(parent.subitems[0].evidenceIds, jiraItem.evidenceIds)
        XCTAssertTrue(savedItems.allSatisfy { $0.taskIds.isEmpty })
        XCTAssertEqual(jiraItem.text, "결제 재시도")
        XCTAssertTrue(version.content.contains("  ㄴ 진행 \(jiraItem.text) [jira](\(jiraURL))"))
    }

    func testAIDroppingExistingEvidenceIsRejectedAndDeterministicReportKeepsIt() async throws {
        let provider = IssueScriptedProvider()
        let env = try environment(provider)
        let task = try env.tasks.createTask(title: "결제 이관", initialStatus: .inProgress, workDate: workDay)
        _ = try env.tasks.addActivity(taskId: task.id, body: "구현 완료", workDate: workDay)
        let seed = try seedDraft(env)
        let item = try XCTUnwrap(seed.groups.flatMap(\.items).first { $0.taskIds == [task.id] })
        XCTAssertFalse(item.evidenceIds.isEmpty)

        provider.outputs = [try StableJSON.string(aiOutput(
            from: seed, texts: [item.itemId: "다듬은 문장"],
            evidenceOverrides: [item.itemId: []]))]
        let result = try await env.reports.generateSubmission(reportDate: monday, mode: .userRequested, useAI: true)

        XCTAssertTrue(result.usedFallback)
        XCTAssertTrue(result.findings.contains {
            $0.code == "ai_submission_binding_mismatch" && $0.severity == .error
        })
        let version = try created(result)
        let saved = try StableJSON.decode(SubmissionDraft.self, from: XCTUnwrap(version.structuredJSON))
        XCTAssertEqual(saved.groups.flatMap(\.items).first { $0.taskIds == [task.id] }?.evidenceIds,
                       item.evidenceIds)
        XCTAssertEqual(try env.repo.reportEvidence(versionId: version.id).map(\.sourceId),
                       item.evidenceIds)
    }

    func testAITextWithDuplicateIssueLabelAndURLIsCleaned() async throws {
        let provider = IssueScriptedProvider()
        let env = try environment(provider)
        let task = try taskWithChecklist(env)
        try add(env, .github, "pr-3", .init(kind: .githubPullRequest, repository: "org/web",
            title: "로그인 개선", number: 3, action: "merged", authoredByMe: true))
        let seed = try seedDraft(env)
        let items = seed.groups.flatMap(\.items)
        let taskItem = try XCTUnwrap(items.first { $0.taskIds == [task.id] })
        let issueItem = try XCTUnwrap(items.first { $0.taskIds.isEmpty })

        provider.outputs = [try StableJSON.string(aiOutput(
            from: seed,
            texts: [taskItem.itemId: "결제 이관 repo#217",
                    issueItem.itemId: "로그인 개선 (web#3) \(prURL)"]))]
        let result = try await env.reports.generateSubmission(reportDate: monday, mode: .userRequested, useAI: true)

        XCTAssertFalse(result.usedFallback, "\(result.findings)")
        let version = try created(result)
        let saved = try StableJSON.decode(SubmissionDraft.self, from: XCTUnwrap(version.structuredJSON))
        let savedItems = saved.groups.flatMap(\.items)
        XCTAssertEqual(savedItems.first { $0.taskIds == [task.id] }?.text, "결제 이관")
        XCTAssertEqual(savedItems.first { $0.taskIds.isEmpty }?.text, "로그인 개선")
        XCTAssertTrue(version.content.contains("완료 로그인 개선 [pr](\(prURL))"))
        XCTAssertFalse(version.content.contains("web#3"))
    }

    // MARK: - 검증 실패는 결정적 초안으로 남는다

    private struct RejectionCase {
        let name: String
        let expectedCode: String
        let makeOutput: (SubmissionDraft, WorkTask) -> String
    }

    func testInvalidAIResponsesAreRejectedAndLeaveDeterministicStructureAndLinks() async throws {
        let cases: [RejectionCase] = [
            RejectionCase(name: "missing", expectedCode: "ai_submission_items_mismatch") { seed, _ in
                var output = SubmissionAIOutput(groups: seed.groups.map { group in
                    SubmissionAIGroup(heading: group.heading, items: group.items.map { item in
                        SubmissionAIItem(itemId: item.itemId, category: item.category, text: item.text,
                                         taskIds: item.taskIds, projectIds: item.projectIds,
                                         planItemIds: item.planItemIds, evidenceIds: item.evidenceIds)
                    })
                })
                output.groups[0].items.removeLast()
                return try! StableJSON.string(output)
            },
            RejectionCase(name: "duplicate", expectedCode: "ai_submission_items_mismatch") { seed, _ in
                var output = SubmissionAIOutput(groups: seed.groups.map { group in
                    SubmissionAIGroup(heading: group.heading, items: group.items.map { item in
                        SubmissionAIItem(itemId: item.itemId, category: item.category, text: item.text,
                                         taskIds: item.taskIds, projectIds: item.projectIds,
                                         planItemIds: item.planItemIds, evidenceIds: item.evidenceIds)
                    })
                })
                let duplicate = output.groups[0].items[0]
                output.groups[0].items.append(duplicate)
                return try! StableJSON.string(output)
            },
            RejectionCase(name: "added", expectedCode: "ai_submission_items_mismatch") { seed, _ in
                var output = SubmissionAIOutput(groups: seed.groups.map { group in
                    SubmissionAIGroup(heading: group.heading, items: group.items.map { item in
                        SubmissionAIItem(itemId: item.itemId, category: item.category, text: item.text,
                                         taskIds: item.taskIds, projectIds: item.projectIds,
                                         planItemIds: item.planItemIds, evidenceIds: item.evidenceIds)
                    })
                })
                let first = output.groups[0].items[0]
                output.groups[0].items.append(SubmissionAIItem(
                    itemId: "invented-line", category: first.category, text: "지어낸 항목",
                    taskIds: first.taskIds, projectIds: first.projectIds,
                    planItemIds: first.planItemIds, evidenceIds: first.evidenceIds))
                return try! StableJSON.string(output)
            },
            RejectionCase(name: "unknownItem", expectedCode: "ai_submission_grouping_unknown_item") { seed, _ in
                let items = seed.groups.flatMap(\.items)
                let output = SubmissionAIOutput(groups: [
                    SubmissionAIGroup(heading: seed.groups[0].heading, items: items.map { item in
                        SubmissionAIItem(itemId: item.itemId, category: item.category, text: item.text,
                                         taskIds: item.taskIds, projectIds: item.projectIds,
                                         planItemIds: item.planItemIds, evidenceIds: item.evidenceIds)
                    }),
                ], groupings: [SubmissionAIGrouping(parentItemId: items[0].itemId,
                                                     childItemIds: ["missing-item"])])
                return try! StableJSON.string(output)
            },
            RejectionCase(name: "moveTask", expectedCode: "ai_submission_grouping_not_allowed") { seed, task in
                let items = seed.groups.flatMap(\.items)
                let taskItem = items.first { $0.taskIds == [task.id] }!
                let issueItem = items.first { $0.taskIds.isEmpty }!
                let output = SubmissionAIOutput(groups: [
                    SubmissionAIGroup(heading: seed.groups[0].heading, items: items.map { item in
                        SubmissionAIItem(itemId: item.itemId, category: item.category, text: item.text,
                                         taskIds: item.taskIds, projectIds: item.projectIds,
                                         planItemIds: item.planItemIds, evidenceIds: item.evidenceIds)
                    }),
                ], groupings: [SubmissionAIGrouping(parentItemId: issueItem.itemId,
                                                     childItemIds: [taskItem.itemId])])
                return try! StableJSON.string(output)
            },
            RejectionCase(name: "cycle", expectedCode: "ai_submission_grouping_cycle") { seed, _ in
                let items = seed.groups.flatMap(\.items).filter { $0.taskIds.isEmpty }
                let output = SubmissionAIOutput(groups: [
                    SubmissionAIGroup(heading: seed.groups[0].heading, items: seed.groups.flatMap(\.items).map { item in
                        SubmissionAIItem(itemId: item.itemId, category: item.category, text: item.text,
                                         taskIds: item.taskIds, projectIds: item.projectIds,
                                         planItemIds: item.planItemIds, evidenceIds: item.evidenceIds)
                    }),
                ], groupings: [
                    SubmissionAIGrouping(parentItemId: items[0].itemId, childItemIds: [items[1].itemId]),
                    SubmissionAIGrouping(parentItemId: items[1].itemId, childItemIds: [items[0].itemId]),
                ])
                return try! StableJSON.string(output)
            },
            RejectionCase(name: "depth", expectedCode: "ai_submission_grouping_depth") { seed, _ in
                let items = seed.groups.flatMap(\.items).filter { $0.taskIds.isEmpty }
                let output = SubmissionAIOutput(groups: [
                    SubmissionAIGroup(heading: seed.groups[0].heading, items: seed.groups.flatMap(\.items).map { item in
                        SubmissionAIItem(itemId: item.itemId, category: item.category, text: item.text,
                                         taskIds: item.taskIds, projectIds: item.projectIds,
                                         planItemIds: item.planItemIds, evidenceIds: item.evidenceIds)
                    }),
                ], groupings: [
                    SubmissionAIGrouping(parentItemId: items[0].itemId, childItemIds: [items[1].itemId]),
                    SubmissionAIGrouping(parentItemId: items[1].itemId, childItemIds: [items[2].itemId]),
                ])
                return try! StableJSON.string(output)
            },
            RejectionCase(name: "statusChange", expectedCode: "ai_submission_binding_mismatch") { seed, task in
                let items = seed.groups.flatMap(\.items)
                let taskItem = items.first { $0.taskIds == [task.id] }!
                let output = SubmissionAIOutput(groups: [
                    SubmissionAIGroup(heading: seed.groups[0].heading, items: items.map { item in
                        SubmissionAIItem(itemId: item.itemId,
                                         category: item.itemId == taskItem.itemId ? .completed : item.category,
                                         text: item.text, taskIds: item.taskIds,
                                         projectIds: item.projectIds, planItemIds: item.planItemIds,
                                         evidenceIds: item.evidenceIds)
                    }),
                ])
                return try! StableJSON.string(output)
            },
            RejectionCase(name: "inventedItemURL", expectedCode: "unknown_url") { seed, task in
                let items = seed.groups.flatMap(\.items)
                let taskItem = items.first { $0.taskIds == [task.id] }!
                let output = SubmissionAIOutput(groups: [
                    SubmissionAIGroup(heading: seed.groups[0].heading, items: items.map { item in
                        SubmissionAIItem(itemId: item.itemId, category: item.category,
                                         text: item.itemId == taskItem.itemId
                                            ? "\(item.text) https://invented.example.test/x" : item.text,
                                         taskIds: item.taskIds, projectIds: item.projectIds,
                                         planItemIds: item.planItemIds, evidenceIds: item.evidenceIds)
                    }),
                ])
                return try! StableJSON.string(output)
            },
            RejectionCase(name: "inventedSubitemURL", expectedCode: "unknown_url") { seed, task in
                let items = seed.groups.flatMap(\.items)
                let taskItem = items.first { $0.taskIds == [task.id] }!
                let output = SubmissionAIOutput(groups: [
                    SubmissionAIGroup(heading: seed.groups[0].heading, items: items.map { item in
                        SubmissionAIItem(itemId: item.itemId, category: item.category, text: item.text,
                                         taskIds: item.taskIds, projectIds: item.projectIds,
                                         planItemIds: item.planItemIds, evidenceIds: item.evidenceIds,
                                         subitems: item.itemId == taskItem.itemId
                                            ? [SubmissionAISubitem(text: "다리 제거 https://invented.example.test/x")]
                                            : [])
                    }),
                ])
                return try! StableJSON.string(output)
            },
            RejectionCase(name: "extraSubitem", expectedCode: "ai_submission_subitems_mismatch") { seed, task in
                let items = seed.groups.flatMap(\.items)
                let taskItem = items.first { $0.taskIds == [task.id] }!
                let output = SubmissionAIOutput(groups: [
                    SubmissionAIGroup(heading: seed.groups[0].heading, items: items.map { item in
                        SubmissionAIItem(itemId: item.itemId, category: item.category, text: item.text,
                                         taskIds: item.taskIds, projectIds: item.projectIds,
                                         planItemIds: item.planItemIds, evidenceIds: item.evidenceIds,
                                         subitems: item.itemId == taskItem.itemId
                                            ? [SubmissionAISubitem(text: "a"), SubmissionAISubitem(text: "b")]
                                            : [])
                    }),
                ])
                return try! StableJSON.string(output)
            },
            RejectionCase(name: "subitemStatusChange", expectedCode: "ai_submission_binding_mismatch") { seed, task in
                let items = seed.groups.flatMap(\.items)
                let taskItem = items.first { $0.taskIds == [task.id] }!
                let output = SubmissionAIOutput(groups: [
                    SubmissionAIGroup(heading: seed.groups[0].heading, items: items.map { item in
                        SubmissionAIItem(itemId: item.itemId, category: item.category, text: item.text,
                                         taskIds: item.taskIds, projectIds: item.projectIds,
                                         planItemIds: item.planItemIds, evidenceIds: item.evidenceIds,
                                         subitems: item.itemId == taskItem.itemId
                                            ? [SubmissionAISubitem(text: "다듬은 세부작업", category: .inProgress)]
                                            : [])
                    }),
                ])
                return try! StableJSON.string(output)
            },
        ]

        for testCase in cases {
            let provider = IssueScriptedProvider()
            let env = try environment(provider)
            let task = try taskWithChecklist(env)
            try addUnlinkedIssues(env)
            let seed = try seedDraft(env)
            provider.outputs = [testCase.makeOutput(seed, task)]
            let result = try await env.reports.generateSubmission(reportDate: monday, mode: .userRequested, useAI: true)

            XCTAssertTrue(result.usedFallback, testCase.name)
            XCTAssertEqual(result.aiJobStatus, .succeeded, testCase.name)
            XCTAssertTrue(result.findings.contains { $0.code == testCase.expectedCode && $0.severity == .error },
                          "\(testCase.name): \(result.findings.map(\.code))")
            let version = try created(result)
            XCTAssertEqual(version.generator, "deterministic", testCase.name)
            XCTAssertEqual(version.content, SubmissionComposer.render(seed), testCase.name)
            let stored = try StableJSON.decode(SubmissionDraft.self, from: XCTUnwrap(version.structuredJSON))
            XCTAssertEqual(stored, seed, testCase.name)
            XCTAssertTrue(version.content.contains("  ㄴ 완료 다리 제거 [pr](https://git.example.test/org/repo/pull/218)"),
                          "앱이 만든 세부작업과 링크를 유지한다: \(testCase.name)")
        }
    }

    // MARK: - 이전 저장 프롬프트와 이전 형식 응답

    func testOldSavedPromptAndOldResponseFormatStillProduceStructureAndLinks() async throws {
        let provider = IssueScriptedProvider()
        let env = try environment(provider)
        let task = try taskWithChecklist(env)
        try add(env, .github, "pr-3", .init(kind: .githubPullRequest, repository: "org/web",
            title: "로그인 개선", number: 3, action: "merged", authoredByMe: true))
        let template = try XCTUnwrap(try env.templates.preferredTemplate(for: .submissionWeekly))
        let custom = try env.templates.saveNewVersion(
            templateId: template.id,
            instructions: "팀 주간보고를 간결한 문장으로 작성한다. groups와 items만 반환하고 긴 URL은 넣지 않는다.",
            outputExample: "기타\n완료 변경 내용", skillRef: nil)
        let versionsBefore = try env.templates.versions(templateId: template.id)
        let seed = try seedDraft(env)
        let items = seed.groups.flatMap(\.items)
        let taskItem = try XCTUnwrap(items.first { $0.taskIds == [task.id] })
        let issueItem = try XCTUnwrap(items.first { $0.taskIds.isEmpty })

        // 이전 스키마처럼 링크·세부작업·묶음 필드 없이 응답한다.
        var legacy = seed
        for groupIndex in legacy.groups.indices {
            for itemIndex in legacy.groups[groupIndex].items.indices {
                let id = legacy.groups[groupIndex].items[itemIndex].itemId
                if id == taskItem.itemId { legacy.groups[groupIndex].items[itemIndex].text = "다듬은 작업 문장" }
                if id == issueItem.itemId { legacy.groups[groupIndex].items[itemIndex].text = "다듬은 이슈 문장" }
                legacy.groups[groupIndex].items[itemIndex].links = []
                legacy.groups[groupIndex].items[itemIndex].subitems = []
            }
        }
        provider.outputs = [try StableJSON.string(legacy)]
        let result = try await env.reports.generateSubmission(reportDate: monday, mode: .userRequested, useAI: true)

        XCTAssertFalse(result.usedFallback, "\(result.findings)")
        let version = try created(result)
        let saved = try StableJSON.decode(SubmissionDraft.self, from: XCTUnwrap(version.structuredJSON))
        let savedTask = try XCTUnwrap(saved.groups.flatMap(\.items).first { $0.taskIds == [task.id] })
        XCTAssertEqual(savedTask.text, "다듬은 작업 문장")
        XCTAssertEqual(savedTask.links, taskItem.links)
        XCTAssertEqual(savedTask.subitems, taskItem.subitems)
        XCTAssertTrue(version.content.contains("진행 다듬은 작업 문장 [pr](https://git.example.test/org/repo/pull/217)"))
        XCTAssertTrue(version.content.contains("  ㄴ 완료 다리 제거 [pr](https://git.example.test/org/repo/pull/218)"))
        XCTAssertTrue(version.content.contains("완료 다듬은 이슈 문장 [pr](\(prURL))"))

        let instructions = try XCTUnwrap(provider.inputs.first?.instructions)
        XCTAssertTrue(instructions.contains("subitems"))
        XCTAssertTrue(instructions.contains("groupings"))
        XCTAssertEqual(try env.templates.activeVersion(templateId: template.id), custom)
        XCTAssertEqual(try env.templates.versions(templateId: template.id), versionsBefore)
    }
}
