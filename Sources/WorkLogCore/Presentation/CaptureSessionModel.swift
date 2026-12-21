import Foundation
import Observation

/// 빠른 입력 패널의 세 탭(메모/업무/시크릿) 상태를 관리하는 Core 모델.
///
/// - 탭 순서는 `memo → task → secret`이며 Tab/Shift+Tab 순환만 담당한다.
/// - 일반 초안(`memoDraft`/`taskDraft`)은 서로 독립이고 현재 탭과 무관하게 보존된다.
/// - Secret 값·`SecretsModel`·payload는 이 모델이 소유하거나 참조하지 않는다.
///   Secret 저장은 패널의 `SecretCaptureView`가 담당하며, 이 모델은 디스패치만 한다.
/// - 탭 전환은 `settings.defaultCaptureKind`를 바꾸지 않는다.
@Observable @MainActor public final class CaptureSessionModel {
    /// Tab 순환 순서. `RecordCaptureKind.activity`는 탭으로 노출하지 않는다.
    public static let tabOrder: [CaptureKind] = [.memo, .task, .secret]

    /// 현재 활성 탭.
    public private(set) var tab: CaptureKind

    /// 메모 탭 전용 일반 초안. `kind == .memo` 고정.
    public let memoDraft: CaptureModel
    /// 업무 탭 전용 일반 초안. `kind == .task` 고정.
    public let taskDraft: CaptureModel

    public private(set) var recoveredKinds: Set<CaptureKind> = []
    public private(set) var checkpointMessage: String?
    public private(set) var checkpointFailed = false
    @ObservationIgnored private let draftStore: CaptureDraftStore
    @ObservationIgnored private var checkpointTask: Task<Void, Never>?
    @ObservationIgnored private var submissionCleanupPending = false
    @ObservationIgnored private var environment: AppEnvironment?
    /// `markSessionCompleted()` 이후 다음 `beginSession()`이 새 세션으로 시작해야 함을 표시한다.
    @ObservationIgnored private var pendingNewSession = true

    public init(environment: AppEnvironment) {
        self.environment = environment
        draftStore = CaptureDraftStore(directory: environment.options.paths.dataRoot.appendingPathComponent("capture-drafts"),
                                       ids: environment.options.ids)
        tab = environment.settings.defaultCaptureKind
        memoDraft = CaptureModel(environment: environment)
        taskDraft = CaptureModel(environment: environment)
        // 초안 종류는 설정 기본값과 무관하게 고정한다.
        memoDraft.kind = .memo
        taskDraft.kind = .task
        for (kind, draft) in [(CaptureKind.memo, memoDraft), (.task, taskDraft)] {
            do {
                let recordKind: RecordCaptureKind = kind == .memo ? .memo : .task
                if let saved = try draftStore.load(recordKind),
                   let value = try CaptureDraftReceipts(repo: environment.repo).resolve(saved, kind: recordKind) {
                    draft.restore(value); recoveredKinds.insert(kind); pendingNewSession = false
                }
            } catch { checkpointMessage = "일부 일반 초안을 읽지 못했습니다. 다른 탭의 초안은 유지됩니다."; checkpointFailed = true }
        }
        memoDraft.onDraftChanged = { [weak self] in self?.scheduleCheckpoint() }
        taskDraft.onDraftChanged = { [weak self] in self?.scheduleCheckpoint() }
        memoDraft.onSubmissionCommitted = { [weak self] in self?.submissionCommitted(kind: .memo) }
        taskDraft.onSubmissionCommitted = { [weak self] in self?.submissionCommitted(kind: .task) }
    }

    private func submissionCommitted(kind: CaptureKind) {
        forceFixedKinds()
        recoveredKinds.remove(kind)
        submissionCleanupPending = true
        _ = flushCheckpoints()
    }

    public func continueRecoveredDraft() { recoveredKinds.remove(tab) }

    private func scheduleCheckpoint() {
        checkpointTask?.cancel()
        checkpointMessage = submissionCleanupPending
            ? "기록은 저장되었습니다. 일반 초안 보관 상태 갱신 대기 중…" : "일반 초안 저장 대기 중…"
        checkpointTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard !Task.isCancelled else { return }
            _ = self?.flushCheckpoints()
        }
    }

    /// Called before application termination; false keeps the process and editable drafts alive.
    @discardableResult public func flushCheckpoints() -> Bool {
        checkpointTask?.cancel(); checkpointTask = nil
        guard environment != nil else { return true }
        do {
            try draftStore.save(isEmpty(memoDraft) ? nil : memoDraft.checkpoint(), kind: .memo)
            try draftStore.save(isEmpty(taskDraft) ? nil : taskDraft.checkpoint(), kind: .task)
            checkpointMessage = "일반 초안이 이 Mac에 저장되었습니다."
            checkpointFailed = false
            submissionCleanupPending = false
            return true
        } catch {
            checkpointMessage = submissionCleanupPending
                ? "기록은 저장되었습니다. 일반 초안 보관 상태를 갱신하지 못했습니다. 입력은 유지됩니다. 다시 시도하세요."
                : "일반 초안을 보존하지 못했습니다. 입력은 유지됩니다. 저장을 다시 시도하세요."
            checkpointFailed = true
            return false
        }
    }

    // MARK: - 탭

    public func select(_ tab: CaptureKind) { self.tab = tab }

    /// `memo → task → secret → memo`. `backwards`면 역순.
    public func cycleTab(backwards: Bool) {
        let order = Self.tabOrder
        guard let index = order.firstIndex(of: tab) else { return }
        let count = order.count
        let offset = backwards ? (index - 1 + count) : (index + 1)
        tab = order[offset % count]
    }

    /// Secret 탭이면 nil. 일반 탭이면 해당 탭의 초안.
    public var activeDraft: CaptureModel? {
        switch tab {
        case .memo: return memoDraft
        case .task: return taskDraft
        case .secret: return nil
        }
    }

    public var isSecretTab: Bool { tab == .secret }

    // MARK: - 세션

    /// 패널을 열 때 호출한다.
    ///
    /// 열 때마다 `tab = settings.defaultCaptureKind`로 시작한다. 설정의 기본 입력 유형이
    /// 바뀌었으면 다음 열기부터 새 기본값을 따른다.
    /// 진행 중 초안(Esc 닫기로 남은 `memoDraft`/`taskDraft`)은 지우지 않는다 —
    /// 사용자가 ⌘2 등으로 해당 유형 탭에 가면 이어서 쓸 수 있다.
    /// 새 세션(두 일반 초안이 비어 있고 직전 저장 성공 후)이면 기존대로
    /// `startNewSession()`으로 두 초안을 기본값으로 되돌린다.
    ///
    /// - Parameter defaultDate: 지정한 날짜 화면에서 기록을 시작할 때 넘긴다.
    ///   비어 있는 일반 초안(`memoDraft`/`taskDraft`)의 업무일만 그 날짜로 맞춘다.
    ///   사용자가 입력 중인 초안의 업무일은 절대 덮어쓰지 않는다.
    public func beginSession(defaultDate: WorkDate? = nil) {
        if let environment { tab = environment.settings.defaultCaptureKind }
        if pendingNewSession && draftsEmpty {
            startNewSession()
        }
        if let defaultDate {
            if isEmpty(memoDraft) { memoDraft.workDate = defaultDate }
            if isEmpty(taskDraft) { taskDraft.workDate = defaultDate }
        }
        // 메인 화면에서 취소·재개한 업무도 다시 열자마자 후보에 반영한다.
        // 초안 본문과 명시적으로 선택한 대상은 그대로 둔다.
        memoDraft.reloadCandidates()
        taskDraft.reloadCandidates()
        pendingNewSession = false
    }

    /// 특정 업무의 진행 기록 입력으로 빠른 입력 패널을 준비한다.
    ///
    /// - 업무 탭을 선택하고, 저장되지 않은 업무 초안이 없으면 기존 업무 대상과
    ///   진행 기록 추가 동작, `defaultDate`를 채운다.
    /// - 업무 초안에 사용자 입력이 남아 있으면 덮어쓰지 않고 `false`를 반환한다.
    /// - Secret 탭·값은 건드리지 않는다.
    @discardableResult
    public func prepareTaskActivity(taskId: String, defaultDate: WorkDate? = nil) -> Bool {
        beginSession(defaultDate: defaultDate)
        select(.task)
        guard isEmpty(taskDraft) else { return false }
        taskDraft.taskSelection = .existing(taskId)
        taskDraft.taskAction = .addActivity
        if let defaultDate { taskDraft.workDate = defaultDate }
        taskDraft.reloadCandidates()
        return true
    }

    /// 해당 유형 탭에 사용자가 이어 쓸 초안이 남아 있는지.
    ///
    /// `memo`/`task`는 본문·프로젝트·태그·관련 기록이나 업무 검색어·선택·설정이 남아 있으면
    /// `true`이며 `draftsEmpty`와 같은 판정 기준을 쓴다.
    /// `secret`은 이 모델이 Secret 초안을 소유하지 않으므로 항상 `false`다(앱이 `SecretsModel`로 판단).
    public func hasDraft(_ kind: CaptureKind) -> Bool {
        switch kind {
        case .memo: return !isEmpty(memoDraft)
        case .task: return !isEmpty(taskDraft)
        case .secret: return false
        }
    }

    /// 활성 일반 탭만 새 초안으로 비운다. 다른 탭의 초안과 기본 입력 유형은 유지한다.
    /// Secret 값은 소유하지 않으며 Secret 탭에서는 아무 작업도 하지 않는다.
    @discardableResult public func startNewOrdinaryDraft() -> Bool {
        guard let draft = activeDraft, !draft.isSubmitting, draft.pendingCompletion == nil else { return false }
        do { try draftStore.save(nil, kind: tab == .memo ? .memo : .task) }
        catch {
            checkpointMessage = "초안을 폐기하지 못했습니다. 작성 내용은 유지됩니다. 다시 시도하세요."
            checkpointFailed = true
            return false
        }
        guard draft.startNewDraft() else { return false }
        forceFixedKinds()
        recoveredKinds.remove(tab)
        _ = flushCheckpoints()
        pendingNewSession = false
        return true
    }

    /// 일반 탭에서만 활성 초안을 저장한다.
    ///
    /// Secret 탭에서는 아무 것도 호출하지 않고 `false`를 반환한다.
    /// Secret 저장은 패널의 `SecretCaptureView`가 담당한다.
    @discardableResult
    public func submitOrdinary() -> Bool {
        guard !isSecretTab, !recoveredKinds.contains(tab), let draft = activeDraft else { return false }
        let saved = draft.submit()
        // `CaptureModel.submit()` 성공 시 `resetDefaults()`가 kind를 설정값으로 되돌릴 수 있다.
        // 초안 종류는 고정 계약이므로 다시 보정한다.
        forceFixedKinds()
        return saved
    }

    /// 저장 성공 후 패널이 닫힐 때 호출한다. 다음 `beginSession()`이 새 세션으로 시작한다.
    public func markSessionCompleted() {
        pendingNewSession = true
    }

    /// 두 초안과 저장소 참조를 놓는다. 백업 복원 등에서 DB를 붙잡지 않게 한다.
    ///
    /// `memoDraft`/`taskDraft` 자체는 계약상 `public let`이라 유지하지만, 각 초안이
    /// 보유한 `AppEnvironment`·서비스 참조는 `detach()`로 즉시 놓는다. 이후 메서드 호출은 무해하다.
    public func detach() {
        _ = flushCheckpoints()
        checkpointTask?.cancel()
        memoDraft.onDraftChanged = nil
        taskDraft.onDraftChanged = nil
        memoDraft.onSubmissionCommitted = nil
        taskDraft.onSubmissionCommitted = nil
        memoDraft.detach()
        taskDraft.detach()
        environment = nil
    }

    // MARK: - 내부

    private func startNewSession() {
        if let environment { tab = environment.settings.defaultCaptureKind }
        memoDraft.resetDefaults()
        taskDraft.resetDefaults()
        forceFixedKinds()
    }

    private func forceFixedKinds() {
        memoDraft.kind = .memo
        taskDraft.kind = .task
    }

    /// 날짜만 바뀐 빈 초안은 제외한다. 날짜 경과를 사용자 편집으로 간주하지 않는다.
    private var draftsEmpty: Bool { isEmpty(memoDraft) && isEmpty(taskDraft) }

    private func isEmpty(_ draft: CaptureModel) -> Bool {
        !draft.hasPersistentDraft(kind: draft === taskDraft ? .task : .memo)
    }
}
