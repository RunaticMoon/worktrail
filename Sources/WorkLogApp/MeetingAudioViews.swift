#if os(macOS)
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WorkLogCore

/// Warning/error text for the meeting flow: the icon honors increased contrast
/// while the text always carries the meaning without relying on color alone.
struct MeetingWarningLabel: View {
    let message: String
    var tone: StatusTone = .warning
    var font: Font = .caption
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Label {
            Text(message).foregroundStyle(WorkLogTheme.text)
        } icon: {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(contrast == .increased ? WorkLogTheme.text : tone.color)
                .accessibilityHidden(true)
        }
        .font(font)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct MeetingAudioControlsView: View {
    @Bindable var model: MeetingsModel
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var showingSettings = false
    @State private var showingModels = false
    var body: some View {
        GroupBox("녹음") {
            VStack(alignment: .leading, spacing: 12) {
                if model.audio.isRecovering { ProgressView("보관한 녹음 복구 정보를 확인하는 중…") }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { primaryControls }
                    VStack(alignment: .leading, spacing: 8) { primaryControls }
                }
                if model.isImporting {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small).accessibilityHidden(true)
                            Text("음성 파일 처리 중…").font(.callout).fixedSize(horizontal: false, vertical: true)
                            Button("가져오기 취소") { model.cancelTranscription() }
                                .worklogHelp("진행 중인 음성 파일 가져오기 취소")
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small).accessibilityHidden(true)
                                Text("음성 파일 처리 중…").font(.callout).fixedSize(horizontal: false, vertical: true)
                            }
                            Button("가져오기 취소") { model.cancelTranscription() }
                                .worklogHelp("진행 중인 음성 파일 가져오기 취소")
                        }
                    }
                }
                if model.audio.isCapturing {
                    HStack(spacing: 16) {
                        level("마이크/현장", value: model.audio.levels["microphone"] ?? 0)
                        if model.audio.online { level("회의 앱", value: model.audio.levels["system"] ?? 0) }
                    }
                }
                if let value = model.audio.captureMessage { Text(value).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                if model.audio.isSavePending {
                    Button("저장 재시도") { _ = model.audio.retrySaving(); model.refreshAudio() }
                        .disabled(model.audio.isCapturing)
                        .worklogHelp("저장하지 못한 녹음 원본을 다시 저장합니다.")
                }
                if model.audio.isFinalizing {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small).accessibilityHidden(true)
                            Text("원본으로 정밀 처리 중…").fixedSize(horizontal: false, vertical: true)
                            Button("정밀 처리 중지") { model.audio.cancelFinalization() }
                                .worklogHelp("진행 중인 정밀 전사·화자 구분 중지")
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small).accessibilityHidden(true)
                                Text("원본으로 정밀 처리 중…").fixedSize(horizontal: false, vertical: true)
                            }
                            Button("정밀 처리 중지") { model.audio.cancelFinalization() }
                                .worklogHelp("진행 중인 정밀 전사·화자 구분 중지")
                        }
                    }
                }
                if let value = model.audio.finalMessage { Text(value).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                if !missingModels.isEmpty {
                    Label("준비되지 않은 모델: \(missingModels.map(\.modelName).joined(separator: ", ")) · 녹음은 할 수 있고, 전사는 아래 ‘로컬 모델 준비’에서 모델을 받은 뒤 실행됩니다.", systemImage: "arrow.down.circle")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                DisclosureGroup(isExpanded: $showingSettings) {
                    MeetingCaptureSettingsView(audio: model.audio).padding(.top, 6)
                } label: {
                    HStack(spacing: 6) {
                        Text("녹음 설정")
                        Text(settingsSummary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            .help(settingsSummary)
                    }
                }
                DisclosureGroup(isExpanded: $showingModels) {
                    MeetingModelPreparationView(model: model).padding(.top, 6)
                } label: {
                    HStack(spacing: 6) {
                        Text("로컬 모델 준비")
                        Text("정밀 전사 · \(model.audio.finalModelRole.modelName)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            .help("정밀 전사 · \(model.audio.finalModelRole.modelName)")
                    }
                }
                Text("화면을 이동해도 녹음은 시작한 회의에 계속 저장됩니다. 녹음 원본은 명시적으로 삭제할 때까지 보관하며 일반 백업에는 포함되지 않습니다.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(6).frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear {
            // Open the settings when recording cannot start as configured.
            if model.audio.microphoneID.isEmpty || (model.audio.online && model.audio.applicationPID == 0) { showingSettings = true }
        }
    }
    @ViewBuilder private var primaryControls: some View {
        if model.audio.isCapturing {
            Label("\(model.audio.meetingTitle) · \(MeetingTimeText.duration(model.audio.elapsed))", systemImage: "record.circle")
                .foregroundStyle(contrast == .increased ? WorkLogTheme.text : StatusTone.danger.color)
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("녹음 중 \(model.audio.meetingTitle) · \(MeetingTimeText.duration(model.audio.elapsed))")
            Button("녹음 중지", systemImage: "stop.fill") { model.stopRecording() }
                .buttonStyle(.borderedProminent).tint(.red)
                .disabled(model.audio.phase == .stopping)
                .worklogHelp("현재 회의 녹음 중지")
            if model.selected?.id != model.audio.meetingID, let id = model.audio.meetingID {
                Button("녹음 중인 회의 보기") { model.select(id) }
            }
        } else {
            Button("녹음 시작", systemImage: "mic.fill") { model.startRecording() }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canStartRecording)
                .help("녹음과 실시간 전사 미리보기를 시작합니다.")
            Button("녹음만 시작") { model.startRecording(recordOnly: true) }.disabled(!model.canStartRecording)
                .help("실시간 미리보기 없이 원본만 녹음합니다. 종료 후 정밀 전사를 실행할 수 있습니다.")
            Button("음성 파일 가져오기…", systemImage: "square.and.arrow.down") { importAudio() }
                .disabled(model.audio.isRecovering || model.audio.isFinalizing || model.isImporting || model.selected == nil)
                .worklogHelp("기존 음성 파일을 가져와 로컬에서 전사")
        }
    }
    private var missingModels: [MeetingModelRole] {
        guard !model.audio.isRecovering, !model.audio.models.isPreparing else { return [] }
        let ready = model.audio.models.readyRoles
        return [model.audio.preferences.liveEnabled ? MeetingModelRole.live : nil, model.audio.finalModelRole]
            .compactMap { $0 }.filter { !ready.contains($0) }
    }
    private var settingsSummary: String {
        let device = model.audio.microphones.first { $0.id == model.audio.microphoneID }?.name ?? "마이크 미선택"
        return (model.audio.online ? "온라인 · " : "대면 · ") + device + (model.audio.preferences.liveEnabled ? " · 실시간 미리보기" : "")
    }
    private func level(_ label: String, value: Float) -> some View {
        HStack { Text(label).font(.caption); ProgressView(value: min(1, Double(max(0, value)) * 5)).frame(maxWidth: 130) }
            .accessibilityLabel("\(label) 입력 음량")
    }
    private func importAudio() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.audio]; panel.allowsMultipleSelection = false
        panel.begin { if $0 == .OK, let url = panel.url { model.transcribe(url) } }
    }
}

private struct MeetingCaptureSettingsView: View {
    @Bindable var audio: MeetingRecordingSession
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { captureDeviceControls }
                VStack(alignment: .leading, spacing: 8) { captureDeviceControls }
            }.disabled(audio.isCapturing)
            if audio.online {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { onlineAppControls }
                    VStack(alignment: .leading, spacing: 8) { onlineAppControls }
                }.disabled(audio.isCapturing)
                Text("선택한 앱의 소리와 마이크를 별도 트랙으로 보관합니다. 앱 목록을 열 때 시스템 권한을 요청할 수 있습니다.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Toggle("실시간 전사 미리보기", isOn: $audio.preferences.liveEnabled)
                .disabled(audio.isCapturing && !audio.preferences.liveEnabled)
            if audio.isCapturing { Text("녹음 중 미리보기를 끌 수 있습니다. 다시 켜기는 다음 녹음부터 적용합니다.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            DisclosureGroup("전사 설정") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("녹음 종료 후 정밀 전사와 화자 구분", isOn: $audio.preferences.automaticFinalization)
                    Toggle("무음 구간 감지", isOn: $audio.preferences.vadEnabled)
                    Picker("원본 정리 기준", selection: $audio.preferences.retentionDays) {
                        Text("기한 없음").tag(0)
                        Text("30일").tag(30)
                        Text("90일").tag(90)
                        Text("365일").tag(365)
                    }
                    Text("자동 삭제 없음 · 기간이 지난 원본도 직접 삭제합니다.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Stepper("미리보기 갱신 \(Int(audio.preferences.updateInterval))초", value: $audio.preferences.updateInterval, in: 2...10, step: 1)
                    Stepper("미리보기 문맥 \(Int(audio.preferences.rollingContext))초", value: $audio.preferences.rollingContext, in: 8...12, step: 1)
                    Text("처리 지연이 쌓이면 미리보기를 건너뛰고 종료 후 원본에서 복원합니다. 안정 미리보기도 최종 전사와 다를 수 있습니다.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.padding(.top, 6).disabled(audio.isCapturing)
            }
        }.onChange(of: audio.preferences) { _, _ in audio.savePreferences() }
    }
    @ViewBuilder private var captureDeviceControls: some View {
        Picker("회의 방식", selection: $audio.online) { Text("대면 · 마이크/현장").tag(false); Text("온라인 · 앱 + 마이크").tag(true) }
            .frame(maxWidth: 300)
        Picker("마이크/현장", selection: $audio.microphoneID) {
            Text("장치 선택").tag("")
            ForEach(audio.microphones) { Text($0.name + ($0.isBuiltIn ? " · Mac 내장" : "")).tag($0.id) }
        }.frame(maxWidth: 320)
        Button("장치 새로고침") { audio.refreshMicrophones() }
            .worklogHelp("연결된 마이크 목록 새로고침")
    }
    @ViewBuilder private var onlineAppControls: some View {
        Picker("녹음할 회의 앱", selection: $audio.applicationPID) {
            Text("앱 선택").tag(Int32(0))
            ForEach(audio.applications) { Text($0.name).tag($0.id) }
        }.frame(maxWidth: 380)
        Button("앱 목록 열기…") { Task { await audio.refreshApplications() } }
            .worklogHelp("실행 중인 회의 앱 목록 새로고침")
    }
}

private struct MeetingModelPreparationView: View {
    @Bindable var model: MeetingsModel
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("정밀 전사 모델", selection: Binding(get: { model.audio.finalModelRole }, set: { model.audio.finalModelRole = $0 })) {
                ForEach(model.audio.availableFinalRoles) { role in
                    Text(role.modelName + (model.audio.models.readyRoles.contains(role) ? "" : " · 준비 필요")).tag(role)
                }
            }
            .frame(maxWidth: 420)
            .disabled(model.audio.isFinalizing)
            Text("녹음 종료 후 원본 전체를 다시 전사하는 모델입니다. Cohere Transcribe 2.0 Nano는 공개 한국어 평가에서 오류율이 더 낮고 빠르지만, 실제 회의 음성에서는 두 모델 결과를 버전으로 비교해 보세요. 실시간 미리보기는 Whisper turbo를 사용합니다.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(MeetingModelRegistry.models, id: \.role) { item in
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: model.audio.models.readyRoles.contains(item.role) ? "checkmark.circle.fill" : "arrow.down.circle")
                        .foregroundStyle(model.audio.models.readyRoles.contains(item.role) ? (contrast == .increased ? WorkLogTheme.text : StatusTone.success.color) : Color.secondary)
                        .accessibilityLabel(model.audio.models.readyRoles.contains(item.role) ? "준비됨" : "준비 필요")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.role.label)
                        Text("다운로드 \(ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file)) · \(item.license) · \(item.revision.prefix(8))")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if item.role == model.audio.models.preparingRole {
                            Text(ModelDownloadProgressText.caption(
                                completed: model.audio.models.progress?.completedBytes ?? 0,
                                total: model.audio.models.progress?.totalBytes ?? item.bytes,
                                bytesPerSecond: model.audio.models.progress?.bytesPerSecond
                            ))
                            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 8)
                    Button(model.audio.models.readyRoles.contains(item.role) ? "검증 / 다시 준비" : "준비") { model.audio.prepare(item.role) }
                        .disabled(model.isBusy)
                        .worklogHelp(model.audio.models.readyRoles.contains(item.role) ? "저장된 \(item.role.label) 모델 검증 또는 다시 준비" : "\(item.role.label) 모델을 내려받아 준비")
                }
            }
            if model.audio.models.isPreparing {
                let fraction = min(1, max(0, model.audio.models.progress?.fraction ?? 0))
                ProgressView(value: fraction)
                    .accessibilityLabel("모델 준비 진행률")
                    .accessibilityValue("\(Int(fraction * 100))%")
                Button("모델 준비 취소") { model.audio.models.cancel() }
                    .worklogHelp("진행 중인 로컬 모델 준비 취소")
            }
            if let text = model.audio.models.message {
                Text(text).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("준비를 누를 때만 Hugging Face에서 고정 버전의 공개 모델을 받습니다. 음성·메모를 보내지 않으며 추론 중 자동 다운로드하지 않습니다.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Whisper: OpenAI / Argmax · Cohere Transcribe: Cohere Labs, FluidInference Core ML 변환 · SpeakerKit: Pyannote/CNRS, WeSpeaker/WeNet, VBx/Brno University of Technology, Argmax Core ML 변환. 모델은 WorkLog에서 변경하지 않았습니다.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { attributionLinks }
                VStack(alignment: .leading, spacing: 4) { attributionLinks }
            }.font(.caption)
        }
    }
    @ViewBuilder private var attributionLinks: some View {
        Link("Argmax SDK 및 고지", destination: URL(string: "https://github.com/argmaxinc/argmax-oss-swift/tree/v1.2.0")!)
        Link("FluidAudio", destination: URL(string: "https://github.com/FluidInference/FluidAudio/tree/v0.18.8")!)
        Link("Cohere 모델 카드", destination: URL(string: "https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano")!)
        Link("화자 모델 출처", destination: URL(string: "https://huggingface.co/argmaxinc/speakerkit-coreml")!)
        Link("CC BY 4.0", destination: URL(string: "https://creativecommons.org/licenses/by/4.0/")!)
    }
}

struct MeetingLiveTranscriptView: View {
    @Bindable var audio: MeetingRecordingSession
    @State private var follow = true
    var body: some View {
        GroupBox("실시간 미리보기 · \(audio.meetingTitle)") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Toggle("최신 내용 따라가기", isOn: $follow)
                    Spacer()
                    Text("최근 200개 구간").font(.caption).foregroundStyle(.secondary)
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(audio.visible.suffix(200))) { segment in
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack {
                                        Text("\(MeetingTimeText.duration(segment.start)) · \(segment.trackID == "system" ? "회의 앱" : "마이크/현장")")
                                        Text(segment.stability == .partial ? "인식 중" : "안정 미리보기")
                                    }.font(.caption).foregroundStyle(.secondary)
                                    Text(segment.text).textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                }.id(segment.id)
                            }
                            Color.clear.frame(height: 1).id("live-end")
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(minHeight: 100, maxHeight: 260)
                        .accessibilityLabel("실시간 미리보기 구간")
                        .onScrollPhaseChange { _, phase in if phase == .interacting { follow = false } }
                        .onChange(of: audio.visible) { _, _ in if follow { proxy.scrollTo("live-end", anchor: .bottom) } }
                        .onChange(of: follow) { _, value in if value { proxy.scrollTo("live-end", anchor: .bottom) } }
                }
                if audio.visible.isEmpty {
                    Text("음성을 기다리는 중입니다. 모델이 없으면 원본만 녹음합니다.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let message = audio.previewMessage {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }.padding(6)
        }
    }
}

struct MeetingRecordingLibraryView: View {
    @Bindable var model: MeetingsModel
    @State private var deleting: MeetingRecording?
    var body: some View {
        GroupBox("보관한 녹음") {
            VStack(alignment: .leading, spacing: 10) {
                if model.recordings.isEmpty {
                    Text("아직 보관한 녹음이 없습니다.").foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(model.recordings) { recording in
                    recordingRow(recording)
                }
            }.padding(6).frame(maxWidth: .infinity, alignment: .leading)
        }
        .confirmationDialog("이 녹음의 원본 음성을 삭제할까요?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("원본 영구 삭제", role: .destructive) {
                if let deleting { model.audio.deleteOriginal(deleting.id); model.refreshAudio() }
                deleting = nil
            }
        } message: { Text("음성 원본은 되돌릴 수 없습니다. 저장된 전사와 메모는 유지됩니다. 필요한 원본은 먼저 내보내세요.") }
    }
    private func recordingRow(_ recording: MeetingRecording) -> some View {
        let tracks = model.tracks.filter { $0.recordingID == recording.id }
        let running = model.audio.isCapturing && model.audio.recordingID == recording.id
        let processing = model.audio.finalRecordingID == recording.id
        let available = tracks.contains { $0.fileState == .available }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(recordingDateLabel(recording.startedAt))
                    .fixedSize(horizontal: false, vertical: true)
                Text(recording.state.meetingLabel).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    recordingActions(recording, available: available, running: running, processing: processing)
                }
                VStack(alignment: .leading, spacing: 8) {
                    recordingActions(recording, available: available, running: running, processing: processing)
                }
            }
            if model.audio.isPastRetention(recording) {
                Text("정리 기준 기간이 지난 원본 · 자동 삭제되지 않습니다.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(tracks) { track in
                Text("\(track.kind == .systemAudio ? "회의 앱" : "마이크/현장 · 가져온 음성") · \(MeetingTimeText.duration(track.duration ?? 0)) · \(track.fileState.meetingLabel)")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if recording.state == .interrupted || tracks.contains(where: { $0.fileState == .missing }) {
                MeetingWarningLabel(message: "중단되었거나 원본을 찾을 수 없습니다. 원본 보관 폴더를 확인한 뒤 처리할 수 있습니다.")
            }
        }.padding(.vertical, 4)
    }
    @ViewBuilder private func recordingActions(_ recording: MeetingRecording, available: Bool, running: Bool, processing: Bool) -> some View {
        Menu("정밀 처리") {
            Button("정밀 전사만 새로 실행") { model.audio.retryFinalization(recording.id, mode: .refinedOnly) }
            Button("정밀 전사 + 화자 분리 (완료 결과 재사용)") { model.audio.retryFinalization(recording.id) }
            Button("저장된 정밀 전사에 화자 분리") { model.audio.retryFinalization(recording.id, mode: .diarizationOnly) }
        }
            .disabled(!available || model.audio.isRecovering || model.audio.isCapturing || model.audio.isFinalizing || model.audio.models.isPreparing || model.selected?.deletedAt != nil)
            .worklogHelp("저장된 녹음을 다시 전사하거나 화자 분리 실행")
        Button("원본 내보내기…") { export(recording) }.disabled(!available || running || model.audio.isRecovering)
            .worklogHelp("원본 음성 파일을 선택한 폴더로 복사")
        Button("원본 삭제", role: .destructive) { deleting = recording }
            .disabled(running || processing || model.audio.isRecovering || model.audio.isFinalizing || recording.state == .discarded)
            .worklogHelp("원본 음성 영구 삭제 확인")
    }
    private func recordingDateLabel(_ date: Date) -> String {
        let day = KoreanDateLabel.monthDayWeekday(model.calendar.workDate(of: date), calendar: model.calendar, includeYear: true)
        let time = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened,
                                                   locale: Locale(identifier: "ko_KR"),
                                                   calendar: model.calendar.calendar,
                                                   timeZone: model.calendar.timeZone))
        return "\(day) \(time)"
    }
    private func export(_ recording: MeetingRecording) {
        let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true
        panel.canCreateDirectories = true; panel.prompt = "이 폴더에 내보내기"
        panel.begin { result in
            guard result == .OK, let directory = panel.url else { return }
            model.audio.exportOriginal(recording.id, to: directory.appendingPathComponent("회의녹음-\(recording.id)", isDirectory: true))
        }
    }
}

struct MeetingTranscriptVersionsView: View {
    @Bindable var model: MeetingsModel
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var confirmingActivation = false
    @State private var activationMeetingID: String?
    @State private var activationRunID: String?
    @State private var editingSegment: MeetingTranscriptSegment?
    @State private var editingSpeaker: MeetingSpeaker?
    @FocusState private var searchFocused: Bool
    var body: some View {
        GroupBox("전사") {
            VStack(alignment: .leading, spacing: 10) {
                if model.runs.isEmpty {
                    Text("녹음이나 파일을 처리하면 전사 버전이 여기에 쌓입니다.").foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else { versionControls }
                if let run = model.viewedRun {
                    HStack(spacing: 6) {
                        if run.id == model.selected?.activeTranscriptRunID {
                            StatusBadge(label: "활성 전사본", systemImage: "checkmark.seal", tone: .success)
                        }
                        StatusBadge(label: "\(run.stage.meetingLabel) · \(run.status.meetingLabel)", systemImage: run.status == .running ? "hourglass" : "doc.text",
                                    tone: run.status == .completed ? .neutral : run.status == .running ? .info : .warning)
                        if let name = meetingModelName(run.modelIdentifier) {
                            StatusBadge(label: name, systemImage: "cpu", tone: .neutral)
                        }
                        Text("\(model.segments.count)개 구간").font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !model.speakers.isEmpty { speakerControls }
                    if let manual = run.manualText {
                        Text(manual).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    transcriptSearch
                    playbackControls
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 2) {
                                let rows = model.filteredSegments
                                ForEach(Array(rows.enumerated()), id: \.element.id) { index, segment in
                                    let continues = index > 0 && rows[index - 1].speakerID == segment.speakerID
                                        && rows[index - 1].trackID == segment.trackID && segment.start - rows[index - 1].end < 30
                                    segmentRow(segment, continuesTurn: continues).id(segment.id)
                                        .padding(.horizontal, 8).padding(.vertical, 5)
                                        .background(model.selectedSegmentID == segment.id ? Color.accentColor.opacity(0.12) : Color.clear,
                                                    in: RoundedRectangle(cornerRadius: WorkLogTheme.rowCornerRadius))
                                        .overlay {
                                            if model.selectedSegmentID == segment.id && contrast == .increased {
                                                RoundedRectangle(cornerRadius: WorkLogTheme.rowCornerRadius)
                                                    .strokeBorder(WorkLogTheme.text, lineWidth: 1)
                                                    .allowsHitTesting(false)
                                            }
                                        }
                                        .padding(.top, continues || index == 0 ? 0 : 8)
                                }
                                if rows.isEmpty, !model.segments.isEmpty {
                                    Text("필터와 일치하는 구간이 없습니다.").foregroundStyle(.secondary).padding(8)
                                }
                            }
                        }.frame(minHeight: 220, maxHeight: 560)
                            .onChange(of: model.selectedSegmentID) { _, id in if let id { proxy.scrollTo(id, anchor: .center) } }
                            .onAppear { if let id = model.selectedSegmentID { proxy.scrollTo(id, anchor: .center) } }
                    }
                    DisclosureGroup("모델 및 버전 정보") {
                        Text("\(run.engine) · \(run.modelIdentifier)\nrevision: \(run.modelRevision ?? "직접 작성")")
                            .font(.caption).textSelection(.enabled)
                    }
                }
                Text("버전을 고르는 것은 비교 화면만 바꿉니다. 활성 전사본 변경은 확인 후 적용하며 이전 버전과 직접 수정 이력은 보존합니다.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }.padding(6).frame(maxWidth: .infinity, alignment: .leading)
        }
        .onChange(of: model.viewedRunID) { _, _ in model.refreshRun() }
        .confirmationDialog("선택한 버전을 활성 전사본으로 사용할까요?", isPresented: $confirmingActivation) {
            Button("활성 전사본으로 사용") {
                if let activationMeetingID, let activationRunID {
                    model.activateViewedRun(confirmedMeetingID: activationMeetingID, confirmedRunID: activationRunID)
                }
            }
        } message: { Text("현재 직접 수정한 전사도 이전 버전으로 남습니다. 회의의 활성 원문과 이후 요약 근거는 선택한 버전으로 바뀝니다.") }
        .sheet(item: $editingSegment) { MeetingSegmentEditor(model: model, segment: $0) }
        .sheet(item: $editingSpeaker) { MeetingSpeakerEditor(model: model, speaker: $0) }
    }
    private var versionControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("전사 버전", selection: $model.viewedRunID) {
                Text("버전 선택").tag(Optional<String>.none)
                ForEach(model.runs) { run in
                    Text("v\(run.version) · \(run.stage.meetingLabel)\(meetingModelName(run.modelIdentifier).map { " · " + $0 } ?? "") · \(run.status.meetingLabel)\(run.id == model.selected?.activeTranscriptRunID ? " · 활성" : "")")
                        .tag(Optional(run.id))
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack { versionActions }
                VStack(alignment: .leading, spacing: 8) { versionActions }
            }
        }
    }
    @ViewBuilder private var versionActions: some View {
            Button("활성 전사본으로 사용…") {
                activationMeetingID = model.selected?.id; activationRunID = model.viewedRunID
                confirmingActivation = true
            }
                .disabled(model.viewedRun == nil || model.viewedRun?.status != .completed || model.viewedRunID == model.selected?.activeTranscriptRunID || model.isSummarizing || model.selected?.deletedAt != nil)
                .worklogHelp("선택한 전사 버전을 회의의 활성 원문으로 사용")
            if let run = model.viewedRun, run.stage == .refined, run.status == .completed, let recordingID = run.recordingID {
                Button("이 버전에 화자 분리") { model.audio.retryFinalization(recordingID, mode: .diarizationOnly, sourceRunID: run.id) }
                    .disabled(model.audio.isFinalizing || model.audio.isCapturing || model.selected?.deletedAt != nil)
                    .worklogHelp("선택한 정밀 전사 버전으로 화자 분리 실행")
            }
            Button("전사 내보내기…") { exportTranscript() }.disabled(model.viewedRun == nil)
                .worklogHelp("선택한 전사 버전을 텍스트 파일로 내보내기")
    }
    private var speakerControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { speakerButtons }
                ScrollView(.horizontal) { HStack(spacing: 8) { speakerButtons } }
            }
            Text("화자 표시는 추정입니다. 목소리 특징만으로 실명이나 동일인을 확정하지 않습니다. 이름을 눌러 바꿀 수 있습니다.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
    @ViewBuilder private var speakerButtons: some View {
        ForEach(model.speakers) { speaker in
            Button { editingSpeaker = speaker } label: {
                HStack(spacing: 5) {
                    Circle().fill(speakerColor(speaker.id)).frame(width: 8, height: 8).accessibilityHidden(true)
                    Text(speaker.displayName)
                    if speaker.isUserEdited { Image(systemName: "pencil").font(.caption2).accessibilityLabel("이름 수정됨") }
                }
            }
            .buttonStyle(.bordered).controlSize(.small)
            .help("\(speaker.displayName) 이름 수정…")
            .accessibilityLabel("\(speaker.displayName) 이름 수정")
            .disabled(model.selected?.deletedAt != nil || model.isSummarizing)
        }
    }
    private func speakerColor(_ id: String?) -> Color {
        guard let id, let index = model.speakers.firstIndex(where: { $0.id == id }) else { return .secondary }
        let palette: [Color] = [.blue, .orange, .green, .purple, .pink, .teal, .brown, .indigo]
        return palette[index % palette.count]
    }
    private func segmentRow(_ segment: MeetingTranscriptSegment, continuesTurn: Bool) -> some View {
        let name = model.speakers.first { $0.id == segment.speakerID }?.displayName ?? (model.speakers.isEmpty ? nil : "화자 미확정")
        let available = model.tracks.first { $0.id == segment.trackID }?.fileState == .available
        let selected = model.selectedSegmentID == segment.id
        let readOnly = model.selected?.deletedAt != nil
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Button {
                model.selectedSegmentID = segment.id; model.audio.play(segment)
            } label: {
                Label(MeetingTimeText.duration(segment.start), systemImage: model.audio.playingSegmentID == segment.id && model.audio.isPlaying ? "speaker.wave.2.fill" : "play.fill")
                    .labelStyle(.titleAndIcon).monospacedDigit().font(.caption)
            }
            .buttonStyle(.borderless)
            .frame(width: 74, alignment: .leading)
            .disabled(!available)
            .help(available ? "\(MeetingTimeText.duration(segment.start))–\(MeetingTimeText.duration(segment.end)) 재생" : "원본 없음 · 전사 읽기·수정 가능")
            .accessibilityLabel("\(MeetingTimeText.duration(segment.start))부터 \(MeetingTimeText.duration(segment.end))까지 재생")
            VStack(alignment: .leading, spacing: 3) {
                if !continuesTurn || segment.isUserEdited || !segment.isFinal {
                    HStack(spacing: 6) {
                        if let name, !continuesTurn {
                            Text(name).font(.caption.weight(.semibold))
                                .foregroundStyle(contrast == .increased ? WorkLogTheme.text : speakerColor(segment.speakerID))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !segment.isFinal {
                            Text("미확정 구간").font(.caption)
                                .foregroundStyle(contrast == .increased ? WorkLogTheme.text : StatusTone.warning.color)
                                .fixedSize()
                        }
                        if segment.isUserEdited {
                            Text("수정됨").font(.caption).foregroundStyle(.secondary)
                                .fixedSize()
                        }
                    }
                }
                Text(highlighted(segment.text)).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if segment.isUserEdited, selected {
                    DisclosureGroup("모델 원문") { Text(segment.originalText).font(.caption).textSelection(.enabled) }
                }
                if selected {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            Button("업무 연결…") { model.reviewTask(text: segment.text, key: "segment:\(segment.id)", segment: segment) }
                                .disabled(readOnly)
                                .worklogHelp("선택한 전사 구간으로 업무 연결 검토")
                            Button("수정…") { editingSegment = segment }
                                .disabled(readOnly || model.isSummarizing || model.viewedRun?.status == .running)
                                .worklogHelp("선택한 전사 구간 수정")
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Button("업무 연결…") { model.reviewTask(text: segment.text, key: "segment:\(segment.id)", segment: segment) }
                                .disabled(readOnly)
                                .worklogHelp("선택한 전사 구간으로 업무 연결 검토")
                            Button("수정…") { editingSegment = segment }
                                .disabled(readOnly || model.isSummarizing || model.viewedRun?.status == .running)
                                .worklogHelp("선택한 전사 구간 수정")
                        }
                    }.controlSize(.small)
                }
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { model.selectedSegmentID = segment.id })
        .contextMenu {
            Button("이 구간 재생") { model.selectedSegmentID = segment.id; model.audio.play(segment) }.disabled(!available)
            Button("업무 연결…") { model.reviewTask(text: segment.text, key: "segment:\(segment.id)", segment: segment) }.disabled(readOnly)
            Button("수정…") { model.selectedSegmentID = segment.id; editingSegment = segment }
                .disabled(readOnly || model.isSummarizing || model.viewedRun?.status == .running)
            Button("텍스트 복사") {
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(segment.text, forType: .string)
            }
        }
        .accessibilityAction(named: "업무 연결") { model.reviewTask(text: segment.text, key: "segment:\(segment.id)", segment: segment) }
        .accessibilityAction(named: "구간 수정") { model.selectedSegmentID = segment.id; editingSegment = segment }
    }
    private var transcriptSearch: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    searchField
                    searchControls
                }
                VStack(alignment: .leading, spacing: 6) {
                    searchField
                    HStack(spacing: 8) { searchControls }
                }
            }
            DisclosureGroup("구간 필터") {
                Picker("화자", selection: Binding(get: { model.segmentFilter.speakerID ?? "" }, set: { model.segmentFilter.speakerID = $0.isEmpty ? nil : $0 })) {
                    Text("모든 화자").tag("")
                    ForEach(model.speakers) { Text($0.displayName).tag($0.id) }
                }
                Toggle("화자 미확인만", isOn: $model.segmentFilter.unknownSpeakerOnly)
                Toggle("미확정 구간만", isOn: $model.segmentFilter.unconfirmedOnly)
                Toggle("수정한 구간만", isOn: $model.segmentFilter.editedOnly)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { segmentBoundFields }
                    VStack(alignment: .leading, spacing: 6) { segmentBoundFields }
                }
                Button("필터 해제") { model.segmentFilter = MeetingSegmentFilter() }
                    .worklogHelp("전사 구간 필터 초기화")
            }
        }
    }
    private var searchField: some View {
        TextField("전사에서 찾기 (⌘F)", text: $model.segmentFilter.query).focused($searchFocused)
            .textFieldStyle(.roundedBorder)
            .frame(minWidth: 180)
            .accessibilityLabel("전사에서 찾기")
    }
    @ViewBuilder private var searchControls: some View {
        Button("찾기") { searchFocused = true }.keyboardShortcut("f", modifiers: .command)
            .worklogHelp("전사에서 찾기", keys: "⌘F")
        Button("이전", systemImage: "chevron.up") { moveResult(-1) }.keyboardShortcut("g", modifiers: [.command, .shift])
            .labelStyle(.iconOnly).accessibilityLabel("이전 검색 결과").help("이전 결과 ⇧⌘G")
        Button("다음", systemImage: "chevron.down") { moveResult(1) }.keyboardShortcut("g", modifiers: .command)
            .labelStyle(.iconOnly).accessibilityLabel("다음 검색 결과").help("다음 결과 ⌘G")
        Text("\(model.filteredSegments.count)개").font(.caption).monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
    }
    @ViewBuilder private var segmentBoundFields: some View {
        TextField("시작 초 (선택)", value: $model.segmentFilter.start, format: .number)
            .accessibilityLabel("구간 시작 초")
        TextField("종료 초 (선택)", value: $model.segmentFilter.end, format: .number)
            .accessibilityLabel("구간 종료 초")
    }
    @ViewBuilder private var playbackControls: some View {
        if let message = model.audio.playbackMessage {
            Text(message).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if model.audio.playingSegmentID != nil {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { playbackButtons }
                VStack(alignment: .leading, spacing: 6) { playbackButtons }
            }
            HStack {
                Picker("배속", selection: Binding(get: { model.audio.playbackRate }, set: { model.audio.playbackRate = $0 })) {
                    Text("0.75×").tag(Float(0.75)); Text("1×").tag(Float(1)); Text("1.25×").tag(Float(1.25)); Text("1.5×").tag(Float(1.5)); Text("2×").tag(Float(2))
                }.frame(maxWidth: 100)
                Text(MeetingTimeText.duration(model.audio.playbackPosition)).monospacedDigit()
            }
            if let range = model.audio.playbackRange, range.upperBound > range.lowerBound {
                Slider(value: Binding(get: { min(max(model.audio.playbackPosition, range.lowerBound), range.upperBound) },
                                      set: { model.audio.seekPlayback(to: $0) }), in: range)
                    .accessibilityLabel("구간 재생 위치")
                    .accessibilityValue("\(MeetingTimeText.duration(range.lowerBound)) ~ \(MeetingTimeText.duration(range.upperBound))")
                Text("재생 구간 \(MeetingTimeText.duration(range.lowerBound)) ~ \(MeetingTimeText.duration(range.upperBound)) 안에서만 이동합니다.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("구간 버튼으로 재생하면 끝에서 멈춥니다. 정지하거나 다른 회의로 이동하면 재생을 종료합니다.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
    @ViewBuilder private var playbackButtons: some View {
        Button(model.audio.isPlaying ? "일시정지" : "재생") { model.audio.togglePlayback() }.keyboardShortcut("p", modifiers: [.command, .option])
            .worklogHelp(model.audio.isPlaying ? "재생 일시정지" : "선택한 구간 재생", keys: "⌥⌘P")
        Button("정지") { model.audio.stopPlayback() }
            .worklogHelp("구간 재생 정지")
        Button("−5초") { model.audio.skipPlayback(-5) }
            .worklogHelp("5초 뒤로 이동")
        Button("+5초") { model.audio.skipPlayback(5) }
            .worklogHelp("5초 앞으로 이동")
    }
    private func moveResult(_ direction: Int) {
        let rows = model.filteredSegments
        guard !rows.isEmpty else { return }
        let current = rows.firstIndex { $0.id == model.selectedSegmentID } ?? (direction > 0 ? -1 : 0)
        model.selectedSegmentID = rows[(current + direction + rows.count) % rows.count].id
    }
    private func highlighted(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        guard !model.segmentFilter.query.isEmpty else { return result }
        var rest = result.startIndex..<result.endIndex
        while let range = result[rest].range(of: model.segmentFilter.query, options: .caseInsensitive) {
            result[range].backgroundColor = .yellow.opacity(0.35)
            guard range.upperBound < result.endIndex else { break }
            rest = range.upperBound..<result.endIndex
        }
        return result
    }
    private func exportTranscript() {
        guard let id = model.viewedRunID else { return }
        do {
            let content = try model.audio.store.renderedTranscript(runID: id)
            let panel = NSSavePanel(); panel.allowedContentTypes = [.plainText]
            panel.nameFieldStringValue = "회의전사-v\(model.viewedRun?.version ?? 0).txt"
            panel.begin { result in
                guard result == .OK, let url = panel.url else { return }
                do { try content.write(to: url, atomically: true, encoding: .utf8) } catch { model.show(error) }
            }
        } catch { model.show(error) }
    }
}

private struct MeetingSegmentEditor: View {
    @Bindable var model: MeetingsModel
    let segment: MeetingTranscriptSegment
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var speakerID: String
    init(model: MeetingsModel, segment: MeetingTranscriptSegment) {
        self.model = model; self.segment = segment
        _text = State(initialValue: segment.text); _speakerID = State(initialValue: segment.speakerID ?? "")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("전사 구간 수정 · \(MeetingTimeText.duration(segment.start))").font(.headline)
            TextEditor(text: $text).frame(minHeight: 180).accessibilityLabel("수정할 전사 구간")
            Picker("화자", selection: $speakerID) {
                Text("미확정").tag("")
                ForEach(model.speakers) { Text($0.displayName).tag($0.id) }
            }
            Text("모델 원문과 기존 수정 이력은 유지됩니다.").font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let message = model.message {
                Text(message).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("취소") { dismiss() }.keyboardShortcut(.cancelAction)
                    .worklogHelp("전사 구간 수정 취소", keys: "Esc")
                Spacer()
                Button("수정 저장") {
                    guard !worklogHasMarkedText else { return }
                    if model.editSegment(segment, text: text, speakerID: speakerID.isEmpty ? nil : speakerID) { dismiss() }
                }
                    .keyboardShortcut(.defaultAction)
                    .worklogHelp("전사 구간 수정 저장", keys: "Return")
            }
        }.padding(20).frame(minWidth: 380, idealWidth: 560, maxWidth: 680)
    }
}

private struct MeetingSpeakerEditor: View {
    @Bindable var model: MeetingsModel
    let speaker: MeetingSpeaker
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    init(model: MeetingsModel, speaker: MeetingSpeaker) { self.model = model; self.speaker = speaker; _name = State(initialValue: speaker.displayName) }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("이 전사 버전의 화자 이름 수정").font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            TextField("표시 이름", text: $name)
            if let message = model.message {
                Text(message).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("취소") { dismiss() }.keyboardShortcut(.cancelAction)
                    .worklogHelp("화자 이름 수정 취소", keys: "Esc")
                Spacer()
                Button("이름 저장") {
                    guard !worklogHasMarkedText else { return }
                    if model.renameSpeaker(speaker, name: name) { dismiss() }
                }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).keyboardShortcut(.defaultAction)
                    .worklogHelp("화자 이름 저장", keys: "Return")
            }
        }.padding(20).frame(minWidth: 320, idealWidth: 420, maxWidth: 560)
    }
}

/// Short model name for run labels; nil for manual or imported text.
private func meetingModelName(_ identifier: String) -> String? {
    let id = identifier.lowercased()
    if id.contains("cohere") { return "Cohere Nano" }
    if id.contains("turbo") { return "Whisper turbo" }
    if id.contains("whisper") { return "Whisper large-v3" }
    return nil
}
private extension MeetingRecordingState {
    var meetingLabel: String { switch self { case .recording: "녹음 중"; case .paused: "일시 정지"; case .completed: "보관됨"; case .interrupted: "중단 복구"; case .failed: "처리 실패"; case .discarded: "원본 삭제됨" } }
}
private extension MeetingTrackFileState {
    var meetingLabel: String { switch self { case .pending: "준비 중"; case .writing: "저장 중"; case .available: "원본 있음"; case .needsRecovery: "복구 필요"; case .missing: "원본 없음"; case .deleted: "삭제됨" } }
}
private extension MeetingTranscriptStage {
    var meetingLabel: String { switch self { case .live: "실시간 미리보기"; case .refined: "정밀 전사"; case .diarized: "화자 구분"; case .manual: "직접 수정"; case .imported: "가져온 전사" } }
}
private extension MeetingTranscriptRunStatus {
    var meetingLabel: String { switch self { case .running: "처리 중"; case .completed: "완료"; case .failed: "실패 · 부분 보존"; case .cancelled: "취소 · 부분 보존"; case .interrupted: "중단 · 부분 보존" } }
}
#endif
