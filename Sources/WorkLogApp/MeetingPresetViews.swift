#if os(macOS)
import AppKit
import SwiftUI
import WorkLogCore

/// Toolbar entry: one click creates today's meeting from a preset and starts recording.
struct MeetingPresetMenu: View {
    @Bindable var model: MeetingsModel
    @Binding var showingManager: Bool

    var body: some View {
        Menu {
            Section("바로 녹음 시작") {
                ForEach(model.presets) { preset in
                    Button(preset.name, systemImage: "record.circle") { model.startPreset(preset.id) }
                        .disabled(!model.canStartPreset)
                }
            }
            Button("새 프리셋…") { model.presetEditor = MeetingPresetEditorRequest(id: nil) }
            Button("현재 회의로 프리셋 만들기…") { model.makePresetFromSelected() }
                .disabled(model.selected == nil || model.selected?.deletedAt != nil)
            Button("프리셋 관리…") { showingManager = true }.disabled(model.presets.isEmpty)
        } label: {
            Label("회의 프리셋", systemImage: "list.star")
        }
        .worklogHelp("저장한 회의로 바로 시작하거나 프리셋 관리")
    }
}

/// Presets whose scheduled time is now (from 10 minutes before the start until the end).
struct MeetingDuePresets: View {
    @Bindable var model: MeetingsModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            let due = model.duePresets(at: model.now)
            if !due.isEmpty && !model.audio.isCapturing {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(due) { preset in
                        VStack(alignment: .leading, spacing: 6) {
                            Label("지금 회의 · \(preset.schedule?.timeLabel ?? "")", systemImage: "clock")
                                .font(.caption).foregroundStyle(.secondary)
                            Text(preset.name).fontWeight(.semibold).lineLimit(2)
                            Button("녹음 시작", systemImage: "mic.fill") { model.startPreset(preset.id) }
                                .buttonStyle(.borderedProminent).disabled(!model.canStartPreset)
                                .worklogHelp("‘\(preset.name)’ 회의록을 만들고 바로 녹음 시작")
                        }
                    }
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(WorkLogTheme.accentSoft, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityIdentifier("meeting.due-presets")
            }
        }
    }
}

struct MeetingPresetManager: View {
    @Bindable var model: MeetingsModel
    @Environment(\.dismiss) private var dismiss
    @State private var editing: MeetingPresetEditorRequest?
    @State private var deleting: MeetingPreset?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("회의 프리셋").font(.headline).accessibilityAddTraits(.isHeader)
            List(model.presets) { preset in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(preset.name).fontWeight(.medium).lineLimit(2)
                        Text(summary(preset)).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button("편집…") {
                        editing = MeetingPresetEditorRequest(id: preset.id, name: preset.name,
                                                             content: preset.content, schedule: preset.schedule)
                    }
                    Button("삭제", role: .destructive) { deleting = preset }
                }.padding(.vertical, 4)
            }
            HStack {
                Button("새 프리셋…", systemImage: "plus") { editing = MeetingPresetEditorRequest(id: nil) }
                Spacer()
                Button("완료") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .buttonStyle(.bordered)
        .padding(20).frame(width: 540, height: 420)
        .sheet(item: $editing) { MeetingPresetEditor(model: model, request: $0) }
        .confirmationDialog("‘\(deleting?.name ?? "")’ 프리셋을 삭제할까요?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("프리셋 삭제", role: .destructive) { if let deleting { model.deletePreset(deleting.id) } }
        } message: { Text("이 프리셋으로 만든 회의록과 녹음은 그대로 남습니다.") }
    }

    private func summary(_ preset: MeetingPreset) -> String {
        var parts = [preset.content.application.map { "온라인 · \($0.name)" } ?? "대면 · 마이크"]
        if let schedule = preset.schedule {
            parts.append("매주 \(schedule.weekdays.map(KoreanDateLabel.weekdayName).joined(separator: "·")) \(schedule.timeLabel)")
        }
        return parts.joined(separator: " · ")
    }
}

struct MeetingPresetEditor: View {
    let model: MeetingsModel
    let request: MeetingPresetEditorRequest
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var content: MeetingPresetContent
    @State private var participants: String
    @State private var isScheduled: Bool
    @State private var weekdays: Set<Int>
    @State private var startMinute: Int
    @State private var duration: Int
    @State private var error: String?
    @FocusState private var nameFocused: Bool

    init(model: MeetingsModel, request: MeetingPresetEditorRequest) {
        self.model = model; self.request = request
        _name = State(initialValue: request.name)
        _content = State(initialValue: request.content)
        _participants = State(initialValue: request.content.participants.joined(separator: ", "))
        _isScheduled = State(initialValue: request.schedule != nil)
        _weekdays = State(initialValue: Set(request.schedule?.weekdays ?? []))
        _startMinute = State(initialValue: request.schedule?.startMinute ?? 600)
        _duration = State(initialValue: request.schedule?.durationMinutes ?? 60)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                Section {
                    TextField("회의 이름", text: $name).focused($nameFocused)
                        .accessibilityIdentifier("meeting-preset.name")
                    Picker("녹음 방식", selection: application) {
                        Text("대면 · 마이크만").tag(MeetingPresetApplication?.none)
                        ForEach(applications, id: \.bundleID) { app in
                            Text("온라인 · \(app.name) + 마이크").tag(MeetingPresetApplication?.some(app))
                        }
                    }
                } header: {
                    Text(request.id == nil ? "새 회의 프리셋" : "회의 프리셋 편집")
                } footer: {
                    Text("온라인 회의는 그 앱을 실행한 상태에서 선택하세요. 시작할 때도 앱이 실행 중이어야 합니다.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    Toggle("정해진 시각에 시작 알림", isOn: $isScheduled)
                    if isScheduled {
                        LabeledContent("반복 요일") {
                            HStack(spacing: 4) {
                                ForEach(1...7, id: \.self) { weekdayButton($0) }
                            }
                        }
                        DatePicker("시작 시각", selection: startTime, displayedComponents: .hourAndMinute)
                            .environment(\.calendar, model.calendar.calendar)
                            .environment(\.timeZone, model.calendar.timeZone)
                            .environment(\.locale, Locale(identifier: "ko_KR"))
                        Picker("길이", selection: $duration) {
                            ForEach(durations, id: \.self) { Text("\($0)분").tag($0) }
                        }
                    }
                } footer: {
                    if isScheduled {
                        Text("알림의 ‘녹음 시작’이나 회의록 화면의 ‘지금 회의’에서 바로 시작합니다. 자동으로 녹음하지는 않습니다.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section("회의록에 미리 넣을 내용") {
                    TextField("참석자 (쉼표로 구분)", text: $participants)
                    TextField("안건", text: $content.agenda, axis: .vertical)
                    if !model.projects.isEmpty {
                        DisclosureGroup("프로젝트 \(content.projectIDs.count)개") {
                            ForEach(model.projects.filter { $0.archivedAt == nil || content.projectIDs.contains($0.id) }) {
                                Toggle($0.name, isOn: membership($0.id, \.projectIDs))
                            }
                        }
                    }
                    if !model.tags.isEmpty {
                        DisclosureGroup("태그 \(content.tagIDs.count)개") {
                            ForEach(model.tags) { Toggle($0.name, isOn: membership($0.id, \.tagIDs)) }
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("메모 서식")
                        TextEditor(text: $content.notes).multilineTextAlignment(.leading)
                            .frame(minHeight: 70).accessibilityLabel("메모 서식")
                    }
                }
            }.formStyle(.grouped)
            if let error {
                InlineNotice(message: error).padding(.horizontal, 20).padding(.bottom, 8)
            }
            HStack {
                Button("취소") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("저장", action: save).keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (isScheduled && weekdays.isEmpty))
            }.padding(20)
        }
        .frame(width: 540, height: 600)
        // A focused form field handles Escape before the cancel button's shortcut does.
        .onExitCommand { dismiss() }
        .onAppear { nameFocused = true }
    }

    /// Selected days use the prominent style so the state does not rest on a faint tint.
    @ViewBuilder private func weekdayButton(_ day: Int) -> some View {
        let isOn = weekdays.contains(day)
        let button = Button(KoreanDateLabel.weekdayName(day)) {
            if isOn { weekdays.remove(day) } else { weekdays.insert(day) }
        }
        .accessibilityLabel("\(KoreanDateLabel.weekdayName(day))요일")
        .accessibilityAddTraits(isOn ? .isSelected : [])
        if isOn { button.buttonStyle(.borderedProminent) } else { button.buttonStyle(.bordered) }
    }
    private var durations: [Int] { Array(Set([15, 30, 45, 60, 90, 120, 180, duration])).sorted() }
    private var application: Binding<MeetingPresetApplication?> {
        Binding(get: { content.application }, set: { content.application = $0 })
    }
    /// Regular running apps, plus the saved one even when it is closed.
    private var applications: [MeetingPresetApplication] {
        var seen = Set<String>()
        let running = NSWorkspace.shared.runningApplications.compactMap { app -> MeetingPresetApplication? in
            guard app.activationPolicy == .regular, let id = app.bundleIdentifier,
                  id != Bundle.main.bundleIdentifier, let name = app.localizedName else { return nil }
            return MeetingPresetApplication(bundleID: id, name: name)
        }
        return ([content.application].compactMap { $0 } + running).filter { seen.insert($0.bundleID).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private var startTime: Binding<Date> {
        let day = model.calendar.startOfDay(model.calendar.workDate(of: model.now))
        let calendar = model.calendar.calendar
        return Binding(get: {
            calendar.date(bySettingHour: startMinute / 60, minute: startMinute % 60, second: 0, of: day) ?? day
        }, set: {
            let parts = calendar.dateComponents([.hour, .minute], from: $0)
            startMinute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        })
    }
    private func membership(_ id: String, _ path: WritableKeyPath<MeetingPresetContent, [String]>) -> Binding<Bool> {
        Binding(get: { content[keyPath: path].contains(id) }, set: { enabled in
            content[keyPath: path].removeAll { $0 == id }
            if enabled { content[keyPath: path].append(id) }
        })
    }
    private func save() {
        guard !worklogHasMarkedText else { return }
        content.participants = participants.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        do {
            try model.savePreset(id: request.id, name: name, content: content, schedule: isScheduled
                ? MeetingPresetSchedule(weekdays: Array(weekdays), startMinute: startMinute, durationMinutes: duration) : nil)
            dismiss()
        } catch { self.error = (error as? WorkLogError)?.localizedDescription ?? "프리셋을 저장하지 못했습니다. 다시 시도하세요." }
    }
}
#endif
