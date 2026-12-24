#if os(macOS)
import SwiftUI
import WorkLogCore

@MainActor
struct SettingsScreen: View {
    var chatGPTLogin: ChatGPTLoginCoordinator? = nil
    @Bindable var model: SettingsModel
    let prompts: PromptSettingsModel
    let onSave: () -> Void
    let onBeginHotkeyRecording: () -> Void
    let onEndHotkeyRecording: () -> Void
    let backups: BackupModel?
    let onOpenBackups: (() -> Void)?
    let activityIntegrations: ActivityIntegrationsModel?
    let onImported: () -> Void
    @Environment(\.hotkeyDiagnostics) private var hotkeyDiagnostics
    @Environment(\.colorSchemeContrast) private var contrast
    @FocusState private var errorFocused: Bool
    @FocusState private var headingFocused: Bool
    @State private var query = ""
    @State private var destination: SettingsDestination = .general
    @State private var promptEditor: PromptEditorSelection?
    @State private var apiKey = ""
    @State private var confirmsDeleteAPIKey = false

    init(chatGPTLogin: ChatGPTLoginCoordinator? = nil, model: SettingsModel, prompts: PromptSettingsModel, onSave: @escaping () -> Void,
         onBeginHotkeyRecording: @escaping () -> Void, onEndHotkeyRecording: @escaping () -> Void,
         backups: BackupModel? = nil, onOpenBackups: (() -> Void)? = nil,
         activityIntegrations: ActivityIntegrationsModel? = nil, onImported: @escaping () -> Void = {}) {
        self.chatGPTLogin = chatGPTLogin
        self.model = model
        self.prompts = prompts
        self.onSave = onSave
        self.onBeginHotkeyRecording = onBeginHotkeyRecording
        self.onEndHotkeyRecording = onEndHotkeyRecording
        self.backups = backups
        self.onOpenBackups = onOpenBackups
        self.activityIntegrations = activityIntegrations
        self.onImported = onImported
    }

    private var matchingDestinations: [SettingsDestination] {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        return SettingsDestination.allCases.filter { item in
            terms.allSatisfy { item.searchText.localizedCaseInsensitiveContains($0) }
        }
    }

    private var mutedText: Color {
        contrast == .increased ? WorkLogTheme.text : WorkLogTheme.muted
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScreenHeader(title: "설정", purpose: "입력부터 AI까지, 내 작업 방식에 맞게")
                .padding(WorkLogTheme.contentInset)
            Divider()
            GeometryReader { geometry in
                let isCompact = geometry.size.width < 680
                let layout = isCompact
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                    : AnyLayout(HStackLayout(alignment: .top, spacing: 0))
                // Keep the form's identity while changing the navigation placement.
                layout {
                    navigationColumn(isCompact: isCompact)
                    navigationDivider(isCompact: isCompact)
                    detail
                }
            }
            Divider()
            footer
        }
        .buttonStyle(.bordered)
        .multilineTextAlignment(.leading)
        .navigationTitle("설정")
        .worklogFocusContent { errorFocused = false; headingFocused = true }
        .onAppear { backups?.load() }
        .onDisappear { apiKey = "" }
        .onChange(of: model.aiConnection.baseURL) { _, _ in apiKey = "" }
        .onChange(of: query) { _, _ in
            if !matchingDestinations.contains(destination), let first = matchingDestinations.first {
                destination = first
            }
        }
        .sheet(item: $promptEditor) { selection in
            PromptEditorView(prompts: prompts, job: selection.job)
        }
    }

    @ViewBuilder private func navigationDivider(isCompact: Bool) -> some View {
        if isCompact {
            VStack(spacing: 0) { Divider() }
        } else {
            HStack(spacing: 0) { Divider() }
        }
    }

    @ViewBuilder private func navigationColumn(isCompact: Bool) -> some View {
        if isCompact {
            compactNavigation
        } else {
            navigation
        }
    }

    private var navigation: some View {
        VStack(alignment: .leading, spacing: 0) {
            navigationSearch
                .padding(12)
            List(selection: Binding<SettingsDestination?>(
                get: { destination },
                set: { if let item = $0 { destination = item } }
            )) {
                ForEach(matchingDestinations) { item in
                    Label(item.title, systemImage: item.symbol)
                        .tag(item)
                        .accessibilityHint(item.subtitle)
                }
            }
            .listStyle(.sidebar)
            .overlay {
                if matchingDestinations.isEmpty {
                    Text("일치하는 설정이 없습니다")
                        .font(.callout).foregroundStyle(mutedText)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.center)
                        .padding(12)
                }
            }
        }
        .frame(minWidth: 188, idealWidth: 208, maxWidth: 240)
        .frame(maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("설정 목차")
    }

    private var navigationSearch: some View {
        TextField("설정 검색", text: $query)
            .textFieldStyle(.roundedBorder)
            .accessibilityLabel("설정 항목 검색")
            .accessibilityHint("단축키, 모델, 백업처럼 바꾸려는 설정을 검색합니다")
            .worklogHelp("단축키, 모델, 백업처럼 바꾸려는 설정 검색")
    }

    private var compactNavigation: some View {
        VStack(alignment: .leading, spacing: 8) {
            navigationSearch
            if !matchingDestinations.isEmpty {
                Picker("설정 항목", selection: $destination) {
                    ForEach(matchingDestinations) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.menu)
                .accessibilityLabel("설정 목차")
                .accessibilityHint(destination.subtitle)
                .worklogHelp("설정 목차 선택")
            }
        }
        .padding(12)
    }

    private var detail: some View {
        ScrollViewReader { proxy in
            Form {
                if !model.errors.isEmpty || model.message != nil {
                    Section {
                        feedback
                    }
                    .id("settings-feedback")
                }
                if matchingDestinations.isEmpty {
                    ContentUnavailableView {
                        Label("검색 결과가 없습니다", systemImage: "magnifyingglass")
                    } description: {
                        Text("단축키, 모델, 백업처럼 바꾸려는 설정을 검색해 보세요.")
                    } actions: {
                        Button("모든 설정 보기") { query = "" }
                            .worklogKeyboardActivation { query = "" }
                            .accessibilityHint("검색어를 지우고 모든 설정을 표시합니다")
                            .worklogHelp("검색어를 지우고 모든 설정 표시")
                    }
                } else {
                    Section {
                        selectedContent
                    } header: {
                        Text(destination.title)
                            .font(.title2.weight(.semibold))
                            .focusable().focused($headingFocused)
                            .accessibilityAddTraits(.isHeader)
                    } footer: {
                        Text(destination.subtitle)
                    }
                    .id("settings-top")
                }
            }
            .formStyle(.grouped)
            .onChange(of: destination) { _, _ in proxy.scrollTo("settings-top", anchor: .top) }
            .onChange(of: model.errors) { _, errors in
                if !errors.isEmpty { proxy.scrollTo("settings-feedback", anchor: .top) }
            }
        }
    }

    @ViewBuilder private var feedback: some View {
        if !model.errors.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Label {
                    Text("설정을 확인하세요").foregroundStyle(WorkLogTheme.text)
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(contrast == .increased ? WorkLogTheme.text : StatusTone.warning.color)
                        .accessibilityHidden(true)
                }
                    .font(.headline)
                    .focusable().focused($errorFocused)
                ForEach(model.errors, id: \.self) { error in
                    Text(error).fixedSize(horizontal: false, vertical: true)
                }
                hint("오류를 고친 뒤 다시 저장하세요. 기존 설정과 단축키는 유지됩니다.")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(contrast == .increased ? Color.clear : StatusTone.warning.color.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                if contrast == .increased {
                    RoundedRectangle(cornerRadius: 10).stroke(WorkLogTheme.text, lineWidth: 1)
                }
            }
        }
        if let message = model.message { InlineNotice(message: message) }
    }

    private var footer: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                revertButton.fixedSize()
                Spacer(minLength: 8)
                if model.hasChanges {
                    Text("저장하지 않은 변경사항")
                        .font(.caption).foregroundStyle(mutedText)
                        .fixedSize()
                }
                saveButton.fixedSize()
            }
            VStack(alignment: .leading, spacing: 8) {
                if model.hasChanges {
                    Text("저장하지 않은 변경사항")
                        .font(.caption).foregroundStyle(mutedText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    revertButton
                    saveButton
                }
            }
        }
        .padding(WorkLogTheme.cardInset)
    }

    private var revertButton: some View {
        Button("변경 되돌리기") { model.reset() }
            .worklogKeyboardActivation { model.reset() }.disabled(!model.hasChanges)
            .focusable()
            .accessibilityHint("저장하지 않은 변경사항을 마지막 저장 설정으로 되돌립니다")
            .worklogHelp("마지막 저장 설정으로 되돌리기")
    }

    private var saveButton: some View {
        Button(action: save) { ShortcutLabel(title: "설정 저장", keys: "⌘S") }
            .buttonStyle(.borderedProminent)
            .worklogKeyboardActivation(save)
            .keyboardShortcut("s", modifiers: .command).disabled(!model.hasChanges)
            .focusable()
            .accessibilityHint("설정을 검증하고 저장합니다. 단축키 변경은 저장 후 적용됩니다")
            .worklogHelp("설정 검증 후 저장 · 단축키 적용", keys: "⌘S")
    }

    private func save() { onSave(); errorFocused = !model.errors.isEmpty }

    @ViewBuilder private var selectedContent: some View {
        switch destination {
        case .general: generalSection
        case .shortcuts: shortcutsSection
        case .aiConnection: aiConnectionSection
        case .aiTasks: aiTasksSection
        case .integrations:
            if let activityIntegrations { ActivityIntegrationSettingsView(model: activityIntegrations, onImported: onImported) }
        case .backups: backupSection
        case .secret: secretSection
        case .reminders: reminderSection
        case .updates: UpdateSettingsSection()
        case .diagnostics: DiagnosticSettingsSection()
        }
    }

    private var generalSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            field("기본 입력 유형") {
                Picker("기본 입력 유형", selection: $model.defaultCaptureKind) {
                    Text("메모").tag(CaptureKind.memo)
                    Text("업무").tag(CaptureKind.task)
                    Text("Secret").tag(CaptureKind.secret)
                }
                .labelsHidden().pickerStyle(.menu)
                .frame(maxWidth: 280, alignment: .leading)
                .accessibilityLabel("기본 입력 유형")
                .accessibilityHint("빠른 입력을 열 때 처음 표시할 유형입니다")
                .worklogHelp("빠른 입력을 열 때 처음 표시할 입력 유형")
            }
            hint("빠른 입력을 열 때 처음 표시할 유형입니다.")
            hint("Secret을 선택하면 보관함의 새 항목을 엽니다. 잠금 상태에서는 기기 인증이 필요합니다.")
        }
    }

    private var shortcutsSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                hotkeyRow(.capture, title: "빠른 입력", value: model.draft.captureHotkey, field: .capture)
                Divider()
                hotkeyRow(.search, title: "검색", value: model.draft.searchHotkey, field: .search)
            }
            .frame(maxWidth: 420, alignment: .leading)
            Button("단축키 기본값으로 되돌리기") { model.restoreDefaultHotkeys() }
                .worklogKeyboardActivation { model.restoreDefaultHotkeys() }
                .focusable()
                .accessibilityHint("빠른 입력과 검색 단축키를 기본값으로 되돌립니다. 저장 후 적용됩니다")
                .worklogHelp("빠른 입력·검색 전역 단축키 기본값 복원 · 저장 후 적용")
            hint("조합을 누른 뒤 새 단축키를 입력하세요. 기본값은 빠른 입력 ⌃⌥Space, 검색 ⌃⌥D입니다. 변경은 설정 저장 후 적용됩니다.")
            hint("다른 앱과 충돌해 등록에 실패하면 기존 단축키를 유지합니다.")
            Divider()
            Text("앱 내 단축키").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 12) {
                shortcutRow("프로젝트 화면: 프로젝트 추가 / 업무 화면: 새 업무 / 그 외: 빠른 입력", keys: "⌘N")
                shortcutRow("검색", keys: "⌘F")
                shortcutRow("앱 화면 이동", keys: "⌘1…9")
                shortcutRow("사이드바 / 현재 화면 내용", keys: "⌘0 / ⌘⇧0")
                shortcutRow("이전 / 다음 화면", keys: "⌘⌥← / ⌘⌥→")
                shortcutRow("이전 / 다음 탭", keys: "⌃⇧Tab / ⌃Tab")
                shortcutRow("다음 / 이전 제어", keys: "Tab / ⇧Tab")
                shortcutRow("목록 선택 / 열기", keys: "↑↓ / Return")
                shortcutRow("메모 편집 / 업무 진행 기록", keys: "⌘E")
                shortcutRow("업무 이름 검색", keys: "⌘⌥F")
                shortcutRow("전체 단축키 도움말", keys: "⌘⌥K")
                shortcutRow("입력 저장 / 검색 AI 답변", keys: "⌘↩")
                shortcutRow("본문·설정 저장", keys: "⌘S")
                shortcutRow("후보·시트·패널 닫기", keys: "Esc")
                shortcutRow("보고서 복사", keys: "⇧⌘C")
                shortcutRow("사이드바 접기 / 펼치기", keys: "⌃⌘S")
                shortcutRow("복사 / 붙여넣기 / 실행 취소", keys: "⌘C / ⌘V / ⌘Z")
            }
            hint("단축키는 해당 화면에서 적용됩니다. 입력·검색·오늘 화면에서는 이전·다음 탭으로 이동할 수 있습니다. Return은 텍스트 입력 중 줄바꿈입니다.")
        }
    }

    private func hotkeyRow(_ action: HotkeyAction, title: String, value: String,
                           field: SettingsHotkeyField) -> some View {
        let diagnostic = hotkeyDiagnostics[action] ?? HotkeyDiagnostic()
        let registered = diagnostic.registrationText == "등록됨"
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                HotkeyRecorder(title: title, binding: try? HotkeyBinding(parsing: value), rawValue: value,
                               onRecord: { model.setHotkey($0, for: field) },
                               onBeginRecording: onBeginHotkeyRecording, onEndRecording: onEndHotkeyRecording)
                if registered {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption).foregroundStyle(mutedText)
                        .frame(width: 16, height: 28)
                        .help([diagnostic.registrationText, diagnostic.recentPressText].compactMap { $0 }.joined(separator: " · "))
                        .accessibilityLabel("\(title) 단축키 등록됨")
                }
            }
            if !registered {
                Label(diagnostic.registrationText, systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(mutedText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let failure = diagnostic.lastFailure, failure != diagnostic.registrationText {
                Label {
                    Text("최근 등록 시도 · \(failure)").foregroundStyle(WorkLogTheme.text)
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(contrast == .increased ? WorkLogTheme.text : StatusTone.warning.color)
                        .accessibilityHidden(true)
                }
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func shortcutRow(_ title: String, keys: String) -> some View {
        GridRow {
            Text(title).fixedSize(horizontal: false, vertical: true)
            Text(keys).font(.system(.callout, design: .monospaced)).foregroundStyle(mutedText)
                .fixedSize()
        }
        .accessibilityElement(children: .combine).accessibilityLabel("\(title), \(keys)")
    }

    private var aiConnectionSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Label(model.aiConnectionSummary.title, systemImage: aiStatusSymbol).font(.headline)
                    .foregroundStyle(WorkLogTheme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(model.aiConnectionSummary.title). \(model.aiConnectionSummary.detail)")
                hint(model.aiConnectionSummary.detail)
            }
            Divider()
            Toggle("일반 기록에 AI 사용", isOn: $model.draft.aiEnabled).toggleStyle(.switch)
                .accessibilityHint("켜면 선택한 공급자에 일반 기록을 전송합니다. Secret은 제외합니다.")
                .worklogHelp("일반 기록을 AI 요청에 사용할지 정합니다. Secret은 전송하지 않습니다.")
            hint(SettingsModel.transmissionNotice)
            field("AI 연결 방식") {
                Picker("AI 연결 방식", selection: Binding(get: { model.aiConnection.kind }, set: { model.selectConnection($0); apiKey = "" })) {
                    ForEach(AIConnectionKind.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden().pickerStyle(.menu)
                .accessibilityLabel("AI 연결 방식")
                .worklogHelp("Codex CLI 또는 OpenAI 호환 API 연결 방식 선택")
            }
            if model.aiConnection.kind == .codexCLI {
                field("Codex CLI 실행 파일") {
                    TextField("Codex CLI 실행 파일", text: Binding(get: { model.draft.codexExecutablePath ?? "" },
                        set: { model.draft.codexExecutablePath = $0.isEmpty ? nil : $0 }), prompt: Text("자동 탐색 · ~/.local/bin/codex"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Codex CLI 실행 파일")
                        .accessibilityHint("비워 두면 PATH와 기본 설치 위치에서 찾습니다")
                        .worklogHelp("비워 두면 PATH와 기본 설치 위치에서 Codex CLI를 찾습니다")
                }
                hint("설치된 Codex CLI의 로그인 계정을 사용합니다. 터미널에서 codex login으로 Enterprise 계정에 로그인한 뒤 상태를 확인하세요. WorkLog는 CLI 토큰을 읽거나 복사하지 않습니다.")
                hint("실행 파일 경로를 비워 두면 PATH와 기본 설치 위치에서 찾습니다.")
            } else {
                Button("DeepSeek 기본값 사용") { useDeepSeekPreset() }
                    .worklogKeyboardActivation(useDeepSeekPreset)
                    .focusable()
                    .accessibilityHint("API 주소와 기본 모델을 DeepSeek 기본값으로 채웁니다")
                    .worklogHelp("DeepSeek 호환 API 주소와 기본 모델을 채웁니다")
                field("API 기본 URL") {
                    TextField("API 기본 URL", text: $model.aiConnection.baseURL, prompt: Text("https://api.deepseek.com"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("API 기본 URL")
                        .accessibilityHint("OpenAI 호환 API의 기본 주소입니다")
                        .worklogHelp("OpenAI 호환 API의 기본 주소")
                }
                field("기본 모델") {
                    TextField("기본 모델", text: $model.aiConnection.model, prompt: Text("deepseek-flash"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("기본 모델")
                        .accessibilityHint("작업별 모델을 지정하지 않았을 때 사용할 모델입니다")
                        .worklogHelp("작업별 모델을 지정하지 않았을 때 사용할 기본 모델")
                }
                field("API 키") {
                    SecureField("API 키", text: $apiKey)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("API 키")
                        .accessibilityHint("현재 API 주소의 Keychain 항목에 저장할 키를 입력합니다")
                        .worklogHelp("현재 API 주소의 Keychain에 저장할 API 키")
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { apiKeyActions }
                    VStack(alignment: .leading, spacing: 8) { apiKeyActions }
                }
                .confirmationDialog("저장된 API 키를 삭제할까요?", isPresented: $confirmsDeleteAPIKey) {
                    Button("키 삭제", role: .destructive) { Task { apiKey = ""; await model.deleteAPIKey() } }
                    Button("취소", role: .cancel) {}
                } message: {
                    Text("현재 API 주소에 저장된 키를 macOS Keychain에서 삭제합니다. 다시 사용하려면 키를 새로 입력해 저장해야 합니다.")
                }
                if let message = model.apiKeyMessage {
                    hint(message)
                        .accessibilityLabel("API 키 상태: \(message)")
                }
                hint("키는 입력한 API 주소별로 macOS Keychain에 저장됩니다. 주소를 바꾸면 해당 주소의 키를 따로 저장하세요. 기본 URL 아래 /chat/completions를 사용합니다.")
                hint("DeepSeek 등 OpenAI 호환 API에는 공급자의 API 요금이 적용됩니다. JSON 출력 지원 모델을 선택하세요.")
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { connectionCheckControls }
                VStack(alignment: .leading, spacing: 8) { connectionCheckControls }
            }
            Text(model.accountMessage)
                .font(.callout).foregroundStyle(mutedText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("AI 연결 상태: \(model.accountMessage)")
            if model.hasUnsavedAIConnection { hint("연결 설정을 저장한 뒤 상태 확인과 모델 조회를 실행하세요.") }
        }
    }

    private func useDeepSeekPreset() {
        model.useDeepSeekPreset()
        apiKey = ""
    }

    @ViewBuilder private var connectionCheckControls: some View {
        Button("연결 상태 확인") { Task { await model.checkAccount() } }
            .worklogKeyboardActivation { Task { await model.checkAccount() } }
            .disabled(model.isCheckingAccount).focusable()
            .accessibilityHint("저장한 CLI 로그인 또는 API 연결 상태를 확인합니다")
            .worklogHelp("저장한 CLI 로그인 또는 API 연결 상태 확인")
        if model.isCheckingAccount {
            ProgressView().controlSize(.small).accessibilityLabel("AI 연결 상태 확인 중")
        }
    }

    @ViewBuilder private var apiKeyActions: some View {
        Button("API 키 저장") {
            Task { if await model.saveAPIKey(apiKey) { apiKey = "" } }
        }
        .disabled(apiKey.isEmpty)
        .focusable()
        .worklogKeyboardActivation { Task { if await model.saveAPIKey(apiKey) { apiKey = "" } } }
        .accessibilityHint("입력한 키를 현재 API 주소의 Keychain 항목에 저장합니다")
        .worklogHelp("현재 API 주소의 키를 macOS Keychain에 저장")
        Button("저장된 키 삭제…", role: .destructive) { confirmsDeleteAPIKey = true }
            .focusable()
            .worklogKeyboardActivation { confirmsDeleteAPIKey = true }
            .accessibilityHint("현재 API 주소에 저장된 키를 확인 후 Keychain에서 삭제합니다")
            .worklogHelp("현재 API 주소에 저장된 키를 Keychain에서 삭제")
    }

    private var aiTasksSection: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 10) {
                hint("Codex CLI는 로그인 계정의 모델을, 호환 API는 설정한 기본 모델을 사용합니다. 작업별 모델 선택은 저장 후 다음 AI 작업부터 적용됩니다.")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { modelCatalogControls }
                    VStack(alignment: .leading, spacing: 8) { modelCatalogControls }
                }
                if !model.modelCatalogMessage.isEmpty {
                    hint(model.modelCatalogMessage)
                        .accessibilityLabel("모델 목록 상태: \(model.modelCatalogMessage)")
                }
                Button("작업별 기본값으로 되돌리기") { model.restoreDefaultAIProfiles() }
                    .worklogKeyboardActivation { model.restoreDefaultAIProfiles() }
                    .focusable()
                    .accessibilityHint("모든 작업의 모델과 사고 수준을 기본값으로 되돌립니다. 저장 후 적용됩니다")
                    .worklogHelp("모든 작업의 모델과 사고 수준을 기본값으로 복원 · 저장 후 적용")
            }
            ForEach(AIJobType.allCases, id: \.rawValue) { type in
                aiTaskCard(type)
            }
            hint("명시적인 SKILL.md 파일 경로를 입력하세요. 선택한 스킬의 지침만 읽어 첨부하며 기존 스킬 파일은 수정하지 않습니다.")
            hint("프롬프트 편집 창의 저장은 일반 설정 저장과 별도로 적용됩니다.")
        }
        .task { await model.loadModelsIfNeeded() }
    }

    @ViewBuilder private var modelCatalogControls: some View {
        Button("모델 목록 불러오기") { Task { await model.refreshModels() } }
            .worklogKeyboardActivation { Task { await model.refreshModels() } }
            .disabled(model.isLoadingModels).focusable()
            .accessibilityHint("연결된 AI 공급자에서 사용 가능한 모델 목록을 불러옵니다")
            .worklogHelp("연결된 AI 공급자에서 사용 가능한 모델 목록 조회")
        if model.isLoadingModels {
            ProgressView().controlSize(.small).accessibilityLabel("사용 가능한 모델 확인 중")
        }
    }

    private func aiTaskCard(_ type: AIJobType) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 16) {
                hint(model.defaultProfileDescription(for: type))
                modelPicker(type)
                if model.aiConnection.kind == .openAICompatible {
                    field("모델 직접 지정") {
                        TextField("모델 직접 지정", text: Binding(get: { model.modelSelection(for: type) },
                            set: { model.setModel($0, for: type) }), prompt: Text("비워 두면 API 기본 모델"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel("\(jobTitle(type)) 모델 직접 지정")
                            .accessibilityHint("비워 두면 API 기본 모델을 사용합니다")
                            .worklogHelp("이 작업에 사용할 API 모델 직접 입력 · 비워 두면 기본 모델")
                    }
                }
                effortPicker(type)
                field("추가 스킬") {
                    TextField("추가 스킬", text: Binding(
                        get: { model.skillBinding(for: type) }, set: { model.setSkill($0, for: type) }),
                        prompt: Text("SKILL.md 파일 경로"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("\(jobTitle(type)) 스킬")
                        .accessibilityHint("명시적인 SKILL.md 파일 경로를 입력합니다")
                        .worklogHelp("명시적인 SKILL.md 파일 경로 · 기존 스킬 파일은 수정하지 않습니다")
                }
                if !PromptCatalog.purposes(for: type).isEmpty {
                    Button { promptEditor = PromptEditorSelection(job: type) } label: {
                        Label("프롬프트 편집", systemImage: "square.and.pencil")
                    }
                    .worklogKeyboardActivation { promptEditor = PromptEditorSelection(job: type) }
                    .focusable()
                    .accessibilityLabel("\(jobTitle(type)) 프롬프트 편집")
                    .accessibilityHint("\(jobTitle(type)) 지침과 출력 예시를 편집합니다")
                    .worklogHelp("\(jobTitle(type)) 지침과 출력 예시 편집")
                }
                if let note = PromptCatalog.usageNote(for: type) { hint(note) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Text(jobTitle(type))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private func modelPicker(_ type: AIJobType) -> some View {
        field("모델") {
            Picker("\(jobTitle(type)) 모델", selection: Binding(
                get: { model.modelSelection(for: type) }, set: { model.setModel($0, for: type) })) {
                ForEach(model.modelOptions(for: type), id: \.id) { option in
                    Text(option.title).tag(option.id)
                }
            }
            .labelsHidden().pickerStyle(.menu)
            .accessibilityLabel("\(jobTitle(type)) 모델")
            .accessibilityHint("이 작업에 사용할 모델을 선택합니다")
            .worklogHelp("\(jobTitle(type)) 모델 선택 · 저장 후 다음 AI 작업부터 적용")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func effortPicker(_ type: AIJobType) -> some View {
        field("사고 수준 · Effort") {
            Picker("\(jobTitle(type)) 사고 수준", selection: Binding(
                get: { model.effortSelection(for: type) }, set: { model.setEffort($0, for: type) })) {
                ForEach(model.effortOptions(for: type), id: \.id) { option in
                    Text(option.title).tag(option.id)
                }
            }
            .labelsHidden().pickerStyle(.menu)
            .accessibilityLabel("\(jobTitle(type)) 사고 수준")
            .accessibilityHint("이 작업에 사용할 추론 강도를 선택합니다")
            .worklogHelp("\(jobTitle(type)) 사고 수준 선택 · 저장 후 다음 AI 작업부터 적용")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var aiStatusSymbol: String {
        switch model.aiConnectionSummary {
        case .connected: return "checkmark.circle"
        case .notConfigured: return "link"
        case .unavailable: return "exclamationmark.triangle"
        }
    }

    private var backupSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let backups {
                field("백업 위치") {
                    Text(backups.backupLocationLabel).font(.callout)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("백업 위치: \(backups.backupLocationLabel)")
                }
                Label {
                    Text(backups.lastSuccessLabel)
                        .foregroundStyle(WorkLogTheme.text)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "clock.arrow.circlepath")
                        .foregroundStyle(mutedText)
                        .accessibilityHidden(true)
                }
                .font(.callout)
                .accessibilityLabel("백업 상태: \(backups.lastSuccessLabel)")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { backupActions(backups) }
                    VStack(alignment: .leading, spacing: 8) { backupActions(backups) }
                }
                if backups.isBusy { ProgressView("백업 처리 중…").accessibilityLabel("백업 처리 중") }
                BackupFeedback(model: backups, retryTitle: onOpenBackups != nil ? "백업 화면 열기" : "다시 백업", retry: {
                    if let onOpenBackups { onOpenBackups() }
                    else { Task { await backups.create() } }
                })
            } else {
                hint("백업 위치와 복원 지점은 사이드바의 백업 화면에서 확인하세요.")
                if let onOpenBackups {
                    Button("백업·복원 열기", action: onOpenBackups)
                        .worklogKeyboardActivation(onOpenBackups).focusable()
                        .accessibilityHint("백업 화면에서 백업 위치와 복원 지점을 확인합니다")
                        .worklogHelp("백업 위치와 복원 지점 확인")
                }
            }
            Divider()
            numberField("백업 보관 기간", value: $model.draft.backupRetentionDays, unit: "일", range: "1~3650일")
        }
    }

    @ViewBuilder private func backupActions(_ backups: BackupModel) -> some View {
        Button("지금 백업") { Task { await backups.create() } }
            .worklogKeyboardActivation { Task { await backups.create() } }.disabled(backups.isBusy)
            .focusable()
            .accessibilityHint("현재 기록·설정과 암호화된 Secret을 백업합니다")
            .worklogHelp("현재 기록·설정과 암호화된 Secret을 백업")
        if let onOpenBackups {
            Button("복원…", action: onOpenBackups).worklogKeyboardActivation(onOpenBackups)
                .disabled(backups.isBusy).focusable()
                .accessibilityHint("백업 화면에서 복원 지점을 선택합니다")
                .worklogHelp("백업 화면에서 복원 지점 선택")
        } else {
            hint("복원: 사이드바 → 백업")
        }
    }

    private var secretSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            numberField("미사용 시 자동 잠금", value: $model.draft.secretIdleLockMinutes, unit: "분", range: "1~1440분")
            numberField("복사 후 클립보드 지우기", value: $model.draft.clipboardClearSeconds, unit: "초", range: "10~3600초")
            Divider()
            hint("Secret은 제목·그룹·key·값·이전 버전·초안까지 기기 안의 암호화 보관함에만 저장되며 AI 요청·일반 검색·진단 로그·일반 기록 저장소에는 포함되지 않습니다.")
            hint("앱이 복사한 항목이 그대로 남아 있을 때만 클립보드를 지웁니다. 다른 앱의 클립보드 이력이나 사본은 지우지 못합니다.")
            hint("Secret의 key와 값은 저장할 때 앞뒤 공백·탭·개행을 제거합니다. 내부 문자열은 그대로 보존합니다.")
        }
    }

    private var reminderSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            field("월요일 검토 알림") {
                // The outer field supplies the visible label; keep the format inside the editor.
                TextField("월요일 검토 알림", text: $model.draft.mondayReminderTime, prompt: Text("HH:mm"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 80, idealWidth: 100, maxWidth: 160, alignment: .leading)
                    .accessibilityLabel("월요일 검토 알림 시각, HH:mm")
                    .accessibilityHint("24시간제 시:분 형식, 예: 09:00")
                    .worklogHelp("24시간제 HH:mm · 업무 시간대 \(model.draft.timeZoneIdentifier) 기준")
            }
            hint("24시간제 시:분 형식입니다. 업무 시간대(\(model.draft.timeZoneIdentifier)) 기준입니다. 예: 09:00")
        }
    }

    private func numberField(_ title: String, value: Binding<Int>, unit: String, range: String) -> some View {
        field(title) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    numberInput(title, value: value, unit: unit, range: range)
                    Text(unit).font(.callout).foregroundStyle(WorkLogTheme.text)
                    Text(range).font(.caption).foregroundStyle(mutedText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        numberInput(title, value: value, unit: unit, range: range)
                        Text(unit).font(.callout).foregroundStyle(WorkLogTheme.text)
                    }
                    Text(range).font(.caption).foregroundStyle(mutedText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func numberInput(_ title: String, value: Binding<Int>, unit: String, range: String) -> some View {
        TextField(title, value: value, format: .number)
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .frame(minWidth: 80, idealWidth: 100, maxWidth: 160, alignment: .leading)
            .accessibilityLabel("\(title), \(range)")
            .accessibilityHint("\(range) 범위의 숫자를 입력합니다")
            .worklogHelp("\(title) · \(range)")
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        ViewThatFits(in: .horizontal) {
            LabeledContent(title) {
                content()
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.callout)
                    .foregroundStyle(WorkLogTheme.text)
                    .fixedSize(horizontal: false, vertical: true)
                content()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(mutedText)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func jobTitle(_ type: AIJobType) -> String {
        switch type {
        case .submissionWeekly: return "주간보고 · 팀 제출용"
        case .performanceReport: return "성과자료"
        case .evidenceQuiz: return "성과 질문"
        case .memoTaskSuggestions: return "메모·업무 연결 제안"
        case .queryPlan: return "검색 계획"
        case .groundedAnswer: return "기록 기반 답변"
        case .meetingSummary: return "회의록 요약"
        case .sessionDigest: return "AI 세션 정리"
        }
    }

    private struct PromptEditorSelection: Identifiable {
        let job: AIJobType
        var id: String { job.rawValue }
    }
}

private enum SettingsDestination: String, CaseIterable, Identifiable {
    case general, shortcuts, aiConnection, aiTasks, integrations, backups, secret, reminders, updates, diagnostics
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: return "일반"
        case .shortcuts: return "단축키"
        case .aiConnection: return "AI 연결"
        case .aiTasks: return "작업별 AI"
        case .integrations: return "활동 수집"
        case .backups: return "백업"
        case .secret: return "Secret 보호"
        case .reminders: return "검토 알림"
        case .updates: return "앱 업데이트"
        case .diagnostics: return "진단 로그"
        }
    }
    var subtitle: String {
        switch self {
        case .general: return "빠른 입력의 기본 동작을 정합니다."
        case .shortcuts: return "자주 쓰는 동작을 키보드로 빠르게 실행합니다."
        case .aiConnection: return "Codex CLI·호환 API 연결과 AI 전송 범위를 확인합니다."
        case .aiTasks: return "작업에 맞는 모델·사고 수준·스킬·프롬프트를 선택합니다."
        case .integrations: return "GitHub Enterprise·Jira Cloud 활동과 AI 작업 세션을 날짜별로 기록합니다."
        case .backups: return "기록을 안전하게 보관하고 필요할 때 복원합니다."
        case .secret: return "보관함 잠금과 클립보드 보호 시간을 정합니다."
        case .reminders: return "한 주의 기록을 돌아볼 시간을 정합니다."
        case .updates: return "WorkLog 버전을 확인하고 업데이트를 관리합니다."
        case .diagnostics: return "문제 해결에 필요한 진단 로그를 저장하고 제출합니다."
        }
    }
    var symbol: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .shortcuts: return "keyboard"
        case .aiConnection: return "network"
        case .aiTasks: return "sparkles"
        case .integrations: return "arrow.triangle.2.circlepath"
        case .backups: return "externaldrive"
        case .secret: return "lock.shield"
        case .reminders: return "bell"
        case .updates: return "arrow.down.circle"
        case .diagnostics: return "doc.text.magnifyingglass"
        }
    }
    var searchText: String {
        let keywords: String
        switch self {
        case .general: keywords = "기본 입력 유형 메모 업무 memo task secret"
        case .shortcuts: keywords = "빠른 입력 검색 키보드 hotkey shortcut 등록 충돌"
        case .aiConnection: keywords = "로그인 계정 Codex CLI ChatGPT Enterprise OpenAI compatible API DeepSeek 회사 전송 보안"
        case .aiTasks: keywords = "모델 model effort low medium high 사고 수준 스킬 skill prompt 프롬프트 주간보고 팀 제출용 성과자료 성과 질문 메모 업무 연결 제안 검색 계획 기록 기반 답변"
        case .integrations: keywords = "GitHub Enterprise Jira Atlassian Cloud 사내망 VPN push PR issue 이슈 매일 토큰 연동 Claude Code Codex opencode 세션 정리"
        case .backups: keywords = "위치 보관 기간 복원 backup retention"
        case .secret: keywords = "잠금 복사 클립보드 보호 key 값 비밀"
        case .reminders: keywords = "월요일 시각 시간대 HH:mm reminder"
        case .updates: keywords = "버전 자동 확인 다운로드 update"
        case .diagnostics: keywords = "진단 로그 오류 에러 녹음 마이크 Keychain 리포트 다운로드 제출 diagnostics log error"
        }
        return "\(title) \(subtitle) \(keywords)"
    }
}
#endif
