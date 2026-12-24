#if os(macOS)
import AppKit
import SwiftUI
import WorkLogCore

@MainActor struct DayScreen: View {
    private enum DayTaskFilter: String, CaseIterable {
        case all, inProgress, completedOnDay, overdue, held
    }

    @Environment(\.worklogContentAutofocus) private var contentAutofocus
    @Bindable var model: DayViewModel
    let calendar: WorkCalendar
    let onCapture: () -> Void
    let onMemo: (String) -> Void
    let onTask: (String) -> Void
    var onCaptureForDate: ((WorkDate) -> Void)? = nil
    var onAddTaskActivity: ((String, WorkDate) -> Void)? = nil
    var onOpenWeeklyReport: ((WorkDate) -> Void)? = nil
    var onOpenDailyPerformance: ((WorkDate) -> Void)? = nil
    var projectNames: [String: String] = [:]
    var detailDismissalRevision: Int = 0
    @SceneStorage("worklog.day.region") private var selectedRegion = "timeline"
    @State private var lastOpened: [String: String] = [:]
    @State private var showsSummary = false
    @State private var taskFilter: DayTaskFilter = .all
    @State private var timelineScrollID: String?
    @State private var taskScrollID: String?
    @State private var memoScrollID: String?
    @State private var githubScrollID: String?
    @State private var jiraScrollID: String?
    @State private var agentScrollID: String?
    @State private var selectedRows: [String: String] = [:]
    @FocusState private var focusedRegion: String?
    @Environment(\.colorSchemeContrast) private var contrast
    private let regions = ["timeline", "tasks", "memos", "github", "jira", "agent"]

    private var mutedText: Color {
        contrast == .increased ? WorkLogTheme.text : WorkLogTheme.muted
    }

    /// Formats instants with the screen's WorkCalendar time zone and Korean locale instead of
    /// the system time zone. Used for timeline and source-activity times.
    private func koreanTime(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened,
                                        locale: Locale(identifier: "ko_KR"),
                                        calendar: calendar.calendar,
                                        timeZone: calendar.timeZone))
    }

    /// Korean date + time, e.g. "2026년 10월 5일(월) 오전 9:12".
    private func koreanDateTime(_ date: Date) -> String {
        let day = KoreanDateLabel.monthDayWeekday(calendar.workDate(of: date), calendar: calendar,
                                                  includeYear: true)
        return "\(day) \(koreanTime(date))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            dateControls
            if let error = model.errorMessage {
                RecoveryNotice(failed: error, preserved: "기존 기록과 선택한 날짜는 그대로입니다.",
                    retry: { model.load() })
            }
            if model.isLoading { ProgressView("기록 불러오는 중…") }
            if let box = model.box {
                if box.isPast {
                    Label("당시 상태 · \(KoreanDateLabel.monthDayWeekday(box.date, calendar: calendar)) 종료 기준", systemImage: "clock.arrow.circlepath")
                        .font(.callout).foregroundStyle(mutedText)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if model.summary != nil || model.weekSummary != nil {
                    daySummaryStrip(box)
                }
                if let summary = model.aiSummary { aiSummaryDisclosure(summary) }
                    SegmentedFilterBar(title: "표시 영역", selection: $selectedRegion, items: [
                        SegmentedFilterItem(value: "timeline", label: "활동 기록", systemImage: "bolt",
                                            count: box.timeline.count,
                                            accessibilityIdentifier: "day.region.timeline", shortcutHint: "⌘⌥1"),
                        SegmentedFilterItem(value: "tasks", label: "업무 상태", systemImage: "checklist",
                                            count: box.tasks.count,
                                            accessibilityIdentifier: "day.region.tasks", shortcutHint: "⌘⌥2"),
                        SegmentedFilterItem(value: "memos", label: "메모", systemImage: "text.alignleft",
                                            count: box.memos.count,
                                            accessibilityIdentifier: "day.region.memos", shortcutHint: "⌘⌥3"),
                        SegmentedFilterItem(value: "github", label: "GitHub", systemImage: "arrow.triangle.branch",
                                            count: sourceActivities(in: box, source: .github).count,
                                            accessibilityIdentifier: "day.region.github", shortcutHint: "⌘⌥4"),
                        SegmentedFilterItem(value: "jira", label: "Jira", systemImage: "ticket",
                                            count: sourceActivities(in: box, source: .jira).count,
                                            accessibilityIdentifier: "day.region.jira", shortcutHint: "⌘⌥5"),
                        SegmentedFilterItem(value: "agent", label: "AI 세션", systemImage: "terminal",
                                            count: sourceActivities(in: box, source: .agent).count,
                                            accessibilityIdentifier: "day.region.agent", shortcutHint: "⌘⌥6")
                    ], reservesShortcutHintSpace: false)
                    .accessibilityIdentifier("day.region.filter")
                    .worklogHelp("활동 기록 ⌘⌥1 · 업무 상태 ⌘⌥2 · 메모 ⌘⌥3 · GitHub ⌘⌥4 · Jira ⌘⌥5 · AI 세션 ⌘⌥6 · 다음 영역 ⌃Tab")
                    switch selectedRegion {
                    case "tasks": taskColumn(box)
                    case "memos": memos(box)
                    case "github": sourceActivitiesColumn(box, source: .github)
                    case "jira": sourceActivitiesColumn(box, source: .jira)
                    case "agent": sourceActivitiesColumn(box, source: .agent)
                    default: timeline(box)
                    }
                    Text("⌘[·⌘] 날짜 이동 · ⌘T 오늘 · ⌃Tab 영역 전환 · ↑↓ 선택 · Return 열기")
                        .font(.callout).foregroundStyle(mutedText)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("단축키: Command 여는 대괄호 또는 닫는 대괄호 날짜 이동, Command T 오늘, Control Tab 영역 전환, 위아래 화살표 선택, Return 열기")
            } else if model.errorMessage == nil {
                StateView(kind: .empty, title: "날짜를 선택하세요", detail: "기록을 불러오면 활동·업무·메모와 GitHub·Jira·AI 세션 기록을 보여드립니다.")
            }
        }
        .padding(WorkLogTheme.contentInset)
        .background(WorkLogTheme.canvas)
        .background(WorkLogKeyHandler(handle: handleKey))
        .worklogFocusContent { focusSelectedRegion() }
        .onAppear {
            model.load()
            DispatchQueue.main.async {
                if contentAutofocus { focusSelectedRegion() }
            }
        }
        .onChange(of: selectedRegion) { _, _ in
            focusedRegion = nil
            DispatchQueue.main.async { focusSelectedRegion() }
        }
        .onChange(of: model.selectedDate) { _, _ in
            lastOpened = [:]; selectedRows = [:]
            showsSummary = false
            taskFilter = .all
            timelineScrollID = nil; taskScrollID = nil; memoScrollID = nil
            githubScrollID = nil; jiraScrollID = nil; agentScrollID = nil
            model.load()
            ensureSelection(in: selectedRegion)
        }
        .onChange(of: model.includeHeldAndCancelled) { _, _ in model.load() }
        .onChange(of: taskFilter) { _, _ in ensureSelection(in: "tasks") }
        .onChange(of: model.box) { _, _ in
            for region in regions { ensureSelection(in: region) }
        }
        .onChange(of: focusedRegion) { _, region in
            if let region { ensureSelection(in: region) }
        }
        .onChange(of: detailDismissalRevision) { _, _ in
            if let id = lastOpened[selectedRegion], rowIDs(in: selectedRegion).contains(id) {
                selectedRows[selectedRegion] = id
            }
            DispatchQueue.main.async { focusSelectedRegion() }
        }
    }

    private var dateControls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { dateNavigation; Spacer(minLength: 12); reportMenu; captureButton }
            VStack(alignment: .leading, spacing: 8) {
                dateNavigation
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { reportMenu; captureButton }
                    VStack(alignment: .leading, spacing: 8) { reportMenu; captureButton }
                }
            }
        }
    }

    private var captureTitle: String {
        if model.box?.isPast == true {
            return "\(KoreanDateLabel.monthDayWeekday(model.selectedDate, calendar: calendar)) 기록 추가"
        }
        return "기록 추가"
    }

    private func triggerCapture() {
        if let onCaptureForDate { onCaptureForDate(model.selectedDate) } else { onCapture() }
    }

    private var captureButton: some View {
        Button(action: triggerCapture) { Label(captureTitle, systemImage: "square.and.pencil") }
            .buttonStyle(.borderedProminent)
            .worklogHelp(model.box?.isPast == true
                ? "\(KoreanDateLabel.monthDayWeekday(model.selectedDate, calendar: calendar)) 날짜에 기록 추가"
                : "기록 추가", keys: "⌘N")
            .accessibilityLabel(captureTitle)
    }

    @ViewBuilder private var reportMenu: some View {
        if onOpenWeeklyReport != nil || onOpenDailyPerformance != nil {
            Menu {
                if let onOpenWeeklyReport {
                    Button("이 주의 주간보고 열기") { onOpenWeeklyReport(model.selectedDate) }
                }
                if let onOpenDailyPerformance {
                    Button("이날 성과자료 열기") { onOpenDailyPerformance(model.selectedDate) }
                }
            } label: {
                Label("보고서", systemImage: "doc.text")
            }
            .fixedSize()
            .worklogHelp("선택한 날짜의 주간보고·성과자료 열기")
            .accessibilityLabel("보고서")
        }
    }

    private var heldToggle: some View {
        Toggle("보류·취소 포함", isOn: $model.includeHeldAndCancelled)
            .toggleStyle(.switch).controlSize(.small).font(.callout)
            .worklogHelp("보류·취소 업무를 업무 상태 목록에 포함")
            .accessibilityHint("켜면 보류·취소 업무를 목록에 표시합니다")
    }

    private var dateNavigation: some View {
        HStack(spacing: 8) {
            Button("이전 날", systemImage: "chevron.left") { model.move(days: -1) }
                .labelStyle(.iconOnly).accessibilityLabel("이전 날").worklogHelp("이전 날", keys: "⌘[")
            WorkDatePicker(title: "업무일", value: $model.selectedDate, calendar: calendar, showsTitle: false)
            Button("다음 날", systemImage: "chevron.right") { model.move(days: 1) }
                .labelStyle(.iconOnly).accessibilityLabel("다음 날").worklogHelp("다음 날", keys: "⌘]")
            Button("오늘로") { model.showToday() }
                .disabled(model.box?.isToday == true)
                .worklogHelp("오늘로", keys: "⌘T")
        }
    }

    private func aiSummaryDisclosure(_ summary: ReportVersion) -> some View {
        SectionDisclosure(title: "하루 AI 정리",
                          summary: summary.state == .confirmed ? "확정" : "초안",
                          isExpanded: $showsSummary) {
            VStack(alignment: .leading, spacing: 8) {
                aiSummaryHeader(summary)
                Text(koreanDateTime(summary.createdAt))
                    .font(.callout)
                    .foregroundStyle(mutedText)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("AI 정리 생성 시각, \(koreanDateTime(summary.createdAt))")
                Text(summary.content)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func aiSummaryHeader(_ summary: ReportVersion) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                aiSummaryStateBadge(summary)
                if let onOpenDailyPerformance { openDailyPerformanceButton(onOpenDailyPerformance) }
            }
            VStack(alignment: .leading, spacing: 8) {
                aiSummaryStateBadge(summary)
                if let onOpenDailyPerformance { openDailyPerformanceButton(onOpenDailyPerformance) }
            }
        }
    }

    private func aiSummaryStateBadge(_ summary: ReportVersion) -> some View {
        StatusBadge(label: summary.state == .confirmed ? "확정" : "초안", systemImage: "doc.text", tone: .neutral)
    }

    private func openDailyPerformanceButton(_ action: @escaping (WorkDate) -> Void) -> some View {
        Button("성과자료에서 열기") { action(model.selectedDate) }
            .controlSize(.small)
            .worklogHelp("이날 일간 성과자료 편집 화면에서 열기")
    }

    /// Applies the selected summary chip to the task column without changing the loaded day box.
    private func filteredTasks(in box: DayBox) -> [DayTaskRow] {
        switch taskFilter {
        case .all: return box.tasks
        case .inProgress: return box.tasks.filter { $0.status == .inProgress }
        case .completedOnDay: return box.tasks.filter { $0.completedOnDay }
        case .overdue:
            return box.tasks.filter {
                guard let due = $0.dueOn else { return false }
                return due < box.date && $0.status != .completed && $0.status != .cancelled
            }
        case .held: return box.tasks.filter { $0.status == .onHold }
        }
    }

    private func reportStateLabel(_ state: ReportVersionState) -> String {
        switch state {
        case .draft: return "초안"
        case .edited: return "수정본"
        case .confirmed: return "확정본"
        case .superseded: return "이전 버전"
        }
    }

    /// Compact deterministic daily/weekly summary above the AI summary. Buttons use system styles
    /// so macOS owns control chrome; only icon tints follow the status tone.
    @ViewBuilder private func daySummaryStrip(_ box: DayBox) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                dailySummaryChips(box)
                Spacer(minLength: 0)
                weeklySummaryAndLinks
            }
            VStack(alignment: .leading, spacing: 8) {
                dailySummaryChips(box)
                weeklySummaryAndLinks
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("day.summary.strip")
    }

    @ViewBuilder private func dailySummaryChips(_ box: DayBox) -> some View {
        if let summary = model.summary {
            DayFlowLayout(spacing: 8) {
                summaryChip(
                    title: "\(box.isToday ? "오늘 완료" : "이날 완료") \(summary.completedOnDayCount)",
                    systemImage: "checkmark.circle", tone: .success, filter: .completedOnDay,
                    help: "이날 완료한 업무만 업무 상태에서 보기 · 다시 누르면 전체")
                summaryChip(
                    title: "진행 중 \(summary.inProgressCount)",
                    systemImage: "arrow.triangle.2.circlepath", tone: .info, filter: .inProgress,
                    help: "진행 중인 업무만 업무 상태에서 보기 · 다시 누르면 전체")
                if summary.overdueCount > 0 {
                    summaryChip(
                        title: "마감 지남 \(summary.overdueCount)",
                        systemImage: "exclamationmark.triangle", tone: .warning, filter: .overdue,
                        help: "마감이 지난 업무만 업무 상태에서 보기 · 다시 누르면 전체")
                }
                if summary.heldCount > 0 {
                    summaryChip(
                        title: "보류 \(summary.heldCount)",
                        systemImage: "pause.circle", tone: .warning, filter: .held,
                        help: "보류 중인 업무만 업무 상태에서 보기 · 보류·취소 포함을 켜고 다시 누르면 전체")
                }
            }
            .accessibilityElement(children: .contain)
        }
    }

    private func summaryChip(title: String, systemImage: String, tone: StatusTone,
                             filter: DayTaskFilter, help: String) -> some View {
        let isActive = selectedRegion == "tasks" && taskFilter == filter
        let label = Label {
            Text(title).monospacedDigit()
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(isActive ? AnyShapeStyle(.primary)
                    : AnyShapeStyle(contrast == .increased ? WorkLogTheme.text : tone.color))
                .accessibilityHidden(true)
        }
        .fixedSize()
        return Group {
            if isActive {
                Button(action: { activateTaskFilter(filter) }) { label }
                    .buttonStyle(.borderedProminent)
            } else {
                Button(action: { activateTaskFilter(filter) }) { label }
                    .buttonStyle(.bordered)
            }
        }
        .controlSize(.small)
        .accessibilityLabel(title)
        .accessibilityHint(isActive ? "업무 상태 필터 해제" : "업무 상태에서 이 조건만 표시")
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .worklogHelp(help, keys: isActive ? "다시 누르면 전체" : nil)
    }

    private func activateTaskFilter(_ filter: DayTaskFilter) {
        selectedRegion = "tasks"
        if taskFilter == filter {
            taskFilter = .all
        } else {
            taskFilter = filter
            if filter == .held { model.includeHeldAndCancelled = true }
        }
    }

    @ViewBuilder private var weeklySummaryAndLinks: some View {
        if let week = model.weekSummary {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    weeklySummaryLabel(week)
                    weeklyReportButtons
                }
                VStack(alignment: .leading, spacing: 8) {
                    weeklySummaryLabel(week)
                    weeklyReportButtons
                }
            }
        }
    }

    private func weeklySummaryLabel(_ week: DayWeekSummary) -> some View {
        Text(weeklySummaryText(week))
            .font(.callout).foregroundStyle(mutedText)
            .monospacedDigit()
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var weeklyReportButtons: some View {
        HStack(spacing: 8) {
            if let onOpenWeeklyReport {
                Button("주간보고") { onOpenWeeklyReport(model.selectedDate) }
                    .controlSize(.small)
                    .worklogHelp("이 주의 주간보고 열기")
                    .accessibilityLabel("주간보고 열기")
            }
            if let onOpenDailyPerformance {
                Button("일간 성과") { onOpenDailyPerformance(model.selectedDate) }
                    .controlSize(.small)
                    .worklogHelp("이날 일간 성과자료 열기")
                    .accessibilityLabel("일간 성과자료 열기")
            }
        }
    }

    private func weeklySummaryText(_ week: DayWeekSummary) -> String {
        let prefix = week.isCurrentWeek ? "이번 주" : "해당 주"
        let base = "\(prefix) · 완료 \(week.completedTaskCount) · 기록 \(week.activityCount + week.memoCount)"
        guard let state = week.weeklyReportState else { return base }
        return "\(base) · 주간보고 \(reportStateLabel(state))"
    }

    private func timeline(_ box: DayBox) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if box.timeline.isEmpty {
                            StateView(kind: .empty, title: "타임라인 기록이 없습니다", detail: "메모와 업무의 변화를 기록하면 여기에 표시됩니다.",
                                      actionTitle: "기록 추가 ⌘N", action: triggerCapture)
                        }
                        ForEach(box.timeline) { entry in
                            timelineRow(entry, in: box).padding(.vertical, 12).padding(.horizontal, 8)
                                .background(rowBackground(entry.id, region: "timeline"))
                                .overlay(rowOutline(entry.id, region: "timeline"))
                                .contentShape(Rectangle())
                                .onTapGesture { selectRow(entry.id, region: "timeline") }
                                .accessibilityAddTraits(selectedRows["timeline"] == entry.id ? .isSelected : [])
                                .id(entry.id)
                            Divider()
                        }
                    }.scrollTargetLayout().frame(maxWidth: 1120, alignment: .leading).padding(.trailing, 8)
                }
                .focusable().focusEffectDisabled().focused($focusedRegion, equals: "timeline")
                .accessibilityLabel("활동 기록 목록")
                .onKeyPress(keys: [.upArrow, .downArrow, .return], phases: [.down, .repeat]) { press in
                    handleListKey(press, region: "timeline")
                }
                .scrollPosition(id: $timelineScrollID)
                .onChange(of: selectedRows["timeline"]) { _, id in if let id { proxy.scrollTo(id) } }
                .onChange(of: detailDismissalRevision) { _, _ in
                    if let id = lastOpened["timeline"] { proxy.scrollTo(id) }
                }
            }
        }
    }

    @ViewBuilder private func timelineRow(_ entry: TimelineEntry, in box: DayBox) -> some View {
        if [TimelineEntryKind.github, .jira, .agent].contains(entry.kind), entry.id.hasPrefix("memo:"),
           let record = box.sourceActivities.first(where: { $0.id == String(entry.id.dropFirst(5)) }) {
            sourceActivityRow(record, region: "timeline", rowID: entry.id)
        } else {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: timelineIcon(entry.kind)).foregroundStyle(mutedText).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(label(entry))
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        if let time = entry.effectiveTime {
                            Text(koreanTime(time))
                                .monospacedDigit()
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }.font(.callout).foregroundStyle(mutedText)
                    if let id = entry.taskId {
                        Button {
                            selectRow(entry.id, region: "timeline")
                            lastOpened["timeline"] = entry.id
                            onTask(id)
                        } label: {
                            Text(entry.title).font(.body.weight(.medium))
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .buttonStyle(.plain).focusable(false)
                        .worklogHelp("업무 상세 열기")
                        .accessibilityLabel("\(label(entry)), \(entry.title)")
                        .accessibilityHint("업무 상세 열기")
                    } else if [TimelineEntryKind.memo, .github, .jira, .agent].contains(entry.kind), entry.id.hasPrefix("memo:") {
                        Button {
                            selectRow(entry.id, region: "timeline")
                            lastOpened["timeline"] = entry.id
                            onMemo(String(entry.id.dropFirst(5)))
                        } label: {
                            Text(entry.title).font(.body.weight(.medium))
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .buttonStyle(.plain).focusable(false)
                        .worklogHelp("메모 상세 열기")
                        .accessibilityLabel("\(label(entry)), \(entry.title)")
                        .accessibilityHint("메모 상세 열기")
                    } else {
                        Text(entry.title).font(.body.weight(.medium))
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let detail = entry.detail, detail != entry.title, !detail.isEmpty {
                        Text(detail).font(.body).foregroundStyle(mutedText)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.fixedSize(horizontal: false, vertical: true)
        }
    }

    private func sourceActivities(in box: DayBox, source: ActivitySource) -> [ImportedActivityRecord] {
        box.sourceActivities.filter { $0.source == source }
    }

    private func sourceActivitiesColumn(_ box: DayBox, source: ActivitySource) -> some View {
        let region = source.rawValue
        let records = sourceActivities(in: box, source: source)
        let sourceName = source.shortTitle
        return VStack(alignment: .leading, spacing: 0) {
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if records.isEmpty {
                            StateView(kind: .empty, title: "\(sourceName) 활동이 없습니다",
                                      detail: "이 날짜에 수집한 \(sourceName) 기록이 여기에 표시됩니다. 연결은 설정의 활동 수집에서 관리합니다.")
                        }
                        ForEach(records) { record in
                            sourceActivityRow(record, region: region, rowID: record.id)
                                .padding(.vertical, 12).padding(.horizontal, 8)
                                .background(rowBackground(record.id, region: region))
                                .overlay(rowOutline(record.id, region: region))
                                .accessibilityAddTraits(selectedRows[region] == record.id ? .isSelected : [])
                                .id(record.id)
                            Divider()
                        }
                    }.scrollTargetLayout().frame(maxWidth: 1120, alignment: .leading).padding(.trailing, 8)
                }
                .focusable().focusEffectDisabled().focused($focusedRegion, equals: region)
                .accessibilityLabel("\(sourceName) 활동 목록")
                .accessibilityIdentifier("day.source-list.\(region)")
                .onKeyPress(keys: [.upArrow, .downArrow, .return], phases: [.down, .repeat]) { press in
                    handleListKey(press, region: region)
                }
                .scrollPosition(id: source == .github ? $githubScrollID : source == .jira ? $jiraScrollID : $agentScrollID)
                .onChange(of: selectedRows[region]) { _, id in if let id { proxy.scrollTo(id) } }
                .onChange(of: detailDismissalRevision) { _, _ in
                    if let id = lastOpened[region] { proxy.scrollTo(id) }
                }
            }
        }
    }

    private func sourceActivityRow(_ record: ImportedActivityRecord, region: String, rowID: String) -> some View {
        let presentation = SourceActivityPresentation(record: record)
        return Button {
            selectRow(rowID, region: region)
            lastOpened[region] = rowID
            onMemo(record.id)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: presentation.symbol).foregroundStyle(mutedText).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(presentation.sourceName)
                        Spacer(minLength: 8)
                        Text(koreanTime(record.occurredAt)).monospacedDigit()
                            .fixedSize(horizontal: true, vertical: false)
                    }.font(.callout).foregroundStyle(mutedText)
                    Text(presentation.headline).font(.body.weight(.medium))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if let subtitle = presentation.subtitle {
                        Text(subtitle).font(.callout).foregroundStyle(mutedText)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .multilineTextAlignment(.leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusable(false)
        .help([presentation.headline, presentation.subtitle].compactMap { $0 }.joined(separator: "\n"))
        .accessibilityLabel("\(presentation.sourceName) 활동, \(koreanTime(record.occurredAt)), \(presentation.headline)" + (presentation.subtitle.map { ", \($0)" } ?? ""))
        .accessibilityValue(selectedRows[region] == rowID ? "선택됨" : "")
        .accessibilityHint("Return으로 수집 활동 상세 열기")
        .accessibilityIdentifier("day.source.\(record.source.rawValue).\(record.id)")
    }

    private func taskColumnHeader(_ box: DayBox) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                taskColumnTitle(box)
                Spacer(minLength: 12)
                taskColumnFilterControls
                heldToggle
            }
            VStack(alignment: .leading, spacing: 8) {
                taskColumnTitle(box)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { taskColumnFilterControls; heldToggle }
                    VStack(alignment: .leading, spacing: 6) { taskColumnFilterControls; heldToggle }
                }
            }
        }
    }

    private func taskColumnTitle(_ box: DayBox) -> some View {
        HStack(spacing: 6) {
            Text("선택한 날짜의 업무 상태").font(.callout).foregroundStyle(mutedText)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            if taskFilter != .all {
                Text("· \(taskFilterTitle(in: box))").font(.callout).foregroundStyle(WorkLogTheme.text)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var taskColumnFilterControls: some View {
        if taskFilter != .all {
            Button("전체 보기") { taskFilter = .all }
                .controlSize(.small)
                .worklogHelp("업무 상태 필터 해제")
        }
    }

    private func taskFilterTitle(in box: DayBox) -> String {
        switch taskFilter {
        case .all: return ""
        case .inProgress: return "진행 중"
        case .completedOnDay: return box.isToday ? "오늘 완료" : "이날 완료"
        case .overdue: return "마감 지남"
        case .held: return "보류"
        }
    }

    private func isTaskOverdue(_ row: DayTaskRow, due: WorkDate, in box: DayBox) -> Bool {
        due < box.date && row.status != .completed && row.status != .cancelled
    }

    private func taskRowAccessibilityLabel(_ row: DayTaskRow, in box: DayBox) -> String {
        var parts: [String] = [row.title, "전체 상태 \(row.status.koreanLabel)"]
        if !row.projectIds.isEmpty {
            let names = row.projectIds.map { projectNames[$0] ?? "프로젝트" }.joined(separator: ", ")
            parts.append("프로젝트 \(names)")
        }
        if row.startedOnDay { parts.append("이날 시작") }
        if row.completedOnDay { parts.append("이날 완료") }
        if row.hasActivityOnDay {
            parts.append(box.isToday ? "오늘 기록 있음" : "이날 기록 있음")
        } else if row.status == .inProgress && !row.startedOnDay {
            parts.append("기록 없음")
        }
        if let due = row.dueOn {
            let dateText = KoreanDateLabel.monthDayWeekday(due, calendar: calendar)
            parts.append(isTaskOverdue(row, due: due, in: box) ? "마감 지남, \(dateText)" : "마감 \(dateText)")
        }
        return parts.joined(separator: ", ")
    }

    private func taskColumn(_ box: DayBox) -> some View {
        let tasks = filteredTasks(in: box)
        let hiddenHeldCount = model.includeHeldAndCancelled ? 0 : (model.summary?.heldCount ?? 0)
        return VStack(alignment: .leading, spacing: 0) {
            taskColumnHeader(box).padding(.bottom, 8)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if tasks.isEmpty {
                            if taskFilter != .all {
                                if taskFilter == .overdue && hiddenHeldCount > 0 && (model.summary?.overdueCount ?? 0) > 0 {
                                    StateView(kind: .noResults, title: "보류 업무에 마감 지난 항목이 있습니다",
                                              detail: "‘보류·취소 포함’을 켜거나 필터를 해제하면 확인할 수 있습니다.",
                                              actionTitle: "보류·취소 포함 보기",
                                              action: { model.includeHeldAndCancelled = true })
                                } else if taskFilter == .held && hiddenHeldCount > 0 {
                                    StateView(kind: .noResults, title: "보류 중인 업무 \(hiddenHeldCount)개가 숨겨져 있습니다",
                                              detail: "‘보류·취소 포함’을 켜면 보류 업무를 볼 수 있습니다.",
                                              actionTitle: "보류·취소 포함 보기",
                                              action: { model.includeHeldAndCancelled = true })
                                } else {
                                    StateView(kind: .noResults, title: "선택한 조건의 업무가 없습니다",
                                              detail: "다른 상태를 고르거나 전체 업무를 확인하세요.",
                                              actionTitle: "필터 초기화", action: { taskFilter = .all })
                                }
                            } else if hiddenHeldCount > 0 {
                                StateView(kind: .empty, title: "표시할 업무가 없습니다",
                                          detail: "보류 중인 업무 \(hiddenHeldCount)개가 숨겨져 있습니다.",
                                          actionTitle: "보류·취소 포함 보기",
                                          action: { model.includeHeldAndCancelled = true })
                            } else {
                                StateView(kind: .empty, title: "표시할 업무가 없습니다", detail: "예정·진행 중인 업무와 이날 활동한 업무를 모아 보여드립니다.",
                                          actionTitle: "기록 추가 ⌘N", action: triggerCapture)
                            }
                        }
                        ForEach(tasks) { row in
                            HStack(alignment: .center, spacing: 4) {
                                Button {
                                    selectRow(row.id, region: "tasks")
                                    lastOpened["tasks"] = row.id
                                    onTask(row.taskId)
                                } label: {
                                    HStack(alignment: .top, spacing: 12) {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(row.title).font(.body.weight(.medium)).foregroundStyle(WorkLogTheme.text)
                                                .multilineTextAlignment(.leading)
                                                .fixedSize(horizontal: false, vertical: true)
                                            if !row.projectIds.isEmpty {
                                                Text(projectSummary(row.projectIds))
                                                    .font(.callout).foregroundStyle(mutedText)
                                                    .multilineTextAlignment(.leading)
                                                    .fixedSize(horizontal: false, vertical: true)
                                                    .help(row.projectIds.map { projectNames[$0] ?? "프로젝트" }.joined(separator: " · "))
                                            }
                                            DayFlowLayout(spacing: 12) {
                                                if row.startedOnDay { Text("이날 시작") }
                                                if row.completedOnDay { Text("이날 완료") }
                                                if row.hasActivityOnDay {
                                                    Text(box.isToday ? "오늘 기록 있음" : "이날 기록 있음")
                                                } else if row.status == .inProgress && !row.startedOnDay {
                                                    Text("기록 없음")
                                                }
                                                if let due = row.dueOn {
                                                    let dueText = KoreanDateLabel.monthDayWeekday(due, calendar: calendar)
                                                    if isTaskOverdue(row, due: due, in: box) {
                                                        Label("마감 지남 · \(dueText)", systemImage: "exclamationmark.triangle")
                                                            .foregroundStyle(contrast == .increased ? WorkLogTheme.text : StatusTone.warning.color)
                                                    } else {
                                                        Text("마감 \(dueText)")
                                                    }
                                                }
                                            }.font(.callout).foregroundStyle(mutedText)
                                        }.frame(maxWidth: .infinity, alignment: .leading)
                                        Label {
                                            Text(row.status.koreanLabel).foregroundStyle(WorkLogTheme.text)
                                        } icon: {
                                            Image(systemName: row.status.badgeSymbol)
                                                .foregroundStyle(contrast == .increased ? WorkLogTheme.text : row.status.badgeTone.color)
                                                .accessibilityHidden(true)
                                        }
                                        .font(.callout).fixedSize()
                                    }
                                    .multilineTextAlignment(.leading).padding(.vertical, 12).padding(.horizontal, 8)
                                    .contentShape(Rectangle())
                                }.buttonStyle(WorkLogSourceRowStyle(isSelected: selectedRows["tasks"] == row.id,
                                    isFocused: focusedRegion == "tasks" && selectedRows["tasks"] == row.id))
                                    .focusable(false)
                                    .accessibilityLabel(taskRowAccessibilityLabel(row, in: box))
                                    .accessibilityHint("Return으로 업무 상세 열기")
                                    .accessibilityAddTraits(selectedRows["tasks"] == row.id ? .isSelected : [])
                                    .contextMenu {
                                        if let onAddTaskActivity {
                                            Button("진행 기록 추가") { onAddTaskActivity(row.taskId, box.date) }
                                        }
                                        Button("업무 상세 열기") { onTask(row.taskId) }
                                    }
                                if let onAddTaskActivity {
                                    Button { onAddTaskActivity(row.taskId, box.date) } label: {
                                        Image(systemName: "plus.bubble")
                                    }
                                    .buttonStyle(.borderless)
                                    .focusable(false)
                                    .accessibilityLabel("\(row.title) 진행 기록 추가")
                                    .worklogHelp("이 업무에 진행 기록 추가")
                                }
                            }
                            .id(row.id)
                            Divider()
                        }
                    }.scrollTargetLayout().frame(maxWidth: 1120, alignment: .leading).padding(.trailing, 8)
                }
                .focusable().focusEffectDisabled().focused($focusedRegion, equals: "tasks")
                .accessibilityLabel("하루 업무 목록")
                .onKeyPress(keys: [.upArrow, .downArrow, .return], phases: [.down, .repeat]) { press in
                    handleListKey(press, region: "tasks")
                }
                .scrollPosition(id: $taskScrollID)
                .onChange(of: selectedRows["tasks"]) { _, id in if let id { proxy.scrollTo(id) } }
                .onChange(of: detailDismissalRevision) { _, _ in
                    if let id = lastOpened["tasks"] { proxy.scrollTo(id) }
                }
            }
        }
    }

    private func memos(_ box: DayBox) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if box.memos.isEmpty {
                            StateView(kind: .empty, title: "메모가 없습니다", detail: "확인한 내용이나 떠오른 생각을 남겨보세요.",
                                      actionTitle: "기록 추가 ⌘N", action: triggerCapture)
                        }
                        ForEach(box.memos) { memo in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(memo.body).font(.body).lineLimit(8)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                                    .help(memo.body)
                                Button {
                                    selectRow(memo.id, region: "memos")
                                    lastOpened["memos"] = memo.id
                                    onMemo(memo.id)
                                } label: { Label("원문 열기 · 업무 연결", systemImage: "arrow.up.right") }
                                    .focusable(false)
                                    .worklogHelp("메모 원문 열기 · 업무 연결")
                                    .accessibilityLabel("메모 원문 열기, 업무 연결")
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12).padding(.horizontal, 8)
                            .background(rowBackground(memo.id, region: "memos"))
                            .overlay(rowOutline(memo.id, region: "memos"))
                            .contentShape(Rectangle())
                            .onTapGesture { selectRow(memo.id, region: "memos") }
                            .accessibilityAddTraits(selectedRows["memos"] == memo.id ? .isSelected : [])
                            .id(memo.id)
                            Divider()
                        }
                    }.scrollTargetLayout().frame(maxWidth: 1120, alignment: .leading).padding(.trailing, 8)
                }
                .focusable().focusEffectDisabled().focused($focusedRegion, equals: "memos")
                .accessibilityLabel("하루 메모 목록")
                .onKeyPress(keys: [.upArrow, .downArrow, .return], phases: [.down, .repeat]) { press in
                    handleListKey(press, region: "memos")
                }
                .scrollPosition(id: $memoScrollID)
                .onChange(of: selectedRows["memos"]) { _, id in if let id { proxy.scrollTo(id) } }
                .onChange(of: detailDismissalRevision) { _, _ in
                    if let id = lastOpened["memos"] { proxy.scrollTo(id) }
                }
            }
        }
    }

    private func rowIDs(in region: String) -> [String] {
        guard let box = model.box else { return [] }
        switch region {
        case "tasks": return filteredTasks(in: box).map(\.id)
        case "memos": return box.memos.map(\.id)
        case "github": return sourceActivities(in: box, source: .github).map(\.id)
        case "jira": return sourceActivities(in: box, source: .jira).map(\.id)
        case "agent": return sourceActivities(in: box, source: .agent).map(\.id)
        default: return box.timeline.map(\.id)
        }
    }

    private func ensureSelection(in region: String) {
        let ids = rowIDs(in: region)
        if let id = selectedRows[region], ids.contains(id) { return }
        selectedRows[region] = ids.first
    }

    private func selectRow(_ id: String, region: String) {
        selectedRows[region] = id
        focusedRegion = region
    }

    private func focusSelectedRegion() {
        ensureSelection(in: selectedRegion)
        focusedRegion = selectedRegion
    }

    private func rowBackground(_ id: String, region: String) -> some View {
        RoundedRectangle(cornerRadius: WorkLogTheme.rowCornerRadius)
            .fill(selectedRows[region] == id ? WorkLogTheme.accentSoft : Color.clear)
    }

    private func rowOutline(_ id: String, region: String) -> some View {
        RoundedRectangle(cornerRadius: WorkLogTheme.rowCornerRadius)
            .strokeBorder(selectedRows[region] == id && (focusedRegion == region || contrast == .increased)
                          ? (contrast == .increased ? WorkLogTheme.text : WorkLogTheme.accent) : Color.clear,
                          lineWidth: 2)
            .allowsHitTesting(false)
    }

    private func handleListKey(_ press: KeyPress, region: String) -> KeyPress.Result {
        // onKeyPress is scoped to this focused list. SwiftUI may clear the shared
        // FocusState during a source-tab transition while keeping native focus here.
        // Arrow keys carry numeric-pad/function flags even without a shortcut chord.
        let isSource = ["github", "jira", "agent"].contains(region)
        let plainKey = isSource
            ? press.modifiers.intersection([.command, .option, .control, .shift]).isEmpty
            : press.modifiers.isEmpty
        guard (isSource || focusedRegion == region), plainKey,
              !(NSApp.keyWindow?.firstResponder is NSTextView),
              (NSApp.keyWindow?.firstResponder as? NSTextInputClient)?.hasMarkedText() != true else { return .ignored }
        let ids = rowIDs(in: region)
        guard !ids.isEmpty else { return .ignored }
        if press.key == .return {
            if press.phase == .down { openSelectedRow(in: region) }
        } else {
            moveSelectedRow(in: region, by: press.key == .upArrow ? -1 : 1)
        }
        return .handled
    }

    private func moveSelectedRow(in region: String, by offset: Int) {
        let ids = rowIDs(in: region)
        guard !ids.isEmpty else { return }
        if let id = selectedRows[region], let index = ids.firstIndex(of: id) {
            selectedRows[region] = ids[min(max(index + offset, 0), ids.count - 1)]
        } else { selectedRows[region] = offset < 0 ? ids.last : ids.first }
    }

    private func openSelectedRow(in region: String) {
        guard let id = selectedRows[region], let box = model.box else { return }
        switch region {
        case "tasks":
            guard let row = box.tasks.first(where: { $0.id == id }) else { return }
            lastOpened[region] = id
            onTask(row.taskId)
        case "memos":
            lastOpened[region] = id
            onMemo(id)
        case "github", "jira", "agent":
            guard box.sourceActivities.contains(where: { $0.id == id && $0.source.rawValue == region }) else { return }
            lastOpened[region] = id
            onMemo(id)
        default:
            guard let entry = box.timeline.first(where: { $0.id == id }) else { return }
            if let taskId = entry.taskId {
                lastOpened[region] = id
                onTask(taskId)
            } else if [TimelineEntryKind.memo, .github, .jira, .agent].contains(entry.kind), entry.id.hasPrefix("memo:") {
                lastOpened[region] = id
                onMemo(String(entry.id.dropFirst(5)))
            }
        }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers == [.command, .option],
           let index = [UInt16(18), 19, 20, 21, 23, 22].firstIndex(of: event.keyCode) {
            selectedRegion = regions[index]
            focusSelectedRegion()
            return true
        }
        if event.keyCode == 48, modifiers == [.control] || modifiers == [.control, .shift] {
            let index = regions.firstIndex(of: selectedRegion) ?? 0
            let offset = modifiers.contains(.shift) ? -1 : 1
            selectedRegion = regions[(index + offset + regions.count) % regions.count]
            return true
        }
        if modifiers == [.command] {
            switch event.keyCode {
            case 33: model.move(days: -1); return true      // ⌘[
            case 30: model.move(days: 1); return true       // ⌘]
            case 17:                                        // ⌘T
                if model.box?.isToday != true { model.showToday() }
                return true
            default: break
            }
        }
        return false
    }

    private func projectSummary(_ ids: [String]) -> String {
        let names = ids.prefix(2).map { projectNames[$0] ?? "프로젝트" }.joined(separator: " · ")
        return ids.count > 2 ? "\(names) 외 \(ids.count - 2)개" : names
    }

    private func timelineIcon(_ kind: TimelineEntryKind) -> String {
        switch kind {
        case .memo: return "text.alignleft"
        case .github: return "arrow.triangle.branch"
        case .jira: return "ticket"
        case .agent: return "terminal"
        case .activity: return "bolt"
        case .taskCreated: return "plus"
        case .taskStatus: return "arrow.triangle.2.circlepath"
        case .projectStatus: return "folder"
        case .checklistStatus: return "checkmark"
        }
    }

    private func label(_ entry: TimelineEntry) -> String {
        let scope: String
        switch entry.kind {
        case .memo: scope = "메모"
        case .github: scope = "GitHub"
        case .jira: scope = "Jira"
        case .agent: scope = "AI 세션"
        case .activity: scope = "진행 기록"
        case .taskCreated: scope = "업무 등록"
        case .taskStatus: scope = "업무 상태"
        case .projectStatus: scope = "프로젝트 적용"
        case .checklistStatus: scope = "체크리스트"
        }
        return entry.toStatus.map { "\(scope) · \($0.koreanLabel)" } ?? scope
    }
}

/// Left-aligned wrapping row used by day summary chips and task metadata so large counts
/// and long labels wrap onto another line at 960pt and narrower widths instead of clipping.
private struct DayFlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let itemProposal = ProposedViewSize(width: maxWidth.isFinite ? maxWidth : nil, height: nil)
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxRowWidth: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(itemProposal)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            maxRowWidth = max(maxRowWidth, x - spacing)
        }
        let width = maxWidth.isFinite ? min(maxWidth, maxRowWidth) : maxRowWidth
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let itemProposal = ProposedViewSize(width: bounds.width, height: nil)
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(itemProposal)
            if x > bounds.minX && x + size.width > bounds.minX + bounds.width {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y),
                          proposal: ProposedViewSize(width: size.width, height: size.height))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
#endif
