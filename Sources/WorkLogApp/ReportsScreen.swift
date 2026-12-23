#if os(macOS)
import SwiftUI
import AppKit
import WorkLogCore

@MainActor
struct WeeklyReportScreen: View {
    let model: ReportsModel
    let plan: PlanModel
    let quiz: QuizModel
    let calendar: WorkCalendar
    let onManageTemplates: () -> Void
    var onOpenOtherFamily: ((ReportFamily, WorkDate) -> Void)? = nil

    var body: some View {
        ReportWorkspace(model: model, family: .submission, plan: plan, quiz: quiz,
                        calendar: calendar, onManageTemplates: onManageTemplates,
                        onOpenOtherFamily: onOpenOtherFamily)
    }
}

@MainActor
struct PerformanceReportScreen: View {
    let model: ReportsModel
    let calendar: WorkCalendar
    let onManageTemplates: () -> Void
    var onOpenOtherFamily: ((ReportFamily, WorkDate) -> Void)? = nil

    var body: some View {
        ReportWorkspace(model: model, family: .performance, plan: nil, quiz: nil,
                        calendar: calendar, onManageTemplates: onManageTemplates,
                        onOpenOtherFamily: onOpenOtherFamily)
    }
}

/// Existing routing remains usable until the separate sidebar destinations are connected.
@MainActor
struct ReportsScreen: View {
    @Bindable var model: ReportsModel
    let plan: PlanModel
    let quiz: QuizModel
    let calendar: WorkCalendar
    var onManageTemplates: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 0) {
            Picker("보고서 목적", selection: $model.family) {
                Text("주간보고 · 팀 제출용").tag(ReportFamily.submission)
                Text("성과자료 · 성과평가용").tag(ReportFamily.performance)
            }
            .pickerStyle(.segmented)
            .disabled(model.isGenerating || model.hasChanges)
            .padding(WorkLogTheme.contentInset)
            ReportWorkspace(model: model, family: model.family, plan: plan, quiz: quiz,
                            calendar: calendar, onManageTemplates: onManageTemplates,
                            onOpenOtherFamily: nil)
                .id(model.family)
        }
    }
}

@MainActor
private struct ReportWorkspace: View {
    @Bindable var model: ReportsModel
    let family: ReportFamily
    let plan: PlanModel?
    let quiz: QuizModel?
    let calendar: WorkCalendar
    let onManageTemplates: (() -> Void)?
    let onOpenOtherFamily: ((ReportFamily, WorkDate) -> Void)?
    @State private var evidenceExpanded = false
    @State private var comparisonExpanded = false
    @State private var copyFailed = false
    @State private var retryAction: RetryAction = .load
    @State private var isPreparingScreen = false
    @State private var planExpanded = false
    @State private var quizExpanded = false
    @State private var writingOptionsExpanded = false
    @State private var inclusionExpanded = false
    @State private var reviewChecklistExpanded = false
    @State private var previewMode: DocumentDisplayMode = .preview
    @State private var isEditing = false
    @FocusState private var editorFocused: Bool
    @FocusState private var generateFocused: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    private enum RetryAction { case load, generate, save, confirm, apply, propose, createEvaluation }
    private var isWeekly: Bool { family == .submission }
    private var title: String { isWeekly ? "주간보고" : "성과자료" }
    private var selectionLocked: Bool { model.isGenerating || model.hasChanges }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 12) {
                    ScreenHeader(title: title, purpose: isWeekly ? "팀 제출용" : "성과평가용 상세 기록")
                    if model.family == family {
                        if isWeekly { submissionControls } else { performanceControls }
                        if let version = model.version {
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 12) {
                                    versionControls(version)
                                    Spacer(minLength: 8)
                                    reportActions
                                    topGenerationButton
                                }
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack(spacing: 12) { versionControls(version) }
                                    ViewThatFits(in: .horizontal) {
                                        HStack(spacing: 8) { reportActions; topGenerationButton }
                                        VStack(alignment: .leading, spacing: 8) { reportActions; topGenerationButton }
                                    }
                                }
                            }
                            if let hint = model.nextActionHint {
                                Text(hint)
                                    .font(.caption)
                                    .foregroundStyle(WorkLogTheme.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .accessibilityIdentifier("reports-next-action-hint")
                            }
                        }
                    }
                }
                .padding(.horizontal, WorkLogTheme.contentInset)
                .padding(.vertical, 12)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if model.family != family {
                            familyTransitionNotice
                        } else {
                            if let pending = model.pendingRegeneration { regenerationNotice(pending) }
                            if let error = model.errorMessage {
                                RecoveryNotice(failed: error, preserved: "기록과 저장한 보고서 버전은 그대로 보존됩니다.",
                                               retryTitle: retryTitle, retry: { retry() })
                                    .disabled(model.isGenerating)
                            }
                            if model.isGenerating {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small).accessibilityHidden(true)
                                    Text("보고서 초안 생성 중…").font(.callout)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            // Unconfirmed plans and remaining questions stay visible (collapsed) before the body.
                            weeklySupport
                            reportBody(editorHeight: min(600, max(240, geometry.size.height - 252)))
                            if let version = model.version {
                                reviewDetails(version)
                                evidenceDetails
                            }
                            Divider()
                            generationControls
                            templateControls
                            Text("단축키 · ⌘[ / ⌘] 기간 이동 · ⌘E 편집 · ⌘S 저장 · ⇧⌘C 복사 · ⇧⌘R 새 초안")
                                .font(.caption)
                                .foregroundStyle(WorkLogTheme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityLabel("단축키: 기간 이동 Command 여는 대괄호 또는 닫는 대괄호, 편집 Command E, 저장 Command S, 복사 Shift Command C, 새 초안 Shift Command R")
                        }
                    }
                    .frame(maxWidth: 1120, alignment: .leading)
                    .padding(WorkLogTheme.contentInset)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .navigationTitle(title)
        .worklogFocusContent { focusContent() }
        .background(WorkLogKeyHandler { event in
            handleKey(event)
        })
        .task { await prepareScreen() }
        .onChange(of: model.hasChanges) { _, changed in
            if !changed && model.family != family && !model.isGenerating {
                Task { await prepareScreen() }
            }
        }
        .onChange(of: model.isGenerating) { _, generating in
            if !generating && model.family != family { Task { await prepareScreen() } }
        }
        .onChange(of: model.performanceDate) { _, _ in if !isWeekly { loadSelection() } }
        .onChange(of: model.periodType) { _, _ in if !isWeekly { loadSelection() } }
        .onChange(of: model.evaluationPeriodId) { _, _ in if !isWeekly { loadSelection() } }
        .onChange(of: model.reportDate) { _, _ in if isWeekly { quiz?.reset() } }
        .onChange(of: model.version?.id) { _, _ in
            copyFailed = false
            // New drafts open as documents; saving an edited version keeps the editor open.
            if model.version?.state == .draft { isEditing = false }
        }
        .onChange(of: model.report?.id) { _, _ in
            isEditing = false
            previewMode = .preview
        }
        .onChange(of: model.canEdit) { _, canEdit in
            if !canEdit && !model.isGenerating { isEditing = false }
        }
        .onChange(of: isEditing) { _, editing in editorFocused = editing }
        .onChange(of: model.pendingRegeneration?.id) { _, _ in comparisonExpanded = false }
        .onChange(of: plan?.items) { _, _ in
            // Switching weeks also replaces the items; prepareScreen refreshes that week itself.
            if isWeekly, !isPreparingScreen { Task { await model.refreshUntouchedDraft() } } else { model.checkStale() }
        }
        .onChange(of: quiz?.recorded) { _, _ in model.checkStale() }
    }

    private func focusContent() {
        if model.canCreateRevision { model.beginConfirmedRevision() }
        if model.canEdit, model.version != nil {
            isEditing = true
            editorFocused = true
        }
        else { generateFocused = true }
    }

    /// Explicit chords only; ordinary typing stays with the first responder.
    private func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if event.keyCode == 14, modifiers == .command {
            if !event.isARepeat { focusContent() }
            return true
        }
        // ⌘[ / ⌘] move to the previous / next week or performance period.
        if [33, 30].contains(event.keyCode), modifiers == .command {
            guard !selectionLocked, !isPreparingScreen, model.family == family else { return false }
            if !event.isARepeat {
                if isWeekly {
                    model.moveSubmissionWeek(by: event.keyCode == 33 ? -1 : 1)
                    Task { await prepareScreen() }
                } else {
                    model.movePerformancePeriod(by: event.keyCode == 33 ? -1 : 1)
                }
            }
            return true
        }
        // ⇧⌘R creates a new draft version.
        if event.keyCode == 15, modifiers == [.command, .shift] {
            guard !selectionLocked, model.pendingRegeneration == nil, model.family == family else { return false }
            if !event.isARepeat { generate() }
            return true
        }
        return false
    }

    @ViewBuilder private var weeklySupport: some View {
        if isWeekly, let plan, let quiz {
            Divider()
            if let review = model.submissionReview {
                submissionReviewSection(review, plan: plan)
            }
            SectionDisclosure(title: "이번 주 계획 검토",
                              summary: "확정 \(plan.confirmed.count) · 후보 \(plan.candidates.count)",
                              isExpanded: $planExpanded) {
                PlanScreen(model: plan, calendar: calendar, embedded: true)
                    .padding(.top, 12)
            }
            .accessibilityIdentifier("reports-plan-disclosure")
            SectionDisclosure(title: "성과 보충 질문",
                              summary: quiz.remainingCount > 0 ? "선택 사항 · \(quiz.remainingCount)개 남음" : "선택 사항",
                              isExpanded: $quizExpanded) {
                QuizCard(model: quiz, reportDate: model.reportDate, calendar: calendar, onOpenSettings: onManageTemplates)
                    .padding(.top, 12)
            }
            .accessibilityIdentifier("reports-quiz-disclosure")
        }
    }

    private func submissionReviewSection(_ review: SubmissionReviewSummary, plan: PlanModel) -> some View {
        let planUnconfirmed = plan.confirmed.isEmpty && !plan.candidates.isEmpty
        let summary: String
        if review.hasIssues && planUnconfirmed {
            summary = "확인 필요 \(review.issueCount)건 · 계획 미확정"
        } else if review.hasIssues {
            summary = "확인 필요 \(review.issueCount)건"
        } else if planUnconfirmed {
            summary = "계획 미확정"
        } else {
            summary = "누락 항목 없음"
        }
        return SectionDisclosure(title: "제출 전 점검", summary: summary,
                                 isExpanded: $reviewChecklistExpanded) {
            VStack(alignment: .leading, spacing: 10) {
                if let delta = review.previousWeekDelta {
                    Text("지난주 대비 · 완료 \(delta.completedCount) (\(formatDelta(delta.completedDelta))) · 진행 \(delta.inProgressCount) (\(formatDelta(delta.inProgressDelta))) · 예정 \(delta.plannedCount) (\(formatDelta(delta.plannedDelta)))")
                        .font(.callout).monospacedDigit().foregroundStyle(WorkLogTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                reviewIssueGroup(title: "근거(진행 기록) 없는 실적 항목", items: review.itemsWithoutEvidenceTitles)
                reviewIssueGroup(title: "상태 변화·기록 없이 진행 중", items: review.staleInProgressTaskTitles)
                reviewIssueGroup(title: "마감 지난 미완료 업무", items: review.overdueTaskTitles)
                if planUnconfirmed {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            unconfirmedPlanNotice(plan)
                            Spacer(minLength: 8)
                            expandPlanButton
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            unconfirmedPlanNotice(plan)
                            expandPlanButton
                        }
                    }
                }
                if !review.hasIssues && !planUnconfirmed {
                    Text("근거 누락, 방치된 진행 업무, 마감 초과 업무가 없습니다.")
                        .font(.callout).foregroundStyle(WorkLogTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityIdentifier("reports-submission-review-disclosure")
    }

    private func reviewIssueGroup(title: String, items: [String]) -> some View {
        Group {
            if !items.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(title) (\(items.count))").font(.callout.weight(.medium))
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        Text("• \(item)").font(.callout).foregroundStyle(WorkLogTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel(item)
                    }
                }
            }
        }
    }

    private func unconfirmedPlanNotice(_ plan: PlanModel) -> some View {
        Text("이번 주 확정 계획이 없습니다. 후보 \(plan.candidates.count)개를 검토해 확정할 수 있습니다.")
            .font(.callout).foregroundStyle(WorkLogTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var expandPlanButton: some View {
        Button("이번 주 계획 펼치기") { planExpanded = true }
            .buttonStyle(.bordered)
    }

    private func formatDelta(_ value: Int) -> String {
        if value > 0 { return "+\(value)" }
        if value < 0 { return "−\(-value)" }
        return "±0"
    }

    private var submissionControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { submissionSelection }
                VStack(alignment: .leading, spacing: 8) { submissionSelection }
            }
            // Keep the saved-report range on its own row so dates never truncate at 960pt.
            reportHistory
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { submissionRanges }
                VStack(alignment: .leading, spacing: 4) { submissionRanges }
            }
        }
    }
    @ViewBuilder private var submissionSelection: some View {
        HStack(spacing: 8) {
            Button { moveSubmissionWeek(by: -1) } label: {
                Label("이전 주", systemImage: "chevron.left")
            }
            .labelStyle(.iconOnly)
            .accessibilityLabel("이전 주")
            .worklogHelp("이전 주의 주간보고 보기", keys: "⌘[")
            .disabled(selectionLocked || isPreparingScreen)
            WorkDatePicker(title: "보고 주", value: Binding(
                get: { model.reportDate }, set: { date in
                    let week = Periods(calendar: calendar).weekStart(containing: date)
                    guard week != model.submissionPeriods.plan.start else { return }
                    model.reportDate = week
                    Task { await prepareScreen() }
                }), calendar: calendar)
                .disabled(selectionLocked || isPreparingScreen)
            Button { moveSubmissionWeek(by: 1) } label: {
                Label("다음 주", systemImage: "chevron.right")
            }
            .labelStyle(.iconOnly)
            .accessibilityLabel("다음 주")
            .worklogHelp("다음 주의 주간보고 보기", keys: "⌘]")
            .disabled(selectionLocked || isPreparingScreen)
            Button("이번 주") { selectCurrentSubmissionWeek() }
                .disabled(selectionLocked || isPreparingScreen || model.isCurrentSubmissionWeek)
                .worklogHelp("이번 주 주간보고로 돌아가기")
        }
        if onOpenOtherFamily != nil {
            Button("성과자료 보기") { openOtherFamily(.performance, model.submissionPeriods.previous.start) }
                .disabled(selectionLocked || isPreparingScreen)
                .worklogHelp("지난주 실적 기간의 성과자료 보기 · 주간보고와 별도 리포트입니다")
        }
    }
    private func moveSubmissionWeek(by weeks: Int) {
        model.moveSubmissionWeek(by: weeks)
        Task { await prepareScreen() }
    }
    private func selectCurrentSubmissionWeek() {
        model.selectCurrentSubmissionWeek()
        Task { await prepareScreen() }
    }
    private func openOtherFamily(_ other: ReportFamily, _ date: WorkDate) {
        guard let onOpenOtherFamily, !selectionLocked else { return }
        onOpenOtherFamily(other, date)
    }
    @ViewBuilder private var submissionRanges: some View {
        Text("실적 \(KoreanDateLabel.range(model.submissionPeriods.previous, calendar: calendar, includeYear: true))")
            .font(.caption).foregroundStyle(WorkLogTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
            .help("지난주 실제 활동과 일요일 종료 상태")
        Text("계획 \(KoreanDateLabel.range(model.submissionPeriods.plan, calendar: calendar, includeYear: true))")
            .font(.caption).foregroundStyle(WorkLogTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
            .help("사용자가 확정한 이번 주 계획 · 착수나 완료와 별개")
    }

    private var templateControls: some View {
        SectionDisclosure(title: "양식·작성 옵션", summary: model.templateLabel ?? "활성 양식 없음",
                          isExpanded: $writingOptionsExpanded) {
            VStack(alignment: .leading, spacing: 10) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { templateActions }
                    VStack(alignment: .leading, spacing: 8) { templateActions }
                }
                Toggle("AI로 다시 쓰기", isOn: $model.useAI)
                    .disabled(!model.isAIAvailable || model.isGenerating)
                    .worklogHelp("다음 초안을 AI로 다시 작성")
                if !model.isAIAvailable {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            Text("AI에 연결되어 있지 않습니다 · 기록 기반 초안을 사용합니다.")
                                .font(.callout).foregroundStyle(WorkLogTheme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                            if let onManageTemplates {
                                Button("설정에서 연결", action: onManageTemplates)
                                    .worklogHelp("설정에서 AI 연결 구성하기")
                            }
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            Text("AI에 연결되어 있지 않습니다 · 기록 기반 초안을 사용합니다.")
                                .font(.callout).foregroundStyle(WorkLogTheme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                            if let onManageTemplates {
                                Button("설정에서 연결", action: onManageTemplates)
                                    .worklogHelp("설정에서 AI 연결 구성하기")
                            }
                        }
                    }
                }
                if let version = model.version {
                    Text("작성: \(version.generator == "deterministic" ? "기록 기반" : "AI 초안")" + (version.aiModel.map { " · \($0)" } ?? ""))
                        .font(.caption).foregroundStyle(WorkLogTheme.muted)
                }
                if let status = model.aiJobStatus { Text("AI 상태: \(aiJobStatusTitle(status))").font(.caption) }
            }.padding(.top, 8)
        }
        .accessibilityIdentifier("reports-writing-options-disclosure")
    }

    @ViewBuilder private var templateActions: some View {
        Text("양식: \(model.templateLabel ?? "활성 양식 없음")").font(.callout)
        if let onManageTemplates {
            Button("양식 관리", action: onManageTemplates).worklogHelp("보고서 양식과 프롬프트 관리")
        } else {
            Text("양식 관리: 설정 → 작업별 스킬·프롬프트").font(.callout).foregroundStyle(WorkLogTheme.muted)
        }
    }

    private func reportBody(editorHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.version != nil {
                if model.hasChanges {
                    Label("저장하지 않은 변경 · 저장 후 확정할 수 있습니다", systemImage: "pencil.circle")
                        .font(.callout).foregroundStyle(WorkLogTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // Copy and confirm feedback sits above the body so it stays visible without scrolling.
                if let status = model.statusMessage {
                    Label(status, systemImage: "checkmark.circle").font(.callout)
                        .fixedSize(horizontal: false, vertical: true).accessibilityLabel(status)
                }
                if copyFailed {
                    RecoveryNotice(failed: "보고서를 복사하지 못했습니다.", preserved: "현재 본문과 확정 상태는 그대로입니다.",
                                   retryTitle: "다시 복사", retry: { copyReport() })
                }
                if model.canEdit && isEditing {
                    TextEditor(text: $model.content)
                        .focused($editorFocused)
                        .font(.system(size: 14))
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .frame(height: editorHeight)
                        .background(Color(nsColor: .textBackgroundColor))
                        .overlay(RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(WorkLogTheme.outlineColor(for: contrast),
                                          lineWidth: WorkLogTheme.outlineWidth(for: contrast))
                            .allowsHitTesting(false))
                        .accessibilityLabel("\(title) 본문 편집")
                        .accessibilityHint("문장을 수정한 뒤 Command S로 저장하세요.")
                        .accessibilityIdentifier("reports-body-editor")
                } else {
                    reportPreview
                        .padding(.vertical, 8)
                }
                if let reason = model.readOnlyReason {
                    Label(reason, systemImage: "lock").font(.callout).foregroundStyle(WorkLogTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if model.isStale { staleBanner }
            } else if !model.isGenerating && model.errorMessage == nil {
                VStack(alignment: .leading, spacing: 8) {
                    Text("이 기간에 저장한 보고서가 없습니다.").font(.body.weight(.medium))
                    Text(isWeekly ? "지난주 기록과 이번 주 확정 계획으로 초안을 준비합니다." : "기간을 선택하고 아래에서 초안을 만드세요.")
                        .font(.callout).foregroundStyle(WorkLogTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("초안 만들기") { generate() }
                        .buttonStyle(.borderedProminent)
                        .disabled(selectionLocked || model.pendingRegeneration != nil)
                        .worklogHelp("기록과 확정 계획으로 새 버전 만들기", keys: "⇧⌘R")
                        .padding(.top, 4)
                }.padding(.vertical, 24)
            }
        }
    }

    /// A clear inline banner with a direct action so stale reports can be refreshed in one click.
    private var staleBanner: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                staleBannerLabel
                Spacer(minLength: 8)
                staleBannerAction
            }
            VStack(alignment: .leading, spacing: 8) {
                staleBannerLabel
                staleBannerAction
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WorkLogTheme.accentSoft, in: RoundedRectangle(cornerRadius: 10))
    }
    private var staleBannerLabel: some View {
        Label("원본 변경됨 · 새 초안에서 최신 기록·계획을 반영할 수 있습니다.", systemImage: "arrow.clockwise")
            .font(.callout).foregroundStyle(WorkLogTheme.text)
            .fixedSize(horizontal: false, vertical: true)
    }
    private var staleBannerAction: some View {
        Button("새 초안 만들기") { generate() }
            .disabled(selectionLocked || model.pendingRegeneration != nil)
            .worklogHelp("최신 기록·계획으로 새 버전 만들기 · 현재 본문은 유지", keys: "⇧⌘R")
    }

    @ViewBuilder private var reportPreview: some View {
        if model.content.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("본문이 비어 있습니다.")
                    .font(.system(size: 14)).foregroundStyle(WorkLogTheme.muted)
                if model.canEdit {
                    Text("편집(⌘E)으로 내용을 추가하거나 아래에서 새 초안을 만들 수 있습니다.")
                        .font(.callout).foregroundStyle(WorkLogTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if isWeekly {
            VStack(alignment: .leading, spacing: 12) {
                if previewMode == .preview {
                    SubmissionReportRichView(text: model.content)
                } else {
                    Text(model.content)
                        .font(.system(size: 14, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("주간보고 복사 원문")
                        .accessibilityIdentifier("weekly-report-plain-text")
                }
                DocumentModeToggle(mode: $previewMode,
                                   accessibilityIdentifier: "weekly-report-display-mode",
                                   help: "미리보기는 주간보고 서식을 표시하고, 텍스트는 클립보드에 복사되는 원문을 표시합니다.")
            }
        } else {
            MarkdownDocumentView(markdown: model.content, accessibilityIdentifier: "performance-report-body",
                                 context: model.readingContext, calendar: calendar)
                .id(model.version?.id)
        }
    }

    @ViewBuilder private func versionControls(_ version: ReportVersion) -> some View {
        HStack(spacing: 8) {
            Picker("버전", selection: Binding(get: { version.id }, set: {
                isEditing = false
                model.selectVersion($0)
            })) {
                ForEach(model.versions) { row in Text("v\(row.version) · \(stateTitle(row.state))").tag(row.id) }
            }
            .frame(minWidth: 150, idealWidth: 180, maxWidth: 240)
            .disabled(selectionLocked)
            .accessibilityLabel("보고서 버전")
            .worklogHelp("저장한 버전 선택 · 이전 버전과 확정본은 보존됩니다")
            versionBadge(version.state)
        }
    }

    private func versionBadge(_ state: ReportVersionState) -> StatusBadge {
        switch state {
        case .draft:
            return StatusBadge(label: "초안", systemImage: "doc.text", tone: .info)
        case .edited:
            return StatusBadge(label: "수정본", systemImage: "pencil.circle", tone: .warning)
        case .confirmed:
            return StatusBadge(label: "확정본", systemImage: "checkmark.seal", tone: .success)
        case .superseded:
            return StatusBadge(label: "이전 버전", systemImage: "clock.arrow.circlepath", tone: .neutral)
        }
    }

    private var reportActions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { copyAndEditActions; saveActions }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) { copyAndEditActions }
                HStack(spacing: 8) { saveActions }
            }
        }
    }

    @ViewBuilder private var copyAndEditActions: some View {
        Button("본문 복사") { copyReport() }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .buttonStyle(.borderedProminent).worklogHelp("현재 본문 복사 · 제출 상태는 바뀌지 않습니다", keys: "⇧⌘C")
            .disabled(model.content.isEmpty)
        Button(model.canCreateRevision ? "이 본문으로 새 수정본 만들기 ⌘E" : "편집 ⌘E", action: focusContent)
            .focusable().worklogKeyboardActivation(focusContent).disabled(!model.canEdit && !model.canCreateRevision)
            .accessibilityIdentifier("reports-edit")
        if isEditing && model.canEdit {
            Button("미리보기") {
                guard !worklogHasMarkedText else { return }
                editorFocused = false
                isEditing = false
            }
            .accessibilityIdentifier("reports-preview")
            .worklogHelp("현재 본문을 서식 있는 문서로 보기 · 저장하지 않은 변경은 유지됩니다")
        }
    }

    @ViewBuilder private var saveActions: some View {
        Button("저장") {
            guard !worklogHasMarkedText else { return }
            retryAction = .save; model.saveEdits()
        }
            .keyboardShortcut("s", modifiers: .command).disabled(!model.canEdit || !model.hasChanges)
            .worklogHelp("본문 변경 저장", keys: "⌘S")
        Button("되돌리기") { model.discardEdits() }.disabled(!model.hasChanges)
            .worklogHelp("마지막 저장 본문으로 되돌리기")
        Button("보고서 확정") { retryAction = .confirm; model.confirm() }
            .disabled(!model.canEdit || model.hasChanges || model.version?.state == .confirmed)
            .worklogHelp("현재 버전을 확정본으로 보존합니다. 이후 수정은 새 버전으로 남습니다")
    }

    private var generationControls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { generationActions }
            VStack(alignment: .leading, spacing: 8) { generationActions }
        }
    }
    @ViewBuilder private var generationActions: some View {
        Button(model.version == nil ? "초안 만들기" : model.regenerateTitle) { generate() }
            .focusable().focused($generateFocused)
            .worklogKeyboardActivation { generate() }
            .disabled(selectionLocked || model.pendingRegeneration != nil)
            .worklogHelp("기록과 확정 계획으로 새 버전 만들기 · 저장한 수정본과 확정본 보존", keys: "⇧⌘R")
        Button("다시 불러오기") { loadSelection() }.disabled(selectionLocked)
            .worklogHelp("선택한 기간의 보고서와 원본 변경 여부 확인")
    }
    /// Compact generation action kept in the top bar so it stays visible above the fold.
    private var topGenerationButton: some View {
        Button(model.version == nil ? "초안 만들기" : model.regenerateTitle) { generate() }
            .disabled(selectionLocked || isPreparingScreen || model.pendingRegeneration != nil)
            .worklogHelp("기록과 확정 계획으로 새 버전 만들기 · 저장한 수정본과 확정본 보존", keys: "⇧⌘R")
    }

    private func regenerationNotice(_ pending: ReportVersion) -> some View {
        let diff = model.pendingDiff
        let added = diff.filter { $0.kind == .added }.count
        let removed = diff.filter { $0.kind == .removed }.count
        return VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    StatusBadge(label: "새 초안 v\(pending.version)이 준비됨", systemImage: "doc.badge.plus", tone: .info)
                    diffSummaryText(added: added, removed: removed).fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    StatusBadge(label: "새 초안 v\(pending.version)이 준비됨", systemImage: "doc.badge.plus", tone: .info)
                    diffSummaryText(added: added, removed: removed).fixedSize(horizontal: false, vertical: true)
                }
            }
            Text("현재 본문은 유지됩니다. 닫아도 새 초안은 버전 목록에 남습니다.").font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { pendingActions }
                VStack(alignment: .leading, spacing: 8) { pendingActions }
            }
            if model.hasChanges {
                Text("새 초안을 적용하려면 현재 편집 내용을 먼저 저장하거나 되돌리세요.").font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if comparisonExpanded { ReportDiffView(pendingDiff: diff) }
        }.frame(maxWidth: .infinity, alignment: .leading).worklogCard()
    }

    private func diffSummaryText(added: Int, removed: Int) -> some View {
        Text(added == 0 && removed == 0 ? "본문 내용 변경 없음" : "추가 +\(added)줄 · 삭제 −\(removed)줄")
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(WorkLogTheme.muted)
    }
    @ViewBuilder private var pendingActions: some View {
        Button(comparisonExpanded ? "비교 접기" : "변경 비교") { comparisonExpanded.toggle() }
            .worklogHelp("현재 본문과 새 초안의 추가·삭제 줄 비교")
        Button("새 초안 적용") { retryAction = .apply; model.applyPendingRegeneration() }
            .disabled(selectionLocked).worklogHelp("새 초안을 편집 대상으로 열기 · 이전 버전은 보존")
        Button("닫기") { model.dismissPendingRegeneration() }
            .worklogHelp("현재 본문 유지 · 새 초안은 이력에 보존")
    }

    @ViewBuilder private func reviewDetails(_ version: ReportVersion) -> some View {
        if model.usedFallback { InlineNotice(message: "AI 초안 대신 기록 기반 대체 초안을 사용했습니다.") }
        ForEach(Array(model.findings.enumerated()), id: \.offset) { _, finding in
            InlineNotice(message: "검증 \(finding.severity == .error ? "오류" : "경고"): \(finding.message)")
        }
        ForEach(Array(version.warnings.enumerated()), id: \.offset) { _, warning in InlineNotice(message: warning) }
        if isWeekly, let draft = model.submissionDraft {
            ForEach(Array(draft.reviewNotes.enumerated()), id: \.offset) { _, note in InlineNotice(message: note) }
            if model.canEdit && version.state == .draft {
                SectionDisclosure(title: "보고 항목 포함·제외",
                                  summary: "포함 \(model.includedSubmissionIds.count)개 · 전체 \(draft.groups.reduce(0) { $0 + $1.items.count })개",
                                  isExpanded: $inclusionExpanded) {
                    ForEach(Array(draft.groups.enumerated()), id: \.offset) { _, group in
                        Text(group.heading).font(.headline)
                        ForEach(group.items, id: \.itemId) { item in
                            Toggle("\(item.category.koreanLabel): \(item.text)", isOn: Binding(
                                get: { model.includedSubmissionIds.contains(item.itemId) }, set: { included in
                                    if included { model.includedSubmissionIds.insert(item.itemId) }
                                    else { model.includedSubmissionIds.remove(item.itemId) }
                                })).toggleStyle(.checkbox)
                        }
                    }
                    Button("선택 항목을 본문에 반영") { model.applySubmissionSelection() }
                        .worklogHelp("선택 항목으로 본문 구성 · 변경 후 저장 필요")
                }
                .disabled(model.hasChanges)
                .accessibilityIdentifier("reports-inclusion-disclosure")
            }
        }
    }

    /// Several report lines can cite one record; list each source once.
    private var evidenceIDs: [String] {
        var seen = Set<String>()
        return model.evidence.map(\.sourceId).filter { seen.insert($0).inserted }
    }

    private var evidenceDetails: some View {
        SectionDisclosure(title: "상세 성과 근거", summary: "근거 \(evidenceIDs.count)개", isExpanded: $evidenceExpanded) {
            if evidenceIDs.isEmpty {
                Text("이 버전에 연결된 근거가 없습니다.").foregroundStyle(WorkLogTheme.muted).fixedSize(horizontal: false, vertical: true)
            } else {
                ReportEvidenceList(ids: evidenceIDs, context: model.readingContext, calendar: calendar).padding(.top, 8)
            }
        }
    }

    @ViewBuilder private var reportHistory: some View {
        if !model.visibleReports.isEmpty {
            Picker("저장한 보고서", selection: Binding(get: { model.report?.id ?? "" }, set: { id in
                model.selectReport(id)
                if isWeekly { syncPlan() }
            })) {
                Text("보고서 선택").tag("")
                ForEach(model.visibleReports) { report in
                    Text("\(periodTitle(report.periodType)) · \(KoreanDateLabel.range(report.range, calendar: calendar))").tag(report.id)
                }
            }
            .frame(minWidth: 240, idealWidth: 300, maxWidth: 380)
            .disabled(selectionLocked)
            .worklogHelp("이전 기간의 보고서 선택")
            .accessibilityLabel("저장한 보고서 선택")
        }
    }

    private var performanceControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { performanceSelection }
                VStack(alignment: .leading, spacing: 8) { performanceSelection }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    reportHistory
                    evaluationDisclosure
                }
                VStack(alignment: .leading, spacing: 8) {
                    reportHistory
                    evaluationDisclosure
                }
            }
            if let report = model.report { ReportRangeLabel(title: "집계 기간", range: report.range, calendar: calendar) }
        }
    }
    @ViewBuilder private var performanceSelection: some View {
        Picker("기간 유형", selection: Binding(get: {
            model.evaluationPeriodId == nil ? model.periodType : .yearly
        }, set: { type in
            if type == .yearly { model.evaluationPeriodId = model.evaluationPeriods.first?.id }
            else { model.evaluationPeriodId = nil; model.periodType = type }
        })) {
            ForEach([PeriodType.daily, .weekly, .monthly, .quarterly], id: \.self) { type in
                Text(periodTitle(type)).tag(type)
            }
            Text("평가 기간").tag(PeriodType.yearly).disabled(model.evaluationPeriods.isEmpty)
        }
        .frame(minWidth: 150, idealWidth: 170, maxWidth: 240)
        .disabled(selectionLocked)
        .worklogHelp("성과자료 기간 유형 선택")
        if model.evaluationPeriodId == nil {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { performanceStepButtons; performancePresetButtons }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) { performanceStepButtons }
                    HStack(spacing: 8) { performancePresetButtons }
                }
            }
        } else {
            Picker("평가 기간", selection: $model.evaluationPeriodId) {
                ForEach(model.evaluationPeriods) { period in
                    Text(KoreanDateLabel.range(period.range, calendar: calendar)).tag(Optional(period.id))
                }
            }
            .frame(minWidth: 200, idealWidth: 280, maxWidth: 380)
            .disabled(selectionLocked)
            .worklogHelp("저장한 평가 기간 선택")
        }
        if onOpenOtherFamily != nil {
            let targetDate = weeklyReportTargetDate()
            Button("주간보고 보기") { openOtherFamily(.submission, targetDate) }
                .disabled(selectionLocked || isPreparingScreen)
                .worklogHelp(weeklyReportHelp)
        }
    }
    @ViewBuilder private var performanceStepButtons: some View {
        Button { movePerformancePeriod(by: -1) } label: {
            Label("이전", systemImage: "chevron.left")
        }
        .labelStyle(.iconOnly)
        .accessibilityLabel("이전 기간")
        .worklogHelp("이전 \(periodTitle(model.periodType)) 기간 보기", keys: "⌘[")
        .disabled(selectionLocked || isPreparingScreen)
        WorkDatePicker(title: "기준일", value: $model.performanceDate, calendar: calendar)
            .fixedSize(horizontal: true, vertical: false)
            .disabled(selectionLocked || isPreparingScreen)
        Button { movePerformancePeriod(by: 1) } label: {
            Label("다음", systemImage: "chevron.right")
        }
        .labelStyle(.iconOnly)
        .accessibilityLabel("다음 기간")
        .worklogHelp("다음 \(periodTitle(model.periodType)) 기간 보기", keys: "⌘]")
        .disabled(selectionLocked || isPreparingScreen)
    }
    @ViewBuilder private var performancePresetButtons: some View {
        if model.periodType == .daily {
            let yesterday = calendar.adding(days: -1, to: model.today)
            Button("어제") { selectPerformanceYesterday() }
                .disabled(selectionLocked || isPreparingScreen || model.performanceDate == yesterday)
                .worklogHelp("어제 하루 성과자료 보기")
            Button("오늘") { selectPerformanceToday() }
                .disabled(selectionLocked || isPreparingScreen || model.performanceDate == model.today)
                .worklogHelp("오늘 하루 성과자료 보기")
        } else {
            let periods = Periods(calendar: calendar)
            let isCurrentPeriod = periods.periodKey(model.periodType, containing: model.performanceDate)
                == periods.periodKey(model.periodType, containing: model.today)
            Button("이번 기간") { selectPerformanceToday() }
                .disabled(selectionLocked || isPreparingScreen || isCurrentPeriod)
                .worklogHelp("오늘이 속한 \(periodTitle(model.periodType)) 기간 보기")
        }
    }
    /// 주간보고의 실적 기간은 보고 주의 직전 주다. 일간·주간은 선택 기간이 한 주 안에 들어가고,
    /// 월간 이상은 시작일이 속한 주만 연결되므로 안내도 그에 맞게 구분한다.
    private var weeklyReportHelp: String {
        let singleWeek = model.evaluationPeriodId == nil
            && (model.periodType == .daily || model.periodType == .weekly)
        return singleWeek
            ? "이 기간을 지난주 실적으로 다루는 주간보고 보기 · 성과자료와 별도 리포트입니다"
            : "이 기간 시작일이 속한 주의 주간보고 보기 · 성과자료와 별도 리포트입니다"
    }
    /// 주간보고의 실적 기간은 보고 주의 직전 주다. 선택한 기간을 실적으로 다루는 보고 주를 계산한다.
    private func weeklyReportTargetDate() -> WorkDate {
        let date: WorkDate
        if let evaluationId = model.evaluationPeriodId,
           let period = model.evaluationPeriods.first(where: { $0.id == evaluationId }) {
            date = period.range.start
        } else {
            date = model.report?.range.start ?? model.performanceDate
        }
        let weekStart = Periods(calendar: calendar).weekStart(containing: date)
        return calendar.adding(days: 7, to: weekStart)
    }
    private func movePerformancePeriod(by offset: Int) {
        model.movePerformancePeriod(by: offset)
        copyFailed = false
    }
    private func selectPerformanceToday() {
        model.selectPerformanceToday()
        copyFailed = false
    }
    private func selectPerformanceYesterday() {
        model.selectPerformanceYesterday()
        copyFailed = false
    }
    private var evaluationDisclosure: some View {
        Button("평가 기간 만들기") { evaluationPresented.toggle() }
            .disabled(selectionLocked)
            .worklogHelp("새 평가 기간을 제안하고 저장")
            .popover(isPresented: $evaluationPresented, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("새 평가 기간").font(.headline).accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button("닫기") { evaluationPresented = false }
                            .worklogHelp("새 평가 기간 입력 닫기")
                    }
                    evaluationForm
                }
                .padding(16)
                .frame(minWidth: 320, idealWidth: 420, maxWidth: 560)
            }
    }
    @State private var evaluationPresented = false
    private var evaluationForm: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("직전 확정 평가 기간 다음 날부터", isOn: $model.deriveEvaluationStart)
                .fixedSize(horizontal: false, vertical: true)
            if !model.deriveEvaluationStart { WorkDatePicker(title: "평가 시작일", value: $model.evaluationStart, calendar: calendar) }
            WorkDatePicker(title: "평가 종료일 (포함)", value: $model.evaluationEnd, calendar: calendar)
            Button("기간 제안 확인") { retryAction = .propose; model.proposeEvaluation() }
                .worklogHelp("입력한 기간의 유효성과 경계 확인")
            if let proposal = model.proposal {
                ReportRangeLabel(title: "제안 기간", range: proposal.range, calendar: calendar)
                ForEach(proposal.warnings, id: \.self) { InlineNotice(message: $0) }
                Button("이 기간 저장") {
                    retryAction = .createEvaluation
                    model.createEvaluation()
                    if model.errorMessage == nil { evaluationPresented = false }
                }
                .worklogHelp("제안한 평가 기간을 저장하고 성과자료에서 선택")
            }
            if let error = model.errorMessage {
                Label {
                    Text(error).foregroundStyle(WorkLogTheme.text)
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(contrast == .increased ? WorkLogTheme.text : StatusTone.warning.color)
                        .accessibilityHidden(true)
                }
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("평가 기간 오류: \(error)")
            }
        }.disabled(selectionLocked)
    }

    private var familyTransitionNotice: some View {
        VStack(alignment: .leading, spacing: 12) {
            StateView(kind: transitionKind, title: model.isGenerating ? "기존 보고서 생성 중…" : "기존 보고서의 편집을 마쳐 주세요",
                      detail: "다른 목적의 보고서를 편집·생성 중이면 그 작업을 먼저 마칩니다. 본문은 그대로 보존됩니다.")
            if model.hasChanges {
                Button("기존 보고서의 편집 내용 저장") { model.saveEdits() }
                    .worklogHelp("편집 중인 보고서를 저장한 뒤 선택한 목적의 화면 열기")
            }
            if let error = model.errorMessage {
                RecoveryNotice(failed: error, preserved: "편집 중인 기존 보고서 본문은 그대로입니다.",
                               retryTitle: "다시 저장", retry: { model.saveEdits() })
            }
        }
    }
    private var transitionKind: StateView.Kind {
        if model.isGenerating { return .loading }
        return .empty
    }
    private func prepareScreen() async {
        guard !isPreparingScreen, !model.isGenerating, !model.hasChanges else { return }
        isPreparingScreen = true
        defer { isPreparingScreen = false }
        model.family = family
        if isWeekly {
            syncPlan()
            retryAction = .load
            await model.ensureDraftForCurrentPeriod()
            // An exact-version request can select another week while preparing the screen.
            if let plan, plan.weekStart != model.reportDate { syncPlan() }
        } else { model.loadSelection() }
    }
    private func syncPlan() { plan?.selectWeek(model.reportDate); model.checkStale() }
    private func loadSelection() {
        retryAction = .load
        model.loadSelection()
        model.checkStale()
        copyFailed = false
    }
    private func generate() { retryAction = .generate; Task { await model.generate() } }
    private func copyReport() {
        guard model.version != nil, !model.content.isEmpty else { return }
        NSPasteboard.general.clearContents()
        copyFailed = !NSPasteboard.general.setString(model.content, forType: .string)
        if !copyFailed {
            if isWeekly {
                // Supplemental HTML must never replace the exact plain-text representation.
                _ = NSPasteboard.general.setString(SubmissionDocumentParser.html(model.content), forType: .html)
            }
            model.markCopied()
        }
    }
    private var retryTitle: String {
        switch retryAction {
        case .load: return "다시 불러오기"
        case .generate: return "다시 생성"
        case .save: return "다시 저장"
        case .confirm: return "다시 확정"
        case .apply: return "다시 적용"
        case .propose: return "다시 제안"
        case .createEvaluation: return "기간 다시 저장"
        }
    }
    private func retry() {
        switch retryAction {
        case .load:
            if isWeekly { Task { await model.ensureDraftForCurrentPeriod() } } else { loadSelection() }
        case .generate: generate()
        case .save: model.saveEdits()
        case .confirm: model.confirm()
        case .apply: if !selectionLocked { model.applyPendingRegeneration() }
        case .propose: model.proposeEvaluation()
        case .createEvaluation: model.createEvaluation()
        }
    }
    private func stateTitle(_ state: ReportVersionState) -> String {
        switch state { case .draft: return "초안"; case .edited: return "수정본"; case .confirmed: return "확정본"; case .superseded: return "이전 버전" }
    }
    private func aiJobStatusTitle(_ status: AIJobStatus) -> String {
        QuizModel.jobStatusLabel(status)
    }
    private func periodTitle(_ type: PeriodType) -> String {
        switch type { case .daily: return "일간"; case .weekly: return "주간"; case .monthly: return "월간"; case .quarterly: return "분기"; case .yearly: return "평가 기간" }
    }
}

struct ReportRangeLabel: View {
    let title: String
    let range: DateRange
    var calendar: WorkCalendar = WorkCalendar()
    var body: some View {
        let last = calendar.adding(days: -1, to: range.endExclusive)
        let formatted = last <= range.start
            ? KoreanDateLabel.monthDayWeekday(range.start, calendar: calendar, includeYear: true)
            : KoreanDateLabel.range(range, calendar: calendar, includeYear: true)
        Text("\(title): \(formatted)")
            .font(.callout).foregroundStyle(WorkLogTheme.muted).fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel("\(title) \(formatted)")
    }
}
#endif
