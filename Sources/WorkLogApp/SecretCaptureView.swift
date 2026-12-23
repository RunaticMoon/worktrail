#if os(macOS)
import SwiftUI
import AppKit
import WorkLogCore

/// The quick-input Secret tab uses the same vault model as the main window.
/// Mount only while this tab and the panel are visible; NSPanel.orderOut alone is not disappearance.
@MainActor struct SecretCaptureView: View {
    @Bindable var model: SecretsModel
    let onSaved: () -> Void
    let onCancel: () -> Void
    @Environment(CaptureKeyboardNavigation.self) private var navigation
    private enum Phase { case waiting, draftChoice, editing }
    @State private var phase: Phase = .waiting
    @State private var isActive = false
    @State private var confirmsDiscard = false
    @State private var confirmsCancel = false

    init(model: SecretsModel, onSaved: @escaping () -> Void, onCancel: @escaping () -> Void) {
        self.model = model
        self.onSaved = onSaved
        self.onCancel = onCancel
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                StatusBadge(label: model.isLocked ? "잠김" : "잠금 해제됨",
                            systemImage: model.isLocked ? "lock.fill" : "lock.open", tone: .neutral)
                Spacer()
                if model.isUnlocking {
                    ProgressView().controlSize(.small).accessibilityLabel("Secret 잠금 해제 중")
                }
                if !model.isLocked {
                    Button("지금 잠금") { model.lock() }
                        .captureFocus("secretLock", order: Int.max - 200, action: { model.lock() })
                        .worklogHelp("Secret 보관함 잠금")
                }
                Button("닫기", action: closePreservingDraft)
                    .captureFocus("secretClose", order: Int.max - 150, action: closePreservingDraft)
                    .worklogHelp("초안을 보존하고 닫기", keys: "Esc")
            }
            if let message = model.message { InlineNotice(message: message) }
            if model.isLocked {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Secret 입력은 기기 인증 후 사용할 수 있습니다.")
                        .foregroundStyle(WorkLogTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("잠금 해제", action: unlock)
                        .buttonStyle(.borderedProminent)
                        .captureFocus("secretUnlock", order: 100, action: unlock)
                        .disabled(model.isUnlocking).worklogHelp("기기 인증으로 Secret 잠금 해제")
                }
            } else if !model.canEdit(from: .capture) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("메인 창에서 편집 중입니다.")
                        .fixedSize(horizontal: false, vertical: true)
                    Text("메인 창의 Secret 화면을 나간 뒤 다시 시도하세요. 초안은 보존됩니다.")
                        .foregroundStyle(WorkLogTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("다시 시도") { prepareEditor() }
                        .captureFocus("secretRetry", order: 100, action: prepareEditor)
                        .worklogHelp("메인 창에서 편집을 마친 뒤 Secret 입력 다시 시도")
                }
            } else if phase == .draftChoice {
                VStack(alignment: .leading, spacing: 12) {
                    Text("저장하지 않은 Secret 초안이 있습니다.")
                        .fixedSize(horizontal: false, vertical: true)
                    Text("이어서 편집하거나 초안을 버리고 새 항목을 입력하세요.")
                        .foregroundStyle(WorkLogTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 8) {
                        Button("이어서 편집", action: continueDraft)
                            .buttonStyle(.borderedProminent)
                            .captureFocus("secretContinue", order: 100, action: continueDraft)
                        Button("초안 버리고 새 항목", role: .destructive) { confirmsDiscard = true }
                            .captureFocus("secretDiscard", order: 110, action: { confirmsDiscard = true })
                    }
                }
            } else if phase == .editing {
                ScrollViewReader { proxy in
                    ScrollView {
                        SecretEditorView(model: model, host: .capture, keyboardMode: .panel, onSave: save,
                                         onCancel: requestCancel, captureNavigation: navigation)
                            .padding(12)
                    }
                    .onChange(of: navigation.current) { _, id in
                        if let id { proxy.scrollTo(id) }
                    }
                }
            }
            if phase != .editing || model.isLocked || !model.canEdit(from: .capture) {
                Spacer(minLength: 0)
            }
            Text("⌃Tab / ⌃⇧Tab 유형 · Tab / ⇧Tab 이동 · ⌘E 제목 · Esc 초안 보존")
                .font(.caption).foregroundStyle(WorkLogTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("Control Tab 다음 유형, Control Shift Tab 이전 유형. Tab 다음, Shift Tab 이전 항목. Command E 제목, Escape 초안 보존.")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .buttonStyle(.bordered)
        .onAppear {
            isActive = true
            model.tick()
            prepareEditor()
            focusDefaultControl()
        }
        .onChange(of: phase) { _, _ in focusDefaultControl() }
        .onChange(of: model.isLocked) { _, locked in
            if locked { phase = .waiting; confirmsDiscard = false; confirmsCancel = false }
            else { prepareEditor() }
            focusDefaultControl()
        }
        .onChange(of: model.editorOwner) { _, owner in
            if owner != .capture { phase = .waiting; confirmsDiscard = false; confirmsCancel = false }
        }
        .onDisappear { leaveEditor() }
        .alert("암호화 초안을 버릴까요?", isPresented: $confirmsDiscard) {
            Button("취소", role: .cancel) {}
            Button("초안 버리고 새 항목", role: .destructive) { discardAndBeginNew() }
        } message: {
            Text("저장하지 않은 제목·그룹·행을 복구할 수 없게 됩니다.")
        }
        .alert("입력한 변경을 버릴까요?", isPresented: $confirmsCancel) {
            Button("계속 편집", role: .cancel) {}
            Button("변경 버리고 닫기", role: .destructive) { cancelEditing() }
        } message: { Text("저장하지 않은 제목·그룹·행을 버립니다. 초안 보존은 ‘닫기’ 또는 Esc를 사용하세요.") }
    }

    private func unlock() {
        guard !model.isUnlocking else { return }
        Task {
            await model.unlock()
            prepareEditor()
            focusDefaultControl()
        }
    }

    private func closePreservingDraft() { leaveEditor(); onCancel() }

    private func focusDefaultControl() {
        DispatchQueue.main.async {
            guard isActive, !navigation.keepTabFocus else { return }
            if model.isLocked { navigation.focus("secretUnlock") }
            else if !model.canEdit(from: .capture) { navigation.focus("secretRetry") }
            else if phase == .draftChoice { navigation.focus("secretContinue") }
            else if phase == .editing { navigation.focus("secretGroup") }
        }
    }

    private func prepareEditor() {
        guard isActive, !model.isLocked, !model.isUnlocking, phase == .waiting,
              model.acquireEditor(.capture) else { return }
        model.showsValues = false
        if model.hasUnsavedDraft || model.hasRecoverableDraft {
            phase = .draftChoice
        } else {
            model.beginNew()
            phase = .editing
        }
    }

    private func continueDraft() {
        guard isActive, !model.isLocked, model.canEdit(from: .capture) else { return }
        if model.hasRecoverableDraft { model.recoverDraft() }
        guard !model.hasRecoverableDraft else { return }
        model.showsValues = false
        if !model.isEditing { model.beginEditing() }
        phase = .editing
    }

    private func discardAndBeginNew() {
        guard isActive, !model.isLocked, model.canEdit(from: .capture) else { return }
        model.discardDraft()
        guard !model.hasRecoverableDraft else { return }
        model.beginNew()
        phase = .editing
    }

    private func save() -> Bool {
        guard isActive, phase == .editing, !model.isLocked,
              model.canEdit(from: .capture), !model.hasRecoverableDraft, model.save() else { return false }
        leaveEditor()
        onSaved()
        return true
    }

    private func leaveEditor() {
        isActive = false
        if model.canEdit(from: .capture) {
            if !model.isLocked && model.hasUnsavedDraft && !model.hasRecoverableDraft {
                model.preserveDraft()
            }
            model.showsValues = false
        }
        model.releaseEditor(.capture)
        phase = .waiting
        confirmsDiscard = false
        confirmsCancel = false
    }

    private func requestCancel() {
        guard isActive, !model.isLocked, model.canEdit(from: .capture),
              (NSApp.keyWindow?.firstResponder as? NSTextInputClient)?.hasMarkedText() != true else { return }
        if model.hasUnsavedDraft { confirmsCancel = true } else { cancelEditing() }
    }

    private func cancelEditing() {
        guard isActive, !model.isLocked, model.canEdit(from: .capture) else { return }
        model.cancelEditing()
        model.discardDraft()
        leaveEditor()
        onCancel()
    }
}
#endif
