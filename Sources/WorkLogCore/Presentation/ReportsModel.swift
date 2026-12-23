import Foundation
import Observation

/// 지난주 제출용 주간보고와 비교한 완료/진행/예정 항목 수 변화. 모두 결정적 집계다.
public struct SubmissionWeekDelta: Equatable, Sendable {
    public var completedCount: Int
    public var inProgressCount: Int
    public var plannedCount: Int
    public var previousCompletedCount: Int
    public var previousInProgressCount: Int
    public var previousPlannedCount: Int

    public var completedDelta: Int { completedCount - previousCompletedCount }
    public var inProgressDelta: Int { inProgressCount - previousInProgressCount }
    public var plannedDelta: Int { plannedCount - previousPlannedCount }

    public init(completedCount: Int, inProgressCount: Int, plannedCount: Int,
                previousCompletedCount: Int, previousInProgressCount: Int, previousPlannedCount: Int) {
        self.completedCount = completedCount; self.inProgressCount = inProgressCount
        self.plannedCount = plannedCount
        self.previousCompletedCount = previousCompletedCount
        self.previousInProgressCount = previousInProgressCount
        self.previousPlannedCount = previousPlannedCount
    }
}

/// 제출용 주간보고의 제출 전 점검 결과. 고정 사실과 초안에서 결정적으로 계산하며 AI를 호출하지 않는다.
public struct SubmissionReviewSummary: Equatable, Sendable {
    /// 근거(진행 기록) ID가 없는 실적 항목의 문구. 계획 항목은 근거 대상이 아니므로 제외한다.
    public var itemsWithoutEvidenceTitles: [String]
    /// 기간 중 상태 변화 사건·활동이 없는데 진행 중인 업무 제목.
    public var staleInProgressTaskTitles: [String]
    /// 실적 주 종료 기준 마감이 지난 미완료 업무 제목.
    public var overdueTaskTitles: [String]
    /// 초안의 확정 계획 항목 수.
    public var confirmedPlanCount: Int
    /// 지난주 보고서와 비교한 항목 수 변화. 지난주 보고서가 없거나 초안을 해독할 수 없으면 nil.
    public var previousWeekDelta: SubmissionWeekDelta?

    public var issueCount: Int {
        itemsWithoutEvidenceTitles.count + staleInProgressTaskTitles.count + overdueTaskTitles.count
    }
    public var hasIssues: Bool { issueCount > 0 }

    public init(itemsWithoutEvidenceTitles: [String] = [], staleInProgressTaskTitles: [String] = [],
                overdueTaskTitles: [String] = [], confirmedPlanCount: Int = 0,
                previousWeekDelta: SubmissionWeekDelta? = nil) {
        self.itemsWithoutEvidenceTitles = itemsWithoutEvidenceTitles
        self.staleInProgressTaskTitles = staleInProgressTaskTitles
        self.overdueTaskTitles = overdueTaskTitles
        self.confirmedPlanCount = confirmedPlanCount
        self.previousWeekDelta = previousWeekDelta
    }
}

/// Explicit report actions. Families, frozen evidence and confirmed versions stay separate.
@Observable @MainActor public final class ReportsModel {
    public var family: ReportFamily = .submission
    public var reportDate: WorkDate
    public var performanceDate: WorkDate
    public var periodType: PeriodType = .weekly
    public var evaluationPeriodId: String?
    public var useAI: Bool
    public var content = ""
    public var includedSubmissionIds: Set<String> = []
    public private(set) var submissionDraft: SubmissionDraft?
    public var evaluationStart: WorkDate { didSet { proposal = nil } }
    public var evaluationEnd: WorkDate { didSet { proposal = nil } }
    public var deriveEvaluationStart = false { didSet { proposal = nil } }
    public private(set) var submissionReports: [Report] = []
    public private(set) var performanceReports: [Report] = []
    public private(set) var evaluationPeriods: [EvaluationPeriod] = []
    public private(set) var proposal: EvaluationPeriodProposal?
    public private(set) var report: Report?
    public private(set) var versions: [ReportVersion] = []
    public private(set) var version: ReportVersion?
    /// 재생성 보호: 화면에 보이던 수정본·확정본을 그대로 두고 새 버전을 대기시킬 때 담는다.
    public private(set) var pendingRegeneration: ReportVersion?
    /// 복사·확정 등 사용자에게 보여줄 마지막 상태 문구. 버전 상태와는 무관하다.
    public private(set) var statusMessage: String?
    public private(set) var evidence: [ReportEvidenceRow] = []
    public private(set) var sources: [FactSource] = []
    /// 본문의 근거·업무 ID를 읽을 수 있는 내용으로 바꾸는 고정 자료.
    public private(set) var readingContext = ReportReadingContext()
    public private(set) var findings: [ValidationFinding] = []
    public private(set) var usedFallback = false
    public private(set) var aiJobStatus: AIJobStatus?
    public private(set) var isStale = false
    /// 원본은 같지만 앱의 작성 기준이 바뀌어, 같은 기록으로 지금 만들면 본문이 달라지는지.
    private var usesOlderDraftRules = false
    public private(set) var isGenerating = false
    public private(set) var errorMessage: String?
    /// 제출용 주간보고의 제출 전 점검 요약. 제출용이 아니거나 초안·사실이 없으면 nil.
    public private(set) var submissionReview: SubmissionReviewSummary?
    public var isAIAvailable: Bool { environment.aiRunner != nil }
    public var visibleReports: [Report] { family == .submission ? submissionReports : performanceReports }
    public private(set) var isRevisingConfirmed = false
    public var canCreateRevision: Bool { !isGenerating && version?.state == .confirmed }
    public func beginConfirmedRevision() {
        guard canCreateRevision else { return }
        isRevisingConfirmed = true
        statusMessage = "확정본의 본문과 근거로 새 수정본을 만듭니다. 저장 전에는 버전이 생성되지 않습니다."
    }
    public var canEdit: Bool { !isGenerating && (version?.state == .draft || version?.state == .edited || (version?.state == .confirmed && isRevisingConfirmed)) }
    public var hasChanges: Bool { canEdit && content != version?.content }
    /// 대기 중인 새 초안이 있으면 현재 화면 본문과의 줄 단위 차이.
    public var pendingDiff: [DiffLine] {
        guard let pendingRegeneration else { return [] }
        return LineDiff.diff(old: content, new: pendingRegeneration.content)
    }
    /// 재생성 버튼 제목. 수정본·확정본을 보고 있으면 새 버전이 화면을 덮지 않는다.
    public var regenerateTitle: String {
        switch version?.state {
        case .edited, .confirmed: return "새 초안 만들기(현재 본문 유지)"
        default: return "초안 다시 만들기"
        }
    }
    /// 현재 버전을 편집할 수 없을 때의 이유. 편집 가능하면 nil.
    public var readOnlyReason: String? {
        guard !canEdit, !isGenerating else { return nil }
        switch version?.state {
        case .confirmed: return "이 본문으로 새 수정본을 만들면 기존 근거를 유지합니다. 재생성은 최신 기록을 다시 반영합니다."
        case .superseded: return "이전 버전은 수정할 수 없습니다."
        default: return nil
        }
    }
    /// 현재 버전 상태에서 사용자가 다음에 할 행동 안내. 생성 중이거나 버전이 없으면 nil.
    public var nextActionHint: String? {
        guard !isGenerating, version != nil else { return nil }
        if hasChanges { return "변경 내용을 저장(⌘S)한 뒤 복사하거나 보고서를 확정하세요." }
        switch version?.state {
        case .draft: return "내용을 검토하고 본문 복사 또는 보고서 확정을 진행하세요."
        case .edited: return "수정한 본문을 복사하거나 보고서 확정으로 버전을 고정하세요."
        case .confirmed: return "확정본입니다. 바로 복사하거나 ‘새 수정본 만들기’로 다음 버전을 작성하세요."
        case .superseded: return "이전 버전입니다. 최신 버전으로 이동하거나 본문을 참고용으로 복사하세요."
        case nil: return nil
        }
    }
    /// 현재 버전 상태 라벨. 예: "초안 v1", "확정본 v2".
    public var stateLabel: String {
        guard let version else { return "" }
        let base: String
        switch version.state {
        case .draft: base = "초안"
        case .edited: base = "수정본"
        case .confirmed: base = "확정본"
        case .superseded: base = "이전 버전"
        }
        return "\(base) v\(version.version)"
    }
    /// "지난주 실적 9월 28일(월) ~ 10월 4일(일) · 일요일 종료 기준"
    public var previousPeriodLabel: String {
        "지난주 실적 \(KoreanDateLabel.range(submissionPeriods.previous, calendar: environment.calendar)) · 일요일 종료 기준"
    }
    /// "이번 주 계획 10월 5일(월) ~ 10월 11일(일)"
    public var planPeriodLabel: String {
        "이번 주 계획 \(KoreanDateLabel.range(submissionPeriods.plan, calendar: environment.calendar))"
    }
    /// 현재 family의 활성 템플릿 표시. 예: "제출용 주간보고 v1". 템플릿이 없으면 nil.
    public var templateLabel: String? {
        let purpose: TemplatePurpose
        switch family {
        case .submission: purpose = .submissionWeekly
        case .performance: purpose = periodType == .daily ? .performanceDaily : .performancePeriodic
        }
        guard let template = try? environment.templates.preferredTemplate(for: purpose),
              let active = try? environment.templates.activeVersion(templateId: template.id) else {
            return nil
        }
        let name = family == .submission ? "제출용 주간보고" : "성과자료"
        return "\(name) v\(active.version)"
    }
    /// 화면 목적 부제. 주간보고와 성과자료를 "Weekly" 같은 공통 이름으로 합치지 않는다.
    public var purposeLabel: String {
        family == .submission ? "팀 제출용" : "성과평가용 상세 기록"
    }
    @ObservationIgnored private let environment: AppEnvironment
    @ObservationIgnored private var results: [String: ReportGenerationResult] = [:]
    @ObservationIgnored private var pendingVersionId: String?
    /// 생성 중에 들어온 원본 변경 알림. 생성이 끝난 뒤 현재 버전으로 한 번만 다시 검사한다.
    @ObservationIgnored private var needsStaleRecheck = false

    public init(environment: AppEnvironment) {
        self.environment = environment
        let today = environment.calendar.workDate(of: environment.options.clock.now())
        reportDate = environment.periods.weekStart(containing: today)
        performanceDate = today; evaluationStart = today; evaluationEnd = today
        useAI = environment.aiRunner != nil
    }
    public var submissionPeriods: (previous: DateRange, plan: DateRange) {
        environment.periods.submissionWeek(reportDate: reportDate)
    }
    /// 주입된 시계·달력 기준 오늘 날짜. `Date()`를 직접 호출하지 않는다.
    public var today: WorkDate { environment.calendar.workDate(of: environment.options.clock.now()) }
    /// 오늘이 속한 주의 월요일(ISO 주 시작).
    public var currentSubmissionWeekStart: WorkDate { environment.periods.weekStart(containing: today) }
    /// 보고 주가 이번 주인지. 기간 이동 버튼의 활성 상태에 쓴다.
    public var isCurrentSubmissionWeek: Bool {
        environment.periods.weekStart(containing: reportDate) == currentSubmissionWeekStart
    }
    /// 주간보고 기간을 주 단위로 이동한다. 주 시작일은 항상 월요일로 맞춘다.
    public func moveSubmissionWeek(by weeks: Int) {
        guard !isGenerating, !hasChanges else { return }
        reportDate = environment.calendar.adding(days: weeks * 7,
                                                 to: environment.periods.weekStart(containing: reportDate))
    }
    /// 주간보고 기간을 이번 주로 되돌린다.
    public func selectCurrentSubmissionWeek() {
        guard !isGenerating, !hasChanges else { return }
        reportDate = currentSubmissionWeekStart
    }
    /// 성과자료 기준일을 기간 유형 경계만큼 이동한다. 평가 기간 선택 중에는 이동하지 않는다.
    public func movePerformancePeriod(by offset: Int) {
        guard !isGenerating, !hasChanges, evaluationPeriodId == nil else { return }
        switch periodType {
        case .daily: performanceDate = environment.calendar.adding(days: offset, to: performanceDate)
        case .weekly: performanceDate = environment.calendar.adding(days: offset * 7, to: performanceDate)
        case .monthly: performanceDate = environment.calendar.adding(months: offset, to: performanceDate)
        case .quarterly: performanceDate = environment.calendar.adding(months: offset * 3, to: performanceDate)
        case .yearly: return
        }
        loadSelection()
    }
    /// 성과자료 기준일을 오늘로 되돌린다.
    public func selectPerformanceToday() {
        guard !isGenerating, !hasChanges else { return }
        evaluationPeriodId = nil
        performanceDate = today
        loadSelection()
    }
    /// 성과자료 기준일을 어제로 되돌린다.
    public func selectPerformanceYesterday() {
        guard !isGenerating, !hasChanges else { return }
        evaluationPeriodId = nil
        performanceDate = environment.calendar.adding(days: -1, to: today)
        loadSelection()
    }
    /// Reloads the report lists; a user-initiated reload discards a deferred version request.
    public func load() {
        pendingVersionId = nil
        pendingRegeneration = nil
        statusMessage = nil
        reloadLists()
    }
    /// Defer exact-version navigation until the destination loads its selection.
    public func requestVersionSelection(_ id: String) {
        guard !isGenerating, !hasChanges else { return }
        pendingVersionId = id
    }
    /// Read-only navigation never calls AI or generates a report.
    public func loadSelection() {
        guard !isGenerating, !hasChanges else { return }
        reportDate = environment.periods.weekStart(containing: reportDate)
        // Keep the pending request alive until it is consumed below.
        reloadLists()
        guard errorMessage == nil else { return }
        if let id = pendingVersionId {
            pendingVersionId = nil
            do {
                guard let requested = try environment.repo.reportVersion(id: id),
                      let selected = try environment.repo.report(id: requested.reportId) else {
                    errorMessage = "요청한 리포트 버전을 찾을 수 없습니다. 그래프를 새로고침하세요."
                    return
                }
                try showReport(selected, versionId: requested.id)
            } catch { errorMessage = "리포트 버전을 불러오지 못했습니다. 다시 선택하세요." }
            return
        }
        let match = visibleReports.first {
            if family == .submission { return $0.periodKey == reportDate.iso }
            if let evaluationPeriodId { return $0.evaluationPeriodId == evaluationPeriodId }
            return $0.periodType == periodType && $0.periodKey == environment.periods.periodKey(periodType, containing: performanceDate)
        }
        if let match {
            // Period/family changes made by navigation can trigger additional view reloads.
            // Keep the exact version while those controls still identify the same report.
            let selectedVersionId = report?.id == match.id ? version?.id : nil
            do { try showReport(match, versionId: selectedVersionId) }
            catch { errorMessage = "리포트 버전을 불러오지 못했습니다. 다시 선택하세요." }
        } else { clearPreview() }
    }
    /// A direct user selection supersedes any deferred version request.
    public func selectReport(_ id: String) {
        guard !isGenerating, !hasChanges, let selected = visibleReports.first(where: { $0.id == id }) else { return }
        pendingVersionId = nil
        pendingRegeneration = nil
        statusMessage = nil
        do {
            try showReport(selected)
            errorMessage = nil
        } catch { errorMessage = "리포트 버전을 불러오지 못했습니다. 다시 선택하세요." }
    }
    /// A direct user selection supersedes any deferred version request.
    public func selectVersion(_ id: String) {
        guard !isGenerating, !hasChanges, let selected = versions.first(where: { $0.id == id }) else { return }
        pendingVersionId = nil
        pendingRegeneration = nil
        statusMessage = nil
        do { try showVersion(selected); errorMessage = nil }
        catch { errorMessage = "버전의 근거를 불러오지 못했습니다. 다시 선택하세요." }
    }
    /// 사용자가 명시적으로 실행하는 생성. 현재 수정본·확정본은 화면에서 유지하고 새 버전을 대기시킨다.
    public func generate() async {
        await runGeneration(useAI: useAI && isAIAvailable, mode: .userRequested)
    }
    /// 주간보고 화면 진입 시: 그 주 본문이 없으면 AI 없이 결정적 초안을 즉시 준비한다.
    /// 성과자료(.performance)는 자동 생성하지 않는다(명시 실행 유지).
    /// 이미 본문이 있으면 기존 선택을 수행하고, 손대지 않은 기록 기반 초안만 최신 기록으로 갱신한다.
    /// 특정 버전 열기 요청이 있으면 그 버전만 보여주고 아무것도 생성하지 않는다.
    public func ensureDraftForCurrentPeriod() async {
        guard family == .submission, !isGenerating, !hasChanges else { return }
        reportDate = environment.periods.weekStart(containing: reportDate)
        if pendingVersionId != nil { loadSelection(); return }
        // 리포트 행은 본문보다 먼저 저장되므로, 생성이 중단되면 본문 없는 리포트가 남을 수 있다.
        let hasBody: Bool
        do {
            let existing = try environment.repo.report(family: .submission, periodType: .weekly,
                                                       periodKey: reportDate.iso)
            hasBody = try existing.map { try environment.reportStore.bundle(reportId: $0.id).latest != nil } ?? false
        } catch {
            errorMessage = "리포트 목록을 불러오지 못했습니다. 다시 불러오세요."
            return
        }
        if hasBody {
            loadSelection()
            await refreshUntouchedDraft()
            return
        }
        // mode .automatic: 같은 원본이면 새 버전을 만들지 않아 화면을 다시 열어도 초안이 중복되지 않는다.
        await runGeneration(useAI: false, mode: .automatic)
    }
    /// 기록·확정 계획이나 앱의 작성 기준이 바뀌었으면 손대지 않은 기록 기반 초안을 AI 없이 새 버전으로 갱신한다.
    /// 수정본·확정본·AI 초안·이전 버전과 저장 전 편집·포함 선택은 바꾸지 않고 변경 여부만 다시 검사한다.
    public func refreshUntouchedDraft() async {
        guard version != nil else { return }
        guard !isGenerating else { needsStaleRecheck = true; return }
        checkStale()
        guard isStale || usesOlderDraftRules, errorMessage == nil, family == .submission, !hasChanges, pendingRegeneration == nil,
              report?.periodKey == reportDate.iso, let version, version.id == versions.last?.id,
              version.state == .draft, version.generator == "deterministic",
              includedSubmissionIds == Set(submissionDraft?.groups.flatMap(\.items).map(\.itemId) ?? []) else { return }
        let reason = isStale ? "바뀐 기록·계획을" : "바뀐 작성 기준을"
        // 자동 모드는 원본이 같으면 새 버전을 만들지 않는다.
        await runGeneration(useAI: false, mode: isStale ? .automatic : .userRequested)
        if errorMessage == nil, let refreshed = self.version, refreshed.id != version.id {
            statusMessage = "\(reason) 반영해 초안 v\(refreshed.version)로 갱신했습니다"
        }
    }
    /// 대기 중인 새 초안을 화면에 적용한다. 새 버전은 이력에 이미 저장되어 있다.
    public func applyPendingRegeneration() {
        guard !isGenerating, let pending = pendingRegeneration else { return }
        do {
            try showVersion(pending)
            pendingRegeneration = nil
            errorMessage = nil
        } catch { errorMessage = "새 초안을 열지 못했습니다. 다시 시도하세요." }
    }
    /// 화면에 보던 버전을 유지한 채 대기 중인 새 초안을 닫는다. 새 버전은 이력에 남는다.
    public func dismissPendingRegeneration() {
        pendingRegeneration = nil
    }
    /// 복사 완료 문구만 남긴다. 버전 상태(초안/수정본/확정본)는 바뀌지 않는다.
    public func markCopied() {
        statusMessage = "클립보드에 복사했습니다 · 제출 상태는 바뀌지 않습니다"
    }
    private func runGeneration(useAI: Bool, mode: GenerationMode) async {
        guard !isGenerating, !hasChanges else { return }
        isGenerating = true; errorMessage = nil; statusMessage = nil
        defer {
            isGenerating = false
            // 생성이 화면 버전을 바꿨을 수 있으므로 미뤄 둔 검사는 새 버전으로 다시 한다.
            if needsStaleRecheck { needsStaleRecheck = false; checkStale() }
        }
        let displayed = version
        do {
            let result: ReportGenerationResult
            if family == .submission {
                reportDate = environment.periods.weekStart(containing: reportDate)
                result = try await environment.reports.generateSubmission(reportDate: reportDate, mode: mode, useAI: useAI)
            } else if let evaluationPeriodId {
                result = try await environment.reports.generateEvaluation(periodId: evaluationPeriodId, mode: mode, useAI: useAI)
            } else {
                result = try await environment.reports.generatePerformance(periodType: periodType, containing: performanceDate, mode: mode, useAI: useAI)
            }
            let saved: ReportVersion
            switch result.outcome { case .created(let row), .unchanged(let row): saved = row }
            results[saved.id] = result
            load(); report = result.report
            versions = try environment.repo.reportVersions(reportId: result.report.id)
            let preservesDisplay = displayed.map {
                ($0.state == .edited || $0.state == .confirmed)
                    && $0.reportId == result.report.id && $0.id != saved.id
            } ?? false
            if preservesDisplay {
                // 수정본·확정본은 화면에서 유지하고 새 버전은 대기시킨다(적용은 사용자가 결정).
                pendingRegeneration = saved
            } else {
                pendingRegeneration = nil
                try showVersion(saved)
            }
        } catch { errorMessage = "리포트를 생성하지 못했습니다. 기록과 AI 연결을 확인하고 다시 생성하세요." }
    }
    public func saveEdits() {
        guard canEdit, hasChanges, let version else { return }
        do { try refreshVersion(environment.reports.edit(versionId: version.id, content: content)); errorMessage = nil }
        catch { errorMessage = "본문을 저장하지 못했습니다. 입력은 유지됩니다. 다시 저장하세요." }
    }
    public func discardEdits() { content = version?.content ?? ""; isRevisingConfirmed = false }
    public func applySubmissionSelection() {
        guard canEdit, !hasChanges, version?.state == .draft, var draft = submissionDraft else { return }
        draft.groups = draft.groups.compactMap { group in
            var filtered = group
            filtered.items = group.items.filter { includedSubmissionIds.contains($0.itemId) }
            return filtered.items.isEmpty ? nil : filtered
        }
        content = SubmissionComposer.render(draft)
    }
    public func confirm() {
        guard canEdit, !hasChanges, let version, version.state != .confirmed else { return }
        do {
            let confirmed = try environment.reports.confirm(versionId: version.id)
            try refreshVersion(confirmed)
            load()
            statusMessage = "확정본 v\(confirmed.version) · 이후 수정은 새 버전으로 남습니다"
        } catch { errorMessage = "리포트를 확정하지 못했습니다. 다시 시도하세요." }
    }
    public func checkStale() {
        guard let version else { return }
        do { isStale = try environment.reports.isStale(versionId: version.id) }
        catch { errorMessage = "원본 변경 여부를 확인하지 못했습니다. 다시 불러오세요." }
    }

    /// 수집이 새 기록을 가져왔을 때 화면의 버전만 다시 검사한다.
    /// 본문·버전·대기 초안은 건드리지 않고, 생성 중이면 끝난 뒤로 미룬다.
    public func sourcesDidChange() {
        guard version != nil else { return }
        guard !isGenerating else { needsStaleRecheck = true; return }
        checkStale()
    }

    public func proposeEvaluation() {
        do {
            proposal = try environment.evaluationPeriods.propose(start: deriveEvaluationStart ? nil : evaluationStart, endInclusive: evaluationEnd)
            errorMessage = nil
        } catch { proposal = nil; errorMessage = "평가 기간을 제안하지 못했습니다. 첫 평가의 시작일과 종료일을 확인하세요." }
    }
    public func createEvaluation() {
        guard let proposal, !isGenerating, !hasChanges else { return }
        do {
            let (period, _) = try environment.evaluationPeriods.create(start: proposal.range.start, endInclusive: evaluationEnd)
            self.proposal = nil; evaluationPeriodId = period.id; loadSelection()
        } catch { errorMessage = "평가 기간을 저장하지 못했습니다. 날짜를 확인하고 다시 제안하세요." }
    }
    private func reloadLists() {
        do {
            submissionReports = try environment.repo.reports(family: .submission)
            performanceReports = try environment.repo.reports(family: .performance)
            evaluationPeriods = try environment.repo.evaluationPeriods()
            errorMessage = nil
        } catch { errorMessage = "리포트 목록을 불러오지 못했습니다. 다시 불러오세요." }
    }
    private func showReport(_ selected: Report, versionId: String? = nil) throws {
        let rows = try environment.repo.reportVersions(reportId: selected.id)
        clearPreview(); family = selected.family; report = selected; versions = rows
        if selected.family == .submission { reportDate = selected.planRange?.start ?? reportDate }
        else {
            performanceDate = selected.range.start
            evaluationPeriodId = selected.evaluationPeriodId
            if selected.periodType != .yearly { periodType = selected.periodType }
        }
        let requested = versionId.flatMap { id in rows.first { $0.id == id } }
        if let selectedVersion = requested ?? rows.last(where: { $0.state != .superseded }) {
            try showVersion(selectedVersion)
        }
    }
    private func refreshVersion(_ saved: ReportVersion) throws {
        versions = try environment.repo.reportVersions(reportId: saved.reportId)
        try showVersion(saved)
    }
    private func showVersion(_ selected: ReportVersion) throws {
        isRevisingConfirmed = false
        let rows = try environment.repo.reportEvidence(versionId: selected.id)
        let snapshot = try environment.repo.sourceSnapshot(id: selected.sourceSnapshotId)
        let facts = try snapshot.map { try StableJSON.decode(ReportFacts.self, from: $0.frozenFactsJSON) }
        let stale = try environment.reports.isStale(versionId: selected.id)
        proposal = nil
        version = selected; content = selected.content; evidence = rows; sources = facts?.sources ?? []; isStale = stale
        readingContext = facts.map(ReportReadingContext.init(facts:)) ?? ReportReadingContext()
        usesOlderDraftRules = selected.generator == "deterministic" && facts.map {
            $0.family == .submission && SubmissionComposer.render(SubmissionComposer.compose($0)) != selected.content
        } ?? false
        submissionDraft = report?.family == .submission ? selected.structuredJSON.flatMap { try? StableJSON.decode(SubmissionDraft.self, from: $0) } : nil
        includedSubmissionIds = Set(submissionDraft?.groups.flatMap(\.items).map(\.itemId) ?? [])
        findings = results[selected.id]?.findings ?? []
        usedFallback = results[selected.id]?.usedFallback ?? false
        aiJobStatus = results[selected.id]?.aiJobStatus
        submissionReview = report?.family == .submission
            ? submissionDraft.flatMap { draft in facts.map { fact in submissionReview(draft: draft, facts: fact) } }
            : nil
    }
    /// 제출 전 점검: 초안·고정 사실·지난주 보고서 초안에서 결정적으로 계산한다.
    private func submissionReview(draft: SubmissionDraft, facts: ReportFacts) -> SubmissionReviewSummary {
        let items = draft.groups.flatMap(\.items)
        return SubmissionReviewSummary(
            itemsWithoutEvidenceTitles: items
                .filter { $0.category != .planned && $0.evidenceIds.isEmpty }
                .map(\.text),
            staleInProgressTaskTitles: facts.tasks
                .filter { $0.statusAtCutoff == .inProgress && $0.eventsInRange.isEmpty && $0.activitySourceIds.isEmpty }
                .map(\.title),
            overdueTaskTitles: facts.tasks
                .filter { task in
                    guard task.statusAtCutoff != .completed, task.statusAtCutoff != .cancelled,
                          let dueOn = task.dueOn else { return false }
                    return dueOn < facts.range.endExclusive
                }
                .map(\.title),
            confirmedPlanCount: items.filter { $0.category == .planned }.count,
            previousWeekDelta: previousWeekDelta(current: draft))
    }
    /// 지난주 제출용 주간보고 초안과 현재 초안의 완료/진행/예정 항목 수를 비교한다.
    /// 지난주 보고서가 없거나 최신 비대체 버전의 초안을 해독할 수 없으면 nil.
    private func previousWeekDelta(current: SubmissionDraft) -> SubmissionWeekDelta? {
        let prevWeekStart = submissionPeriods.previous.start
        guard let prevReport = try? environment.repo.report(family: .submission, periodType: .weekly,
                                                            periodKey: prevWeekStart.iso),
              let prevVersions = try? environment.repo.reportVersions(reportId: prevReport.id),
              let prevVersion = prevVersions.last(where: { $0.state != .superseded })
                  ?? prevVersions.max(by: { $0.version < $1.version }),
              let structured = prevVersion.structuredJSON,
              let prevDraft = try? StableJSON.decode(SubmissionDraft.self, from: structured) else { return nil }
        return SubmissionWeekDelta(
            completedCount: current.count(of: .completed),
            inProgressCount: current.count(of: .inProgress),
            plannedCount: current.count(of: .planned),
            previousCompletedCount: prevDraft.count(of: .completed),
            previousInProgressCount: prevDraft.count(of: .inProgress),
            previousPlannedCount: prevDraft.count(of: .planned))
    }
    private func clearPreview() {
        proposal = nil
        report = nil; versions = []; version = nil; content = ""; evidence = []; sources = []
        readingContext = ReportReadingContext()
        submissionDraft = nil; includedSubmissionIds = []; submissionReview = nil
        findings = []; usedFallback = false; aiJobStatus = nil; isStale = false; usesOlderDraftRules = false
        pendingRegeneration = nil; statusMessage = nil
    }
}

private extension SubmissionDraft {
    /// 초안 전체 그룹의 해당 분류 항목 수.
    func count(of category: SubmissionCategory) -> Int {
        groups.flatMap(\.items).filter { $0.category == category }.count
    }
}
