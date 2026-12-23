#if os(macOS)
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import WorkLogCore

extension MeetingEditorTab {
    var shortcutKey: KeyEquivalent { KeyEquivalent(shortcutCharacter) }
}

struct MeetingsScreen: View {
    @Bindable var model: MeetingsModel
    @State private var showingMemoPicker = false
    @State private var showingPresets = false
    @State private var confirmingDelete = false
    @State private var confirmingDiscardAudio = false
    @State private var memoDate: WorkDate = WorkDate("2026-01-01")!
    @State private var memoIDs: Set<String> = []

    var body: some View {
        HSplitView {
            MeetingLibraryView(model: model).frame(minWidth: 200, idealWidth: 250, maxWidth: 340)
            detail.frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .toolbar {
            ToolbarItem { MeetingArchiveControls(model: model) }
            ToolbarItem { MeetingPresetMenu(model: model, showingManager: $showingPresets) }
            ToolbarItem {
                Button("새 회의", systemImage: "plus") { model.create() }
                    .worklogHelp("새 회의록 만들기")
            }
        }
        .sheet(item: $model.taskReview) { MeetingTaskReviewSheet(model: model, review: $0) }
        .sheet(isPresented: $showingMemoPicker) { memoPicker }
        .sheet(isPresented: $showingPresets) { MeetingPresetManager(model: model) }
        .sheet(item: $model.presetEditor) { MeetingPresetEditor(model: model, request: $0) }
        .confirmationDialog("회의록을 휴지통으로 이동할까요?", isPresented: $confirmingDelete) {
            Button("휴지통으로 이동", role: .destructive) { model.deleteSelected() }
        } message: { Text("회의록 목록의 휴지통에서 복원할 수 있습니다.") }
        .confirmationDialog("전사 전 녹음 파일을 삭제할까요?", isPresented: $confirmingDiscardAudio) {
            Button("녹음 파일 삭제", role: .destructive) { model.discardAudio() }
        } message: { Text("필요한 음성은 먼저 내보내세요. 저장된 회의록 원문은 유지됩니다.") }
        .task { await model.audio.models.refreshAvailability(); model.refreshAudio() }
        .onChange(of: model.audio.contentRevision) { _, _ in model.refreshAudio() }
        .environment(\.calendar, model.calendar.calendar)
        .environment(\.timeZone, model.calendar.timeZone)
        .onChange(of: model.title) { _, _ in model.scheduleAutosave() }
        .onChange(of: model.workDate) { _, _ in model.scheduleAutosave() }
        .onChange(of: model.transcript) { _, _ in model.scheduleAutosave() }
        .onChange(of: model.notes) { _, _ in model.scheduleAutosave() }
        .onChange(of: model.summaryDraft) { _, _ in model.scheduleAutosave() }
        .onChange(of: model.manualSummary) { _, _ in model.scheduleAutosave() }
        .onChange(of: model.manualDecisions) { _, _ in model.scheduleAutosave() }
        .onChange(of: model.manualActions) { _, _ in model.scheduleAutosave() }
        .onChange(of: model.manualQuestions) { _, _ in model.scheduleAutosave() }
        .onChange(of: model.metadataDraft) { _, _ in model.scheduleAutosave() }
        .onDisappear { model.leaveScreen() }
    }

    // MARK: Detail

    @ViewBuilder private var detail: some View {
        if let meeting = model.selected, meeting.deletedAt == nil {
            VStack(alignment: .leading, spacing: 0) {
                header(meeting)
                    .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 12)
                tabBar.padding(.horizontal, 20).padding(.bottom, 10)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) { tabContent(meeting) }
                        .padding(20).frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    messageBanner
                    if let meeting = model.selected { deletedEditor(meeting) }
                    else if let url = model.recorder.recordingURL {
                        Text("복구할 녹음이 있지만 연결된 회의록을 찾지 못했습니다.")
                            .fixedSize(horizontal: false, vertical: true)
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) { orphanRecordingButtons(url) }
                            VStack(alignment: .leading, spacing: 8) { orphanRecordingButtons(url) }
                        }
                    } else {
                        ContentUnavailableView {
                            Label("회의록을 선택하세요", systemImage: "waveform")
                        } description: {
                            Text("새 회의를 만들고 녹음하거나 음성 파일을 가져와 Mac에서 전사하세요.")
                        } actions: {
                            Button("새 회의") { model.create() }
                            if model.presets.isEmpty {
                                Button("회의 프리셋 만들기…") { model.presetEditor = MeetingPresetEditorRequest(id: nil) }
                                    .worklogHelp("자주 하는 회의를 저장해 두고 한 번에 녹음 시작")
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 320)
                    }
                }.padding(20).frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }

    private func header(_ meeting: Meeting) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    titleField.frame(minWidth: 220, maxWidth: .infinity)
                    meetingDatePicker.fixedSize()
                }
                VStack(alignment: .leading, spacing: 8) {
                    titleField
                    meetingDatePicker
                }
            }.disabled(model.isSummarizing)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    statusBadges(meeting)
                    Spacer(minLength: 12)
                    actions(meeting)
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) { statusBadges(meeting) }
                    HStack(spacing: 8) { actions(meeting) }
                }
            }
            messageBanner
        }
    }

    @ViewBuilder private func statusBadges(_ meeting: Meeting) -> some View {
        let pending = model.hasEdits || model.hasSummaryEdits || model.hasMetadataEdits
        if model.audio.isCapturing, model.audio.meetingID == meeting.id {
            StatusBadge(label: "녹음 중 · \(MeetingTimeText.duration(model.audio.elapsed))", systemImage: "record.circle", tone: .danger)
                .monospacedDigit()
        }
        if model.audio.isFinalizing, model.recordings.contains(where: { $0.id == model.audio.finalRecordingID }) {
            StatusBadge(label: "정밀 전사 중", systemImage: "waveform.badge.magnifyingglass", tone: .info)
        }
        if model.isSummarizing { StatusBadge(label: "요약 중", systemImage: "sparkles", tone: .info) }
        if meeting.localOnly {
            StatusBadge(label: "로컬 전용", systemImage: "lock.shield", tone: .neutral)
                .help("음성, 전사, 메모를 외부 AI로 보내지 않습니다.")
        }
        if meeting.isSummaryStale {
            StatusBadge(label: "요약 갱신 필요", systemImage: "exclamationmark.triangle", tone: .warning)
        }
        StatusBadge(label: pending ? "저장 대기" : "저장됨", systemImage: pending ? "circle.dotted" : "checkmark.circle",
                    tone: pending ? .warning : .success)
    }

    @ViewBuilder private func actions(_ meeting: Meeting) -> some View {
        Button { _ = model.save() } label: { Label("저장", systemImage: "square.and.arrow.down") }
            .keyboardShortcut("s", modifiers: .command)
            .disabled(model.isSummarizing || (!model.hasEdits && !model.hasSummaryEdits && !model.hasMetadataEdits))
            .help("저장 ⌘S · 입력을 멈추면 자동 저장합니다.")
        if !meeting.localOnly {
            Button {
                model.editorTab = .summary
                model.summarize()
            } label: { Label(meeting.summary == nil ? "전사와 메모 요약" : "요약 다시 생성", systemImage: "sparkles") }
                .disabled(model.isBusy || !model.canSummarize)
                .help("활성 전사 텍스트·회의 메모·선택한 메모를 연결된 ChatGPT 계정으로 보내 요약 초안을 만듭니다. 음성 파일은 보내지 않습니다.")
        }
        Button { exportMeeting() } label: { Label("내보내기…", systemImage: "square.and.arrow.up") }
            .disabled(model.isSummarizing)
            .worklogHelp("회의록을 텍스트 파일로 내보내기")
        Button(role: .destructive) { confirmingDelete = true } label: { Label("삭제", systemImage: "trash") }
            .disabled(!model.canDeleteSelected)
            .worklogHelp("회의록을 휴지통으로 이동")
    }

    private var titleField: some View {
        TextField("회의 제목", text: $model.title).font(.title2).textFieldStyle(.roundedBorder)
    }

    private var meetingDatePicker: some View {
        WorkDatePicker(title: "회의 날짜", value: $model.workDate, calendar: model.calendar)
    }

    @ViewBuilder private func orphanRecordingButtons(_ url: URL) -> some View {
        Button("녹음 내보내기…") { exportAudio(url) }
        Button("녹음 삭제", role: .destructive) { confirmingDiscardAudio = true }
    }

    @ViewBuilder private var messageBanner: some View {
        if let message = model.message {
            HStack(alignment: .top, spacing: 8) {
                InlineNotice(message: message)
                Button { model.message = nil } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("안내 닫기").worklogHelp("안내 닫기")
            }
        }
    }

    private var tabBar: some View {
        SegmentedFilterBar(selection: $model.editorTab, items: MeetingEditorTab.allCases.map {
            SegmentedFilterItem(value: $0, label: $0.title, systemImage: $0.systemImage,
                                accessibilityIdentifier: "meeting.tab.\($0.rawValue)", shortcutHint: $0.shortcutHint)
        }, reservesShortcutHintSpace: false)
        .worklogHelp(MeetingEditorTab.allCases.map { "\($0.title) \($0.shortcutHint)" }.joined(separator: " · "))
        .background {
            // Keyboard-only switches; the visible tabs carry the labels for VoiceOver.
            ForEach(MeetingEditorTab.allCases) { tab in
                Button("") { model.editorTab = tab }
                    .keyboardShortcut(tab.shortcutKey, modifiers: [.command, .option])
                    .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder private func tabContent(_ meeting: Meeting) -> some View {
        switch model.editorTab {
        case .transcript: transcriptTab(meeting)
        case .notes: notesTab(meeting)
        case .summary: summaryTab(meeting)
        case .details: MeetingMetadataView(model: model)
        }
    }

    // MARK: Tabs

    @ViewBuilder private func transcriptTab(_ meeting: Meeting) -> some View {
        MeetingAudioControlsView(model: model)
        if model.audio.isCapturing || !model.audio.visible.isEmpty { MeetingLiveTranscriptView(audio: model.audio) }
        legacyAudioControls
        if model.runs.isEmpty {
            GroupBox("회의 전사") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("녹음하거나 음성 파일을 가져오면 구간별 전사가 여기에 표시됩니다. 다른 곳에서 받은 전사문은 아래에 붙여 넣을 수 있습니다.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    transcriptEditor
                }.padding(6)
            }
        } else {
            MeetingTranscriptVersionsView(model: model)
            DisclosureGroup("활성 전사 텍스트 직접 편집") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("요약과 내보내기에 쓰는 활성 전사본입니다. 직접 편집하면 수정본을 별도 버전으로 보존합니다.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    transcriptEditor
                }.padding(.top, 6)
            }
        }
        if !model.recordings.isEmpty {
            DisclosureGroup("보관한 녹음 \(model.recordings.count)개 · 정밀 처리와 원본 관리", isExpanded: $model.transcriptExpanded) {
                MeetingRecordingLibraryView(model: model).padding(.top, 6)
            }
        }
    }

    private var transcriptEditor: some View {
        TextEditor(text: $model.transcript).frame(minHeight: 160)
            .accessibilityLabel("회의 전사 원문")
            .disabled(model.isSummarizing)
    }

    @ViewBuilder private func notesTab(_ meeting: Meeting) -> some View {
        GroupBox("직접 작성한 메모") {
            VStack(alignment: .leading, spacing: 8) {
                TextEditor(text: $model.notes).frame(minHeight: 220)
                    .accessibilityLabel("회의 메모").disabled(model.isSummarizing)
                if !model.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button("메모에서 업무 연결 검토…") { model.reviewTask(text: model.notes, key: "notes:\(meeting.revision)") }
                }
            }.padding(6)
        }
        GroupBox("함께 요약할 기존 메모") {
            VStack(alignment: .leading, spacing: 10) {
                Text("선택한 일반 메모의 사본을 회의록에 보관합니다. 메모 원본은 변경하지 않습니다.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if meeting.memoSnapshots.isEmpty {
                    Text("선택한 메모가 없습니다.").foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(meeting.memoSnapshots, id: \.memoID) { memo in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(KoreanDateLabel.monthDayWeekday(memo.workDate, calendar: model.calendar))
                            .font(.caption).foregroundStyle(.secondary)
                        Text(memo.body).lineLimit(3).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .help(memo.body)
                    }
                }
                Button("메모 선택…") {
                    memoDate = model.workDate
                    memoIDs = Set(meeting.memoSnapshots.map(\.memoID))
                    model.message = nil
                    showingMemoPicker = true
                }.disabled(model.isSummarizing)
                    .worklogHelp("요약에 함께 넣을 일반 메모 선택")
            }.padding(6).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private func summaryTab(_ meeting: Meeting) -> some View {
        GroupBox("AI 요약 초안") {
            VStack(alignment: .leading, spacing: 8) {
                if meeting.localOnly {
                    Label("로컬 전용 회의 · 음성, 전사, 메모를 외부 AI로 보내지 않습니다. 아래에서 직접 회의록을 작성하세요.", systemImage: "lock.shield")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            summarizeButton(meeting)
                            if model.isSummarizing {
                                ProgressView().controlSize(.small).accessibilityHidden(true)
                                Text("요약 중…").fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            summarizeButton(meeting)
                            if model.isSummarizing {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small).accessibilityHidden(true)
                                    Text("요약 중…").fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                    Text("요약을 실행하면 활성 전사 텍스트·회의 메모·선택한 메모가 연결된 ChatGPT 계정으로 전송됩니다. 음성 파일은 전송하지 않습니다.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !model.canSummarize {
                        Text("외부 AI 요약은 설정의 AI 사용 및 AI 연결 상태를 확인해 주세요.")
                            .font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let summary = meeting.summary, !summary.isManual { aiSummary(meeting, summary) }
            }.padding(6).frame(maxWidth: .infinity, alignment: .leading)
        }
        MeetingManualSummaryView(model: model)
    }
    private func summarizeButton(_ meeting: Meeting) -> some View {
        Button(meeting.summary == nil ? "전사와 메모 요약" : "요약 다시 생성", systemImage: "sparkles") { model.summarize() }
            .disabled(model.isBusy || !model.canSummarize)
            .worklogHelp("활성 전사 텍스트·회의 메모·선택한 메모를 연결된 ChatGPT 계정으로 보내 요약 초안 생성. 음성 파일은 전송하지 않습니다.")
    }

    @ViewBuilder private func aiSummary(_ meeting: Meeting, _ summary: MeetingSummary) -> some View {
        Divider()
        HStack {
            Text("버전 \(summary.version)").font(.headline)
            if summary.isUserEdited { StatusBadge(label: "직접 편집함", systemImage: "pencil", tone: .neutral) }
        }
        if meeting.isSummaryStale || model.hasEdits {
            MeetingWarningLabel(message: "원문이 변경되었습니다. 요약을 다시 생성해 확인하세요.", font: .callout)
        }
        Text("AI가 작성한 초안입니다. 결정사항·담당자·기한은 원문과 대조하세요.")
            .font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        TextEditor(text: $model.summaryDraft).frame(minHeight: 220)
            .accessibilityLabel("회의 요약 초안").disabled(model.isSummarizing)
        if summary.isUserEdited {
            Text("직접 편집한 초안 · 아래 인용은 AI 생성 당시의 근거입니다.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        DisclosureGroup("AI 생성 근거 확인") {
            let items = summary.structuredOutput.summary + summary.structuredOutput.decisions + summary.structuredOutput.actionItems + summary.structuredOutput.openQuestions
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.text).font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(Array(item.citations.enumerated()), id: \.offset) { _, citation in
                        let label = summary.sources.first { $0.id == citation.sourceID }?.kind.label ?? "근거"
                        Text("\(label): \(citation.quote)").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }.padding(.vertical, 5)
            }
        }
    }

    @ViewBuilder private func deletedEditor(_ meeting: Meeting) -> some View {
        Text(meeting.title).font(.title2)
        HStack {
            StatusBadge(label: "휴지통", systemImage: "trash", tone: .warning)
            Text("휴지통에 보관된 회의록입니다.").foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("회의록 복원") { model.restoreSelected() }
                .worklogHelp("휴지통에서 회의록 복원")
        }
        GroupBox("회의 전사") { Text(meeting.transcript).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(6) }
        GroupBox("직접 작성한 메모") { Text(meeting.notes).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(6) }
        MeetingRecordingLibraryView(model: model)
        MeetingTranscriptVersionsView(model: model)
        if let url = model.recorder.recordingURL {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { orphanRecordingButtons(url) }
                VStack(alignment: .leading, spacing: 8) { orphanRecordingButtons(url) }
            }
        }
    }

    @ViewBuilder private var legacyAudioControls: some View {
        if let url = model.recorder.recordingURL {
            GroupBox("이전 버전에서 복구한 녹음") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("새 녹음 보관함으로 가져와도 기존 원본을 보존합니다.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { legacyAudioButtons(url) }
                        VStack(alignment: .leading, spacing: 8) { legacyAudioButtons(url) }
                    }
                    if let error = model.recorder.lastError {
                        Text(error).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }.padding(6)
            }
        }
    }
    @ViewBuilder private func legacyAudioButtons(_ url: URL) -> some View {
        Button("녹음 보관함으로 가져오기") { model.transcribe(url) }.disabled(model.isBusy)
            .worklogHelp("이전 버전에서 복구한 녹음을 새 녹음 보관함으로 가져오기")
        Button("기존 원본 내보내기…") { exportAudio(url) }
            .worklogHelp("이전 버전 녹음 원본을 선택한 폴더로 복사")
        Button("기존 원본 삭제", role: .destructive) { confirmingDiscardAudio = true }.disabled(model.isImporting)
            .worklogHelp("이전 버전 녹음 원본 영구 삭제 확인")
    }

    private var memoPicker: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("요약에 함께 넣을 일반 메모").font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            WorkDatePicker(title: "메모 날짜", value: $memoDate, calendar: model.calendar)
            Text("선택 \(memoIDs.count)개 · 다른 날짜의 선택도 유지됩니다.").font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            if let saved = model.selected?.memoSnapshots, !saved.isEmpty {
                DisclosureGroup("보관된 사본 \(saved.count)개 · 원본이 없어도 유지됩니다") {
                    ForEach(saved, id: \.memoID) { memo in
                        Toggle(isOn: Binding(get: { memoIDs.contains(memo.memoID) }, set: {
                            if $0 { memoIDs.insert(memo.memoID) } else { memoIDs.remove(memo.memoID) }
                        })) { Text(memo.body).lineLimit(2).help(memo.body) }
                    }
                }
            }
            List(model.availableMemos(on: memoDate), id: \.id) { memo in
                Toggle(isOn: Binding(get: { memoIDs.contains(memo.id) }, set: {
                    if $0 { memoIDs.insert(memo.id) } else { memoIDs.remove(memo.id) }
                })) { Text(memo.body).lineLimit(5).help(memo.body) }
            }
            if let error = model.message {
                MeetingWarningLabel(message: error, tone: .danger)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    clearMemosButton
                    Spacer(minLength: 8)
                    memoConfirmButtons
                }
                VStack(alignment: .leading, spacing: 8) {
                    clearMemosButton
                    HStack(spacing: 8) {
                        Spacer(minLength: 0)
                        memoConfirmButtons
                    }
                }
            }
        }.padding(20).frame(minWidth: 420, idealWidth: 560, maxWidth: 680, minHeight: 380, idealHeight: 440, maxHeight: 560)
    }
    private var clearMemosButton: some View {
        Button("선택 해제") { memoIDs = [] }
            .worklogHelp("선택한 메모 모두 해제")
    }
    @ViewBuilder private var memoConfirmButtons: some View {
        Button("취소") { showingMemoPicker = false }.keyboardShortcut(.cancelAction)
            .worklogHelp("메모 선택 취소", keys: "Esc")
        Button("선택 저장") {
            guard !worklogHasMarkedText else { return }
            if model.linkMemos(Array(memoIDs).sorted()) { showingMemoPicker = false }
        }.keyboardShortcut(.defaultAction)
            .worklogHelp("선택한 메모를 요약 대상으로 저장", keys: "Return")
    }
    private func exportMeeting() {
        guard model.save(), let meeting = model.selected else { return }
        let panel = NSSavePanel(); panel.allowedContentTypes = [.plainText]; panel.nameFieldStringValue = "회의록-\(meeting.workDate.iso).txt"
        let content = "\(meeting.title)\n\(meeting.workDate.iso)\n\n[요약 초안]\n\(meeting.summary?.content ?? "")\n\n[회의 전사]\n\(meeting.transcript)\n\n[직접 메모]\n\(meeting.notes)\n\n[선택한 메모]\n" + meeting.memoSnapshots.map(\.body).joined(separator: "\n\n")
        panel.begin { result in
            guard result == .OK, let url = panel.url else { return }
            do { try content.write(to: url, atomically: true, encoding: .utf8) } catch { model.show(error) }
        }
    }
    private func exportAudio(_ url: URL) {
        let panel = NSSavePanel(); panel.allowedContentTypes = [.mpeg4Audio]; panel.nameFieldStringValue = "회의녹음.m4a"
        panel.begin { result in
            guard result == .OK, let destination = panel.url else { return }
            do { try FileManager.default.copyItem(at: url, to: destination) } catch { model.show(error) }
        }
    }
}

// MARK: Library

/// Search, trash switch, filters and a month-grouped list. Rows show what each meeting already has.
private struct MeetingLibraryView: View {
    @Bindable var model: MeetingsModel

    var body: some View {
        let rows = model.visibleRows
        VStack(alignment: .leading, spacing: 10) {
            MeetingDuePresets(model: model)
            TextField("회의록 검색", text: $model.query).textFieldStyle(.roundedBorder)
            Picker("회의록 보관함", selection: $model.showingDeleted) {
                Text("회의록").tag(false)
                Text("휴지통").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            filters
            if rows.isEmpty {
                ContentUnavailableView {
                    Label(emptyTitle, systemImage: model.query.isEmpty && activeFilterCount == 0 ? "tray" : "magnifyingglass")
                } description: {
                    Text(emptyDetail)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: Binding<String?>(get: { model.selected?.id }, set: { if let id = $0 { model.select(id) } })) {
                    ForEach(monthGroups(rows), id: \.title) { group in
                        Section(group.title) {
                            ForEach(group.rows, id: \.id) { meeting in
                                MeetingLibraryRow(meeting: meeting, calendar: model.calendar).tag(meeting.id)
                            }
                        }
                    }
                }.listStyle(.inset)
            }
            Text("\(model.showingDeleted ? "휴지통" : "회의록") \(rows.count)개")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(12)
    }

    private var activeFilterCount: Int {
        [!model.filterProjectID.isEmpty, !model.filterTagID.isEmpty, model.filterStart != nil, model.oldestFirst].filter { $0 }.count
    }

    private var filters: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 8) {
                Picker("프로젝트", selection: $model.filterProjectID) {
                    Text("모든 프로젝트").tag("")
                    ForEach(model.projects) { Text($0.name + ($0.archivedAt == nil ? "" : " · 보관됨")).tag($0.id) }
                }
                Picker("태그", selection: $model.filterTagID) {
                    Text("모든 태그").tag("")
                    ForEach(model.tags) { Text($0.name).tag($0.id) }
                }
                Toggle("날짜 범위", isOn: Binding(get: { model.filterStart != nil }, set: {
                    model.filterStart = $0 ? model.workDate : nil; model.filterEnd = $0 ? model.workDate : nil
                }))
                if let start = model.filterStart, let end = model.filterEnd {
                    WorkDatePicker(title: "시작", value: Binding(get: { model.filterStart ?? start }, set: { model.filterStart = $0 }), calendar: model.calendar)
                    WorkDatePicker(title: "종료", value: Binding(get: { model.filterEnd ?? end }, set: { model.filterEnd = $0 }), calendar: model.calendar)
                }
                Toggle("오래된 날짜부터", isOn: $model.oldestFirst)
                if activeFilterCount > 0 {
                    Button("필터 해제") {
                        model.filterProjectID = ""; model.filterTagID = ""
                        model.filterStart = nil; model.filterEnd = nil; model.oldestFirst = false
                    }
                }
            }.padding(.top, 6)
        } label: {
            HStack(spacing: 6) {
                Text("분류·기간·정렬")
                if activeFilterCount > 0 {
                    StatusBadge(label: "\(activeFilterCount)개 적용", systemImage: "line.3.horizontal.decrease.circle", tone: .info)
                }
            }
        }
    }

    private var emptyTitle: String {
        if !model.query.isEmpty || activeFilterCount > 0 { return "일치하는 회의록 없음" }
        return model.showingDeleted ? "휴지통이 비어 있습니다" : "회의록이 없습니다"
    }

    private var emptyDetail: String {
        if !model.query.isEmpty || activeFilterCount > 0 { return "검색어나 분류·기간 필터를 바꿔 보세요." }
        return model.showingDeleted ? "삭제한 회의록은 여기에서 복원할 수 있습니다." : "도구 막대의 ‘새 회의’로 회의록을 만드세요."
    }

    private struct MonthGroup { let title: String; let rows: [Meeting] }

    /// Keeps the list order and starts a section whenever the month changes.
    private func monthGroups(_ rows: [Meeting]) -> [MonthGroup] {
        var groups: [MonthGroup] = []
        for meeting in rows {
            let title = "\(meeting.workDate.year)년 \(meeting.workDate.month)월"
            if let last = groups.last, last.title == title {
                groups[groups.count - 1] = MonthGroup(title: title, rows: last.rows + [meeting])
            } else if let index = groups.firstIndex(where: { $0.title == title }) {
                // Non-contiguous months (custom order) still get a unique section.
                groups[index] = MonthGroup(title: title, rows: groups[index].rows + [meeting])
            } else {
                groups.append(MonthGroup(title: title, rows: [meeting]))
            }
        }
        return groups
    }
}

private struct MeetingLibraryRow: View {
    let meeting: Meeting
    let calendar: WorkCalendar

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(meeting.title.isEmpty ? "제목 없음" : meeting.title).fontWeight(.medium).lineLimit(2)
            HStack(spacing: 6) {
                Text(KoreanDateLabel.monthDayWeekday(meeting.workDate, calendar: calendar))
                if hasTranscript {
                    Image(systemName: "waveform").accessibilityLabel("전사 있음").help("전사 있음")
                }
                if meeting.summary != nil {
                    Image(systemName: "list.bullet.rectangle").accessibilityLabel("요약 있음").help("요약 있음")
                }
                if !meeting.localOnly {
                    Image(systemName: "sparkles").accessibilityLabel("AI 요약 허용").help("AI 요약 허용")
                }
            }.font(.caption).foregroundStyle(.secondary)
            if meeting.isSummaryStale {
                MeetingWarningLabel(message: "원문 변경 · 요약 갱신 필요")
            } else if let preview {
                Text(preview).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.vertical, 3)
        .help(meeting.title)
    }

    private var hasTranscript: Bool {
        meeting.activeTranscriptRunID != nil || !meeting.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// First non-empty line of the summary, notes or transcript.
    private var preview: String? {
        for text in [meeting.summary?.content, meeting.notes, meeting.transcript] {
            if let line = text?.split(whereSeparator: \.isNewline).lazy
                .map({ $0.trimmingCharacters(in: .whitespaces) }).first(where: { !$0.isEmpty }) {
                return line.hasPrefix("#") ? String(line.drop { $0 == "#" || $0 == " " }) : line
            }
        }
        return nil
    }
}

enum MeetingTimeText {
    static func duration(_ value: Double) -> String {
        let seconds = Int(max(0, value.isFinite ? value : 0))
        return seconds >= 3_600 ? String(format: "%d:%02d:%02d", seconds / 3_600, seconds / 60 % 60, seconds % 60) : String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}
#endif
