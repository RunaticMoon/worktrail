#if os(macOS)
import SwiftUI
import WorkLogCore

struct ActivityIntegrationSettingsView: View {
    @Bindable var model: ActivityIntegrationsModel
    var onImported: () -> Void
    @State private var tokenToRemove: ActivitySource?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("앱 실행 시 바로, 실행 중에는 1시간마다 최근 기록을 가져와 실제 활동 날짜의 GitHub·Jira 목록에 저장합니다. 다음 수집에서도 같은 기록을 중복 저장하지 않습니다.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            connectionFields($model.draft.github, token: $model.githubToken)
            connectionFields($model.draft.jira, token: $model.jiraToken)
            Text("GitHub: 본인 push·PR·리뷰·이슈 이벤트와 다른 사람이 병합한 본인 PR. Jira: JQL 범위 안에서 본인이 만든 이슈·변경 이력·작업 시간 기록. 업무 상태는 자동 변경하지 않습니다.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("사내망/VPN에 연결된 Mac에서 수집합니다. GitHub 이벤트는 서버 보존 기간과 최대 300개 제한이 있으며, 처음에는 7일 전부터 오늘까지 가져옵니다. 수집 기록은 일반 기록과 같은 검색·보고서·AI 설정을 따릅니다.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            agentSessionFields
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { actionButtons }
                VStack(alignment: .leading, spacing: 8) { actionButtons }
            }
            if let message = model.message {
                Text(message).font(.callout).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.disabled(model.isRunning)
    }

    @ViewBuilder private var actionButtons: some View {
        Button("활동 수집 설정 저장") { model.save() }
            .disabled(!model.isLoaded || !model.isDirty || model.isRunning)
            .worklogHelp("활동 수집 주소·계정·토큰 설정 저장")
        Button("지금 가져오기") {
            Task { await model.sync(manual: true); onImported() }
        }
        .disabled(!model.isLoaded || model.isDirty || model.isRunning)
        .worklogHelp("저장한 설정으로 GitHub·Jira 최근 활동과 AI 세션 즉시 수집")
        if model.isRunning {
            ProgressView().controlSize(.small)
                .accessibilityLabel("활동 기록 가져오는 중")
        }
    }

    private var agentSessionFields: some View {
        GroupBox("AI 작업 세션") {
            VStack(alignment: .leading, spacing: 12) {
                Text("이 Mac에서 사용한 AI 도구의 어제까지 최근 7일 세션을 AI로 정리해 날짜와 작업 폴더별 기록으로 남깁니다. 성과 리포트에도 반영합니다.")
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(AgentSessionTool.allCases, id: \.self) { tool in
                    Toggle(tool.title, isOn: Binding(
                        get: { model.draft.agentTools?.contains(tool) == true },
                        set: { isOn in
                            let current = Set(model.draft.agentTools ?? [])
                            let updated = AgentSessionTool.allCases.filter { $0 == tool ? isOn : current.contains($0) }
                            model.draft.agentTools = updated.isEmpty ? nil : updated
                        }))
                        .accessibilityIdentifier("activity-agent-\(tool.rawValue)")
                }
                Text("켜면 내가 입력한 요청의 앞부분과 하루의 마지막 응답이 설정한 AI 서비스로 전송됩니다. 토큰·비밀번호 형태의 값은 가리고 도구 실행 결과와 파일 내용은 보내지 않지만, 요청에 적은 업무 내용은 포함됩니다.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private func connectionFields(_ connection: Binding<ActivityConnection>, token: Binding<String>) -> some View {
        let source = connection.wrappedValue.source
        GroupBox(source.title) {
            VStack(alignment: .leading, spacing: 12) {
                Toggle("매일 수집", isOn: connection.enabled)
                TextField(source == .github ? "서버 주소 (https://github.company.com)" : "사이트 주소 (https://company.atlassian.net)", text: connection.baseURL)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("activity-\(source.rawValue)-base-url")
                if source == .jira {
                    Text("Scoped API 토큰은 https://api.atlassian.com/ex/jira/<cloudId> 주소를 사용하세요.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                TextField(source == .github ? "GitHub 사용자 이름" : "Atlassian 이메일", text: connection.account)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("activity-\(source.rawValue)-account")
                SecureField("API 토큰 (비워두면 기존 값 유지)", text: token)
                    .accessibilityIdentifier("activity-\(source.rawValue)-token")
                if source == .jira {
                    TextField("수집할 이슈 JQL", text: connection.jiraJQL, axis: .vertical)
                        .lineLimit(2...5).autocorrectionDisabled()
                        .accessibilityIdentifier("activity-jira-jql")
                }
                Button("이 연결의 저장된 토큰 삭제…", role: .destructive) { tokenToRemove = source }
                    .disabled(connection.wrappedValue.baseURL.isEmpty)
                    .worklogHelp("Keychain에 저장된 \(source.title) API 토큰 삭제")
                    .confirmationDialog("\(source.title) 저장된 토큰을 삭제할까요?", isPresented: Binding(
                        get: { tokenToRemove == source }, set: { if !$0 && tokenToRemove == source { tokenToRemove = nil } })) {
                        Button("토큰 삭제", role: .destructive) { model.removeToken(for: source); tokenToRemove = nil }
                        Button("취소", role: .cancel) { tokenToRemove = nil }
                    } message: {
                        Text("이 연결의 토큰을 Keychain에서 삭제합니다. 활동 수집을 다시 하려면 토큰을 새로 입력해 저장해야 합니다.")
                    }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
#endif
