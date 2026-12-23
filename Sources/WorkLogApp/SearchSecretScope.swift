#if os(macOS)
import SwiftUI
import AppKit
import WorkLogCore

// App-only identities: Secret metadata and rows never enter SearchModel or its snapshot.
enum SearchScope: Hashable, CaseIterable {
    // Display order also defines number shortcuts and Control-Tab navigation.
    case all, records, tasks, secret, reports

    var title: String {
        switch self {
        case .all: return "전체"
        case .records: return "기록"
        case .tasks: return "업무"
        case .secret: return "Secret"
        case .reports: return "리포트"
        }
    }

    var shortcutNumber: Int { (Self.allCases.firstIndex(of: self) ?? 0) + 1 }
}
enum SearchResultSelection: Hashable {
    case record(SearchHitKey)
    case secret(String)
}

struct SearchSecretSelection {
    var selectedTitleId: String?
    var openedId: String?
    var selectedRowId: String?
}

/// The detail step shows keys and masks only. SearchScreen owns the single query and navigation.
@MainActor struct SearchSecretScope: View {
    @Bindable var model: SecretsModel
    @Binding var selection: SearchSecretSelection
    let onBack: () -> Void
    var onOpenSecrets: (() -> Void)?
    @Environment(\.colorSchemeContrast) private var contrast
    @FocusState private var rowFocus: String?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(model.title).font(.headline)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 8)
                        Button("검색 결과로 돌아가기", action: onBack)
                            .fixedSize()
                            .worklogHelp("검색 결과로 돌아가기", keys: "Esc · ⌘←")
                    }
                    Label("Secret은 AI로 보내지 않습니다", systemImage: "lock.fill")
                        .font(.callout).foregroundStyle(WorkLogTheme.muted)
                        .accessibilityLabel("Secret은 AI로 보내지 않습니다")
                    Text("↑↓ 선택 · Return 값 복사 · ⌘E Secret 화면 · Esc 또는 ⌘← 검색 결과로 돌아가기")
                        .font(.callout).foregroundStyle(WorkLogTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("위아래로 선택, Return 값 복사, Command E Secret 화면, Escape 또는 Command 왼쪽 화살표로 검색 결과로 돌아가기")
                    if model.rows.isEmpty {
                        StateView(kind: .empty, title: "저장된 key가 없습니다", detail: "Secret 화면에서 항목을 편집할 수 있습니다.")
                    }
                    ForEach(model.rows) { row in
                        Button {
                            selection.selectedRowId = row.id
                            copySelection()
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text(row.key).font(.body)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                MaskedValueText()
                                Image(systemName: "doc.on.doc").accessibilityHidden(true)
                            }
                            .padding(10)
                            .foregroundStyle(WorkLogTheme.text)
                            .background(selection.selectedRowId == row.id ? WorkLogTheme.accentSoft : WorkLogTheme.surface,
                                in: RoundedRectangle(cornerRadius: 8))
                            .overlay {
                                RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(selection.selectedRowId == row.id
                                        ? (contrast == .increased ? WorkLogTheme.text : WorkLogTheme.accent)
                                        : WorkLogTheme.outlineColor(for: contrast),
                                        lineWidth: selection.selectedRowId == row.id ? 2 : WorkLogTheme.outlineWidth(for: contrast))
                            }
                        }
                        .buttonStyle(.plain).focusable().focused($rowFocus, equals: row.id)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text("\(row.key), 가려진 값, 값 복사"))
                        .accessibilityValue(selection.selectedRowId == row.id ? "선택됨" : "")
                        .worklogHelp("값 복사", keys: "Return")
                        .id(row.id)
                    }
                    // SecretsModel uses fixed feedback; never interpolate a value here.
                    if let message = model.message {
                        Label(message, systemImage: "info.circle")
                            .font(.callout).fixedSize(horizontal: false, vertical: true)
                    }
                    if let onOpenSecrets {
                        Button("Secret 화면 열기", action: onOpenSecrets)
                            .worklogHelp("Secret 화면에서 편집", keys: "⌘E")
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(1)
            }
            .onChange(of: selection.selectedRowId) { _, id in
                rowFocus = id
                if let id { proxy.scrollTo(id) }
            }
            .onAppear {
                rowFocus = selection.selectedRowId
                if let id = selection.selectedRowId { proxy.scrollTo(id) }
            }
        }
        .onChange(of: rowFocus) { _, id in if let id { selection.selectedRowId = id } }
    }

    private func copySelection() {
        guard !model.isLocked, !model.isEditing, !model.hasUnsavedDraft, !model.hasRecoverableDraft,
              model.selectedId == selection.openedId,
              let row = model.rows.first(where: { $0.id == selection.selectedRowId }) else { return }
        model.copyRow(row)
    }
}
#endif
