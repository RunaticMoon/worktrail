#if os(macOS)
import SwiftUI
import WorkLogCore

@MainActor
struct QuizCard: View {
    @Bindable var model: QuizModel
    let reportDate: WorkDate
    var calendar: WorkCalendar = WorkCalendar()
    var onOpenSettings: (() -> Void)? = nil
    @State private var retryAction: RetryAction = .generate
    private enum RetryAction { case generate, record(String, SupplementOutcome) }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("답변 없이도 보고서를 복사·확정할 수 있습니다.")
                .font(.callout).foregroundStyle(WorkLogTheme.muted).fixedSize(horizontal: false, vertical: true)
            Text("답변은 성과 근거로 기록되며, 팀 제출용 본문에 자동으로 들어가지 않습니다.")
                .font(.caption).foregroundStyle(WorkLogTheme.muted).fixedSize(horizontal: false, vertical: true)
            Button("질문 생성") { generate() }
                .disabled(!model.canGenerate || model.remainingCount > 0)
                .worklogHelp("기록에서 보충할 성과 질문 생성 · 남은 질문 처리 후 다시 생성 가능")
            if !model.isAvailable {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        Text("AI에 연결되어 있지 않습니다 · 연결 후 질문을 생성할 수 있습니다.")
                            .font(.callout).foregroundStyle(WorkLogTheme.muted).fixedSize()
                        if let onOpenSettings {
                            Button("설정에서 연결", action: onOpenSettings)
                                .worklogHelp("설정에서 AI 연결 구성하기")
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("AI에 연결되어 있지 않습니다 · 연결 후 질문을 생성할 수 있습니다.")
                            .font(.callout).foregroundStyle(WorkLogTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        if let onOpenSettings {
                            Button("설정에서 연결", action: onOpenSettings)
                                .worklogHelp("설정에서 AI 연결 구성하기")
                        }
                    }
                }
            }
            if model.isGenerating {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                    Text("보충 질문 생성 중…").font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let message = model.message {
                if isFailure(message) {
                    RecoveryNotice(failed: message, preserved: "입력한 답변과 보고서 본문은 그대로 보존됩니다.",
                                   retryTitle: "다시 시도", retry: { retry() })
                        .disabled(model.isGenerating || cannotRetryGeneration)
                } else {
                    InlineNotice(message: message).accessibilityLabel("성과 질문 안내: \(message)")
                }
            }
            if let question = model.currentQuestion {
                Text(progressLabel).font(.callout).accessibilityLabel("성과 질문 \(model.remainingCount)개 남음")
                questionCard(question)
                HStack(spacing: 8) {
                    Button("이전 질문") { model.showPrevious() }.disabled(!hasPrevious(question))
                        .worklogHelp("기록하지 않은 이전 질문 보기 · 답변 입력 유지")
                    Button("다음 질문") { model.showNext() }.disabled(!hasNext(question))
                        .worklogHelp("기록하지 않은 다음 질문 보기 · 답변 입력 유지")
                }
            } else if !model.questions.isEmpty {
                StatusBadge(label: "남은 질문 없음", systemImage: "checkmark.circle", tone: .success)
                DisclosureGroup("질문 기록 \(model.recorded.count)개") {
                    ForEach(model.questions) { question in
                        if let outcome = model.recorded[question.id] {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(question.question).fixedSize(horizontal: false, vertical: true)
                                Label(outcomeTitle(outcome), systemImage: "checkmark.circle").font(.callout)
                            }.padding(.vertical, 4)
                        }
                    }
                }
            } else if model.isAvailable && !model.isGenerating && model.message == nil {
                Text("필요할 때 질문을 생성해 지난주 성과 근거를 보충하세요.").font(.callout).foregroundStyle(WorkLogTheme.muted)
            }
        }.onChange(of: reportDate) { _, _ in model.reset(); retryAction = .generate }
    }
    /// "2 / 5 · 남음 3개" — current question position and remaining questions.
    private var progressLabel: String {
        let total = model.questions.count
        guard total > 0 else { return "남음 \(model.remainingCount)개" }
        let position: Int
        if let current = model.currentQuestion,
           let index = model.questions.firstIndex(where: { $0.id == current.id }) {
            position = index + 1
        } else {
            position = min(model.currentIndex + 1, total)
        }
        return "\(position) / \(total) · 남음 \(model.remainingCount)개"
    }
    private func questionCard(_ question: QuizQuestion) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(question.question).font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
            if let context = question.context { Text(context).font(.callout).foregroundStyle(WorkLogTheme.muted).fixedSize(horizontal: false, vertical: true) }
            ReportRangeLabel(title: "설명 대상 기간", range: question.applies, calendar: calendar)
            TextField("답변", text: Binding(get: { model.answers[question.id] ?? "" }, set: { model.answers[question.id] = $0 }), axis: .vertical)
                .lineLimit(2...6).textFieldStyle(.roundedBorder).accessibilityLabel("\(question.question) 답변")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { actions(question) }
                VStack(alignment: .leading, spacing: 8) { actions(question) }
            }
        }.padding(.vertical, 4)
    }
    @ViewBuilder private func actions(_ question: QuizQuestion) -> some View {
        Button("답변 기록") {
            guard !worklogHasMarkedText else { return }
            record(question.id, outcome: .answered)
        }
            .keyboardShortcut(.return, modifiers: .command)
            .disabled((model.answers[question.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .worklogHelp("답변을 성과 보충 근거로 기록", keys: "⌘Return")
        Button("결과 없음") { record(question.id, outcome: .noResult) }.worklogHelp("확인한 결과 없음으로 기록")
        Button("나중에") { record(question.id, outcome: .later) }.worklogHelp("나중에 답변하기로 기록")
        Button("제외") { record(question.id, outcome: .excluded) }.worklogHelp("이 질문 제외로 기록")
    }
    private func generate() {
        retryAction = .generate
        Task { await model.generate(reportDate: reportDate) }
    }
    private func record(_ id: String, outcome: SupplementOutcome) {
        retryAction = .record(id, outcome)
        model.record(id, outcome: outcome)
    }
    private func isFailure(_ message: String) -> Bool {
        // Match only the model's explicit failure messages; keep validation warnings as notices.
        message.hasPrefix("질문을 생성하지 못했습니다.")
            || message.hasPrefix("질문 생성 상태:")
            || message.hasPrefix("답변을 저장하지 못했습니다.")
    }
    private var cannotRetryGeneration: Bool {
        if case .generate = retryAction { return !model.canGenerate || model.remainingCount > 0 }
        return false
    }
    private func retry() {
        switch retryAction {
        case .generate: if !cannotRetryGeneration { generate() }
        case .record(let id, let outcome): record(id, outcome: outcome)
        }
    }
    private func hasPrevious(_ question: QuizQuestion) -> Bool {
        guard let index = model.questions.firstIndex(where: { $0.id == question.id }) else { return false }
        return model.questions.prefix(index).contains { model.recorded[$0.id] == nil }
    }
    private func hasNext(_ question: QuizQuestion) -> Bool {
        guard let index = model.questions.firstIndex(where: { $0.id == question.id }) else { return false }
        return model.questions.dropFirst(index + 1).contains { model.recorded[$0.id] == nil }
    }
    private func outcomeTitle(_ outcome: SupplementOutcome) -> String {
        switch outcome {
        case .answered: return "답변 기록됨"
        case .noResult: return "확인한 결과 없음으로 기록됨"
        case .later: return "나중에 답변하기로 기록됨"
        case .excluded: return "질문 제외됨"
        }
    }
}
#endif
