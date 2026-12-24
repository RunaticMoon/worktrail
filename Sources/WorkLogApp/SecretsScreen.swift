#if os(macOS)
import AppKit
import SwiftUI
import WorkLogCore

@MainActor struct SecretsScreen: View {
    @Bindable var model: SecretsModel
    let calendar: WorkCalendar
    @State private var showsTrash = false
    @State private var confirmsVersion = false
    @State private var confirmsTrash = false
    @State private var pendingItem: SecretMetadata?
    @State private var pendingNew = false
    @State private var lockedSelection: SecretMetadata?
    @State private var newAfterUnlock = false
    @State private var confirmsLeaving = false
    @State private var confirmsCancel = false
    @State private var confirmsDiscardDraft = false
    @State private var titleFocusRequest = 0
    @State private var isActive = false
    @State private var showsTitlePicker = false
    @State private var viewerFocusRequest = 0
    @State private var usesTitlePopover = false
    @FocusState private var queryFocused: Bool
    @FocusState private var titlesFocused: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    private var canUseEditor: Bool {
        !model.isLocked && model.canEdit(from: .main) && !model.hasRecoverableDraft
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScreenHeader(title: "Secret", purpose: "기기 인증으로 여는 로컬 Secret 보관함") {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { headerActions }
                    VStack(alignment: .leading, spacing: 8) { headerActions }
                }
            }
            if let message = model.message { InlineNotice(message: message) }
            if model.hasRecoverableDraft && !model.isLocked && model.canEdit(from: .main) {
                RecoveryNotice(failed: "저장하지 않은 Secret 초안이 있습니다",
                               preserved: "제목·그룹·편집한 행은 암호화해 보존했습니다",
                               retryTitle: "초안 복구", retry: {
                    guard canOwnEditor else { return }
                    model.recoverDraft()
                    if !model.hasRecoverableDraft { lockedSelection = nil; newAfterUnlock = false }
                })
                Button("초안 버리기…", role: .destructive) { confirmsDiscardDraft = true }
                    .focusable().worklogKeyboardActivation { confirmsDiscardDraft = true }
            }
            GeometryReader { geometry in
                Group {
                if !hasDetail {
                    titleList
                } else if geometry.size.width < 640 {
                    VStack(alignment: .leading, spacing: 12) {
                        Button("보관함 목록", systemImage: "list.bullet") { showsTitlePicker.toggle() }
                            .focusable().worklogKeyboardActivation { showsTitlePicker.toggle() }
                            .worklogHelp("Secret 보관함 목록 열기")
                            .popover(isPresented: $showsTitlePicker, arrowEdge: .bottom) {
                                titleList.padding(12)
                                    .frame(minWidth: 300, idealWidth: 340, maxWidth: 420,
                                           minHeight: 320, idealHeight: 380, maxHeight: 460)
                            }
                        detail
                    }
                } else {
                    HSplitView {
                        titleList.frame(minWidth: 170, idealWidth: 220, maxWidth: 280)
                        detail.frame(minWidth: 360)
                    }
                }
                }
                .onChange(of: geometry.size.width, initial: true) { _, width in
                    usesTitlePopover = width < 640
                }
            }
        }
        .padding(WorkLogTheme.contentInset).navigationTitle("Secret")
        .worklogFocusContent {
            if model.isEditing && canUseEditor { titleFocusRequest += 1 }
            else { focusTitleSearch() }
        }
        .background(WorkLogKeyHandler(handle: handleKey))
        .onAppear {
            isActive = true
            model.tick()
            if !model.isLocked { _ = model.acquireEditor(.main) }
            model.searchTitles()
        }
        // The incoming destination can appear before the outgoing .main host
        // releases its claim. Reacquire only while this screen is still active.
        .onChange(of: isActive && !model.isLocked && !model.canEdit(from: .main)) { _, needsEditor in
            if needsEditor { _ = model.acquireEditor(.main) }
        }
        .onChange(of: model.isLocked) { _, locked in
            if locked {
                showsTrash = false
                confirmsCancel = false; confirmsLeaving = false
                confirmsTrash = false; confirmsVersion = false
            } else if isActive { _ = model.acquireEditor(.main) }
        }
        .onDisappear {
            isActive = false
            if model.canEdit(from: .main) { model.showsValues = false }
            model.releaseEditor(.main)
        }
        .sheet(isPresented: $showsTrash) {
            VStack(alignment: .leading, spacing: 12) {
                ScreenHeader(title: "Secret 휴지통", purpose: "Secret 전용 · 항목과 이전 버전 복원") {
                    Button("닫기") { showsTrash = false }.worklogHelp("휴지통 닫기")
                        .focusable().worklogKeyboardActivation { showsTrash = false }
                        .keyboardShortcut(.cancelAction)
                }
                SecretTrashList(model: model)
            }.padding(16)
                .frame(minWidth: 360, idealWidth: 540, maxWidth: 680,
                       minHeight: 320, idealHeight: 420, maxHeight: 600)
        }
        .alert("선택한 버전을 복원할까요?", isPresented: $confirmsVersion) {
            Button("취소", role: .cancel) {}
            Button("버전 복원") { if canUseEditor { model.restoreSelectedRevision() } }
        } message: { Text("선택한 내용을 새 버전으로 저장합니다. 현재 편집 중인 변경은 버립니다.") }
        .alert("휴지통으로 옮길까요?", isPresented: $confirmsTrash) {
            Button("취소", role: .cancel) {}
            Button("휴지통으로 이동", role: .destructive) { if canUseEditor { model.moveToTrash() } }
        } message: { Text("항목 전체와 이전 버전을 함께 이동합니다. 휴지통에서 복원할 수 있습니다.") }
        .alert("편집한 내용을 저장할까요?", isPresented: $confirmsLeaving) {
            Button("계속 편집", role: .cancel) { pendingItem = nil; pendingNew = false }
            Button("저장하고 이동") { if canUseEditor, save() { finishNavigation() } }
            Button("변경 버리고 이동", role: .destructive) {
                if canUseEditor { model.cancelEditing(); model.discardDraft(); finishNavigation() }
            }
        } message: { Text("제목·그룹·표의 변경을 저장하거나 버린 후 다른 항목을 여세요.") }
        .alert("편집한 변경을 버릴까요?", isPresented: $confirmsCancel) {
            Button("계속 편집", role: .cancel) {}
            Button("변경 버리기", role: .destructive) { cancelEditing() }
        } message: { Text("마지막으로 저장한 제목·그룹·행으로 돌아갑니다.") }
        .alert("암호화 초안을 버릴까요?", isPresented: $confirmsDiscardDraft) {
            Button("취소", role: .cancel) {}
            Button("초안 버리기", role: .destructive) {
                if canOwnEditor {
                    model.discardDraft()
                    resumeLockedSelection()
                }
            }
        } message: { Text("저장하지 않은 제목·그룹·행을 복구할 수 없게 됩니다.") }
    }

    @ViewBuilder private var headerActions: some View {
        StatusBadge(label: model.isLocked ? "잠김" : "잠금 해제됨",
                    systemImage: model.isLocked ? "lock.fill" : "lock.open", tone: .neutral)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(Text(model.isLocked ? "Secret 보관함 잠김" : "Secret 보관함 잠금 해제됨"))
        Button("새 Secret", systemImage: "plus") { requestNew() }
            .focusable()
            .worklogKeyboardActivation { requestNew() }
            .worklogHelp("새 Secret 입력")
            .disabled(model.isUnlocking || model.hasRecoverableDraft || (!model.isLocked && !model.canEdit(from: .main)))
        Button("휴지통", systemImage: "trash") { showsTrash = true }
            .focusable()
            .worklogKeyboardActivation { showsTrash = true }
            .worklogHelp("Secret 휴지통 열기")
            .disabled(!canUseEditor)
        if model.isLocked {
            Button("잠금 해제", systemImage: "lock.open") { unlock() }
                .focusable().worklogKeyboardActivation { unlock() }
                .worklogHelp("기기 인증으로 Secret 잠금 해제")
                .disabled(model.isUnlocking)
        } else {
            Button("지금 잠금", systemImage: "lock") { model.lock() }
                .focusable().worklogKeyboardActivation { model.lock() }
                .worklogHelp("Secret 보관함 잠금")
        }
    }

    private var titleList: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("제목·그룹 검색", text: $model.query).textFieldStyle(.roundedBorder)
                .focused($queryFocused)
                .accessibilityLabel("Secret 제목 검색")
                .accessibilityHint("잠금 중에도 제목과 그룹만 검색합니다")
            if model.titles.isEmpty {
                if model.query.isEmpty {
                    StateView(kind: .empty, title: "저장된 Secret이 없습니다", detail: "새 Secret을 입력하세요.",
                              actionTitle: "새 Secret", action: requestNew)
                        .disabled(model.isUnlocking || model.hasRecoverableDraft || (!model.isLocked && !model.canEdit(from: .main)))
                } else {
                    StateView(kind: .noResults, title: "일치하는 제목이 없습니다", detail: "제목의 철자를 확인하거나 검색어를 지우세요.",
                              actionTitle: "검색어 지우기", action: { model.query = "" })
                }
                Spacer(minLength: 0)
            } else {
                List(selection: Binding(get: { selectedTitleId }, set: { id in
                    guard let item = model.titles.first(where: { $0.id == id }) else { return }
                    selectTitle(item)
                    if NSApp.currentEvent?.type == .leftMouseUp { showsTitlePicker = false }
                })) {
                    ForEach(model.titleGroups) { group in
                        Section {
                            ForEach(group.items) { item in
                                Text(item.title).font(.body.weight(.medium))
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 5)
                                    .tag(item.id)
                                    .accessibilityLabel("\(item.title), \(group.label)")
                                    .accessibilityHint(model.isLocked ? "선택하면 잠금 해제 안내를 표시합니다" : "선택하면 항목을 엽니다")
                            }
                        } header: {
                            Label("\(group.label) · \(group.items.count)", systemImage: "folder")
                                .accessibilityLabel(Text("\(group.label), \(group.items.count)개"))
                        }
                    }
                }
                .listStyle(.plain)
                .focused($titlesFocused)
                .disabled(model.isUnlocking || model.hasRecoverableDraft || (!model.isLocked && !model.canEdit(from: .main)))
            }
            Text("⌘⌥F 제목 찾기 · ↓ 목록 · Return 열기 · ⌘E 편집 · ⌘L 목록 복귀")
                .font(.caption)
                .foregroundStyle(contrast == .increased ? WorkLogTheme.text : WorkLogTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("Command Option F 제목 찾기, 아래 화살표 목록, Return 열기, Command E 편집, Command L 목록 복귀")
        }.background(WorkLogKeyHandler(handle: handleKey))
    }

    private var hasDetail: Bool {
        model.isEditing || model.selectedId != nil || lockedSelection != nil || newAfterUnlock ||
            (!model.isLocked && !model.canEdit(from: .main))
    }

    private var selectedTitleId: String? { model.isLocked ? lockedSelection?.id : model.selectedId }

    @ViewBuilder private var detail: some View {
        if model.isLocked {
            VStack(alignment: .leading, spacing: 12) {
                if let lockedSelection {
                    Text(lockedSelection.title).font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                }
                StateView(kind: model.isUnlocking ? .loading : .empty,
                          title: model.isUnlocking ? "잠금 해제 중…" : "값은 잠겨 있습니다",
                          detail: "기기 인증 한 번으로 값 조회·복사·편집을 사용할 수 있습니다.")
                Button("잠금 해제") { unlock() }.buttonStyle(.borderedProminent)
                    .focusable().worklogKeyboardActivation { unlock() }
                    .disabled(model.isUnlocking).worklogHelp("기기 인증으로 Secret 잠금 해제")
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if !model.canEdit(from: .main) {
            StateView(kind: .failure, title: "빠른 입력창에서 Secret을 편집 중입니다",
                      detail: "입력은 보존됩니다. 빠른 입력창을 닫은 뒤 다시 시도하세요.",
                      actionTitle: "다시 시도", action: {
                if model.acquireEditor(.main) { resumeLockedSelection() }
            }).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if model.isEditing {
            VStack(alignment: .leading, spacing: 12) {
                SecretEditorView(model: model, host: .main, keyboardMode: .cellNavigation,
                                 onSave: { save() }, titleFocusRequest: titleFocusRequest,
                                 onMoveToTrash: { confirmsTrash = true }, onCancel: requestCancel)
            }.padding(.leading, 8).disabled(model.hasRecoverableDraft)
        } else if model.selectedId != nil {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(model.title).font(.title3.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    if !model.groupName.isEmpty {
                        Text(model.groupName).font(.callout).foregroundStyle(WorkLogTheme.muted)
                    }
                    HStack(spacing: 8) { viewerActions }
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        SecretViewerTable(model: model, focusRequest: viewerFocusRequest)
                        versionHistory
                        Button("휴지통으로 이동…", role: .destructive) { confirmsTrash = true }
                            .focusable().worklogKeyboardActivation { confirmsTrash = true }
                            .worklogHelp("항목과 이전 버전을 휴지통으로 이동")
                    }
                }
            }.padding(.leading, 8).disabled(model.hasRecoverableDraft)
        } else {
            StateView(kind: .empty, title: "제목을 선택하세요", detail: "항목을 열고 행을 클릭하면 값을 복사합니다.")
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    @ViewBuilder private var viewerActions: some View {
        SecretValueVisibilityButton(model: model)
        Button("편집", systemImage: "pencil") { editSelectedSecret() }
            .focusable().worklogKeyboardActivation { editSelectedSecret() }
            .keyboardShortcut("e", modifiers: .command).worklogHelp("Secret 표 편집", keys: "⌘E")
    }

    @ViewBuilder private var versionHistory: some View {
        if !model.revisions.isEmpty {
            Divider()
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(model.revisions, id: \.id) { revision in
                        revisionButton(revision)
                    }
                    if model.selectedRevisionId != nil {
                        SecretValueVisibilityButton(model: model)
                        ForEach(model.revisionRows) { row in
                            HStack(alignment: .top, spacing: 12) {
                                Text(row.key)
                                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                if model.showsValues && canUseEditor {
                                    Text(row.value).textSelection(.disabled)
                                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                } else { MaskedValueText() }
                            }
                            .accessibilityElement(children: .combine)
                        }
                        Button("선택한 버전 복원…") { confirmsVersion = true }
                            .focusable().worklogKeyboardActivation { confirmsVersion = true }
                            .worklogHelp("이전 내용을 새 버전으로 복원")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 8)
            } label: {
                Text("이전 버전 (\(model.revisions.count))")
                    .fixedSize(horizontal: false, vertical: true)
                    .worklogHelp("저장할 때마다 남는 이전 버전 목록")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func revisionButton(_ revision: SecretRevisionInfo) -> some View {
        let date = revisionDateLabel(revision.createdAt)
        return Button {
            if canUseEditor { model.selectRevision(revision) }
        } label: {
            Text("버전 \(revision.version) · \(date)")
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .focusable().worklogKeyboardActivation {
            if canUseEditor { model.selectRevision(revision) }
        }
        .accessibilityLabel(Text("버전 \(revision.version), \(date)"))
        .worklogHelp("이전 버전 내용 미리보기")
    }

    private func revisionDateLabel(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .numeric, time: .shortened,
                                         locale: Locale(identifier: "ko_KR"),
                                         calendar: calendar.calendar,
                                         timeZone: calendar.timeZone))
    }

    private var canOwnEditor: Bool { isActive && !model.isLocked && model.canEdit(from: .main) }
    private func editSelectedSecret() {
        guard canUseEditor, !hasMarkedText else { return }
        model.showsValues = false
        model.beginEditing()
        titleFocusRequest += 1
    }
    private func focusTitleSearch() {
        if usesTitlePopover && hasDetail { showsTitlePicker = true }
        DispatchQueue.main.async { queryFocused = true }
    }
    private func selectTitle(_ item: SecretMetadata) {
        let willMoveList = !hasDetail && usesTitlePopover
        if model.isLocked { lockedSelection = item; newAfterUnlock = false }
        else { navigate(to: item) }
        if willMoveList {
            showsTitlePicker = true
            DispatchQueue.main.async { titlesFocused = true }
        }
    }
    private func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if (modifiers == [.command, .option] && event.keyCode == 3)
            || (modifiers == .command && event.keyCode == 37) {
            if !event.isARepeat { focusTitleSearch() }
            return true
        }
        guard modifiers.isEmpty, !model.isUnlocking, !model.titles.isEmpty else { return false }
        if queryFocused, event.keyCode == 125 {
            if selectedTitleId == nil, let item = model.titleGroups.first?.items.first { selectTitle(item) }
            queryFocused = false; titlesFocused = true
            return true
        }
        if queryFocused || titlesFocused, event.keyCode == 36 || event.keyCode == 76 {
            if !event.isARepeat {
                if selectedTitleId == nil, let item = model.titleGroups.first?.items.first { selectTitle(item) }
                showsTitlePicker = false
                if model.isLocked { unlock() }
                else if model.selectedId != nil { viewerFocusRequest += 1 }
            }
            return true
        }
        return false
    }
    private var hasMarkedText: Bool {
        (NSApp.keyWindow?.firstResponder as? NSTextInputClient)?.hasMarkedText() == true
    }
    private func unlock() {
        Task {
            await model.unlock()
            guard isActive, !model.isLocked, model.acquireEditor(.main) else { return }
            resumeLockedSelection()
            viewerFocusRequest += 1
        }
    }
    private func resumeLockedSelection() {
        guard canUseEditor else { return }
        if newAfterUnlock { navigate(to: nil) }
        else if let lockedSelection { navigate(to: lockedSelection) }
        lockedSelection = nil; newAfterUnlock = false
    }
    private func requestNew() {
        if model.isLocked { lockedSelection = nil; newAfterUnlock = true }
        else { navigate(to: nil) }
    }
    private func navigate(to item: SecretMetadata?) {
        guard isActive, canUseEditor else { return }
        if let item, item.id == model.selectedId { return }
        pendingItem = item; pendingNew = item == nil
        if model.hasUnsavedDraft { confirmsLeaving = true } else { finishNavigation() }
    }
    private func finishNavigation() {
        guard isActive, canUseEditor else { return }
        if let pendingItem { model.open(pendingItem) }
        else if pendingNew { model.beginNew(); titleFocusRequest += 1 }
        pendingItem = nil; pendingNew = false
    }
    private func save() -> Bool {
        guard isActive, canUseEditor, !hasMarkedText else { return false }
        return model.save()
    }
    private func requestCancel() {
        guard canUseEditor, !hasMarkedText else { return }
        if model.hasUnsavedDraft { confirmsCancel = true } else { cancelEditing() }
    }
    private func cancelEditing() {
        guard canUseEditor else { return }
        model.showsValues = false
        model.cancelEditing()
        model.discardDraft()
    }
}

/// Reusable by the Secret screen sheet and the sidebar's trash destination.
/// Claims ownership only when needed; it never releases an enclosing screen's claim.
@MainActor struct SecretTrashList: View {
    @Bindable var model: SecretsModel
    var focusRevision: Int = 0
    @State private var purgeId: String?
    @State private var ownsClaim = false
    @State private var isActive = false
    @FocusState private var focusedAction: String?
    @Environment(\.colorSchemeContrast) private var contrast

    private var mutedText: Color {
        contrast == .increased ? WorkLogTheme.text : WorkLogTheme.muted
    }

    private var purgeTitle: String {
        guard let purgeId,
              let item = model.trashItems.first(where: { $0.id == purgeId }),
              !item.title.isEmpty else { return "선택한 Secret" }
        return item.title
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            StatusBadge(label: model.isLocked ? "잠김" : "잠금 해제됨",
                        systemImage: model.isLocked ? "lock.fill" : "lock.open", tone: .neutral)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(Text(model.isLocked ? "Secret 휴지통 잠김" : "Secret 휴지통 잠금 해제됨"))
            if let message = model.message { InlineNotice(message: message) }
            if model.isLocked {
                StateView(kind: model.isUnlocking ? .loading : .empty, title: "휴지통이 잠겨 있습니다",
                          detail: "기기 인증 후 Secret 항목과 이전 버전을 복원하거나 현재 보관함에서 영구 삭제할 수 있습니다.")
                Button("잠금 해제", action: unlockTrash)
                    .focusable().focused($focusedAction, equals: "unlock")
                    .worklogKeyboardActivation {
                        if focusedAction == "unlock" { unlockTrash() }
                    }
                    .disabled(model.isUnlocking)
                    .accessibilityLabel("Secret 휴지통 잠금 해제")
                    .accessibilityHint("기기 인증 후 휴지통 항목과 이전 버전을 복원하거나 영구 삭제할 수 있습니다")
                    .worklogHelp("Secret 휴지통 잠금 해제")
            } else if !model.canEdit(from: .main) {
                StateView(kind: .failure, title: "빠른 입력창에서 편집 중입니다", detail: "빠른 입력창을 닫은 뒤 다시 시도하세요.",
                          actionTitle: "다시 시도", action: prepare)
            } else if model.hasRecoverableDraft {
                StateView(kind: .failure, title: "저장하지 않은 Secret 초안이 있습니다",
                          detail: "초안은 암호화해 보존했습니다. Secret 화면에서 초안을 복구하거나 버린 뒤 다시 시도하세요.")
            } else if model.trashItems.isEmpty {
                StateView(kind: .empty, title: "휴지통이 비어 있습니다",
                          detail: "휴지통으로 옮긴 Secret이 여기에 표시됩니다. Secret 화면에서 항목을 연 뒤 ‘휴지통으로 이동…’을 선택하세요. 복원하면 항목과 이전 버전이 함께 돌아옵니다.")
            } else {
                Text("복원하면 항목과 이전 버전이 함께 Secret 보관함으로 돌아옵니다. 영구 삭제는 현재 보관함에서 지우며 과거 백업에는 남을 수 있습니다.")
                    .font(.callout)
                    .foregroundStyle(mutedText)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                List(model.trashItems) { item in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(item.title).font(.headline)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                            .accessibilityAddTraits(.isHeader)
                        if let group = item.groupName, !group.isEmpty {
                            Text(group).font(.callout).foregroundStyle(mutedText)
                                .fixedSize(horizontal: false, vertical: true)
                                .multilineTextAlignment(.leading)
                        }
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) { trashActions(item) }
                            VStack(alignment: .leading, spacing: 8) { trashActions(item) }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                }
                // Read lifecycle state in this body, outside the lazy row closure,
                // so onAppear invalidates the list and updates every row action.
                .disabled(!canMutate)
            }
        }
        .onAppear { isActive = true; model.tick(); prepare() }
        .onChange(of: focusRevision) { _, _ in focusFirstAction() }
        .onChange(of: model.trashItems.map(\.id)) { _, ids in
            if let purgeId, !ids.contains(purgeId) { self.purgeId = nil }
            if focusedAction != nil { focusFirstAction() }
        }
        // A departing Secret screen may release .main after prepare() reused it.
        // prepare() records a replacement claim so disappearance releases it too.
        .onChange(of: isActive && !model.isLocked && !model.canEdit(from: .main)) { _, needsEditor in
            if needsEditor { prepare() }
        }
        .onChange(of: model.isLocked) { _, locked in
            if locked { purgeId = nil; ownsClaim = false }
            else { prepare() }
        }
        .onDisappear {
            isActive = false
            if ownsClaim { model.releaseEditor(.main) }
            ownsClaim = false
        }
        .alert("현재 보관함에서 영구 삭제할까요?", isPresented: Binding(
            get: { purgeId != nil }, set: { if !$0 { purgeId = nil } })) {
            Button("취소", role: .cancel) { purgeId = nil }
            Button("영구 삭제", role: .destructive) {
                if canMutate, let purgeId { model.purge(purgeId) }
                purgeId = nil
            }
        } message: { Text("‘\(purgeTitle)’의 현재 항목과 모든 버전을 삭제합니다. 과거 백업에는 남을 수 있습니다.") }
    }

    @ViewBuilder private func trashActions(_ item: SecretMetadata) -> some View {
        Button("복원") { if canMutate { model.restoreTrash(item.id) } }
            .focusable().focused($focusedAction, equals: item.id)
            .worklogKeyboardActivation { if canMutate { model.restoreTrash(item.id) } }
            .accessibilityLabel(Text("\(item.title) 복원"))
            .accessibilityHint("확인 없이 항목과 이전 버전을 Secret 보관함으로 되돌립니다")
            .worklogHelp("항목과 이전 버전 복원")
        Button("영구 삭제…", role: .destructive) { purgeId = item.id }
            .focusable()
            .worklogKeyboardActivation { purgeId = item.id }
            .accessibilityLabel(Text("\(item.title) 영구 삭제"))
            .accessibilityHint("확인 후 현재 보관함의 항목과 모든 버전을 삭제합니다. 과거 백업에는 남을 수 있습니다")
            .worklogHelp("현재 보관함에서 영구 삭제")
    }

    private var canMutate: Bool { isActive && !model.isLocked && model.canEdit(from: .main) && !model.hasRecoverableDraft }
    private func unlockTrash() {
        guard isActive, model.isLocked, !model.isUnlocking else { return }
        Task { await model.unlock(); prepare() }
    }
    private func focusFirstAction() {
        focusedAction = model.isLocked ? "unlock" : model.trashItems.first?.id
    }
    private func prepare() {
        guard isActive, !model.isLocked else { return }
        if !model.canEdit(from: .main) { ownsClaim = model.acquireEditor(.main) }
        if model.canEdit(from: .main) { model.loadTrash() }
    }
}
#endif
