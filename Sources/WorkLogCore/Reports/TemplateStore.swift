import Foundation

/// 업무별 프롬프트 템플릿 저장소.
///
/// - 기본값(P-00 ~ P-07)을 시드하고, 사용자 수정은 새 버전으로 남긴다(템플릿 버전은 불변).
/// - 팀 변경 문구는 복제로 분리한다.
/// - AI 호출·네트워크·Secret은 다루지 않는다.
///
/// 원본 규칙: docs/mac_worklog_ai_handoff/05_RUNTIME_PROMPTS.md §0, §1.
public final class TemplateStore {

    private let repo: WorkRepository
    private var db: SQLiteDatabase { repo.db }
    private var clock: Clock { repo.clock }
    private var ids: IDGenerator { repo.ids }

    public init(repo: WorkRepository) {
        self.repo = repo
    }

    // MARK: - 시드

    /// 없는 기본 템플릿만 version 1로 삽입하고 active로 설정한다.
    /// 이미 있는 id는 절대 덮어쓰지 않는다(사용자 수정 보존). 삽입한 템플릿 개수를 반환한다.
    @discardableResult
    public func seedDefaults() throws -> Int {
        var inserted = 0
        try db.transaction {
            for template in DefaultPrompts.all {
                if try db.queryOneV("SELECT 1 AS x FROM report_template WHERE id = ?", template.id) != nil {
                    continue
                }
                let versionId = ids.make()
                try db.runV("""
                    INSERT INTO report_template (id, purpose, name, active_version_id, archived_at)
                    VALUES (?, ?, ?, NULL, NULL)
                    """, template.id, template.purpose.rawValue, template.name)
                try insertVersion(id: versionId, templateId: template.id, version: 1,
                                  instructions: template.instructions,
                                  outputExample: template.outputExample, skillRef: nil,
                                  createdAt: clock.now())
                try db.runV("UPDATE report_template SET active_version_id = ? WHERE id = ?",
                            versionId, template.id)
                inserted += 1
            }
        }
        return inserted
    }

    // MARK: - 조회

    public func template(id: String) throws -> ReportTemplate? {
        try db.queryOneV("SELECT * FROM report_template WHERE id = ?", id).map { try templateRow($0) }
    }

    /// name, id 순. 기본은 보관되지 않은 템플릿만.
    public func templates(purpose: TemplatePurpose? = nil, includeArchived: Bool = false) throws -> [ReportTemplate] {
        var sql = "SELECT * FROM report_template WHERE 1 = 1"
        var params: [SQLBindable] = []
        if let purpose {
            sql += " AND purpose = ?"
            params.append(purpose.rawValue)
        }
        if !includeArchived {
            sql += " AND archived_at IS NULL"
        }
        sql += " ORDER BY name ASC, id ASC"
        return try db.query(sql, params).map { try templateRow($0) }
    }

    /// version 오름차순.
    public func versions(templateId: String) throws -> [TemplateVersion] {
        try db.queryV("""
            SELECT * FROM template_version WHERE template_id = ? ORDER BY version ASC
            """, templateId).map { try versionRow($0) }
    }

    public func version(id: String) throws -> TemplateVersion? {
        try db.queryOneV("SELECT * FROM template_version WHERE id = ?", id).map { try versionRow($0) }
    }

    public func activeVersion(templateId: String) throws -> TemplateVersion? {
        guard let template = try template(id: templateId), let activeId = template.activeVersionId else {
            return nil
        }
        return try version(id: activeId)
    }

    // MARK: - 쓰기

    /// 새 버전 = max(version)+1, active로 설정한다.
    /// active와 instructions·outputExample·skillRef가 모두 같으면 새 버전을 만들지 않고 active를 반환한다.
    /// instructions가 trim 후 비면 validation 오류.
    public func saveNewVersion(templateId: String, instructions: String, outputExample: String,
                               skillRef: String?) throws -> TemplateVersion {
        guard try template(id: templateId) != nil else {
            throw WorkLogError.notFound("template \(templateId)")
        }
        if instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw WorkLogError.validation("템플릿 지침이 비어 있습니다.")
        }
        return try db.transaction {
            if let active = try activeVersion(templateId: templateId),
               active.instructions == instructions,
               active.outputExample == outputExample,
               active.skillRef == skillRef {
                return active
            }
            let next = try db.scalarIntV("SELECT COALESCE(MAX(version), 0) + 1 FROM template_version WHERE template_id = ?",
                                         templateId)
            let versionId = ids.make()
            try insertVersion(id: versionId, templateId: templateId, version: next,
                              instructions: instructions, outputExample: outputExample,
                              skillRef: skillRef, createdAt: clock.now())
            try db.runV("UPDATE report_template SET active_version_id = ? WHERE id = ?", versionId, templateId)
            guard let saved = try version(id: versionId) else {
                throw WorkLogError.storage("template_version \(versionId) 삽입 후 조회 실패")
            }
            return saved
        }
    }

    /// 이전 버전으로 되돌리기. 새 버전을 만들지 않고 active 포인터만 바꾼다.
    /// 다른 템플릿의 버전이면 validation 오류.
    public func setActiveVersion(templateId: String, versionId: String) throws {
        guard try template(id: templateId) != nil else {
            throw WorkLogError.notFound("template \(templateId)")
        }
        guard let target = try version(id: versionId) else {
            throw WorkLogError.notFound("template_version \(versionId)")
        }
        guard target.templateId == templateId else {
            throw WorkLogError.validation("버전 \(versionId)는 템플릿 \(templateId)의 것이 아닙니다.")
        }
        try db.transaction {
            _ = try db.runV("UPDATE report_template SET active_version_id = ? WHERE id = ?", versionId, templateId)
        }
    }

    /// 팀 변경용 복제. 새 id, 같은 purpose, 새 name, 원본 active 버전 내용을 version 1로 복사한다.
    /// 원본은 변하지 않는다.
    public func clone(templateId: String, newName: String) throws -> ReportTemplate {
        guard let source = try template(id: templateId) else {
            throw WorkLogError.notFound("template \(templateId)")
        }
        guard let sourceActive = try activeVersion(templateId: templateId) else {
            throw WorkLogError.validation("복제할 active 버전이 없습니다: \(templateId)")
        }
        let newId = ids.make()
        let newVersionId = ids.make()
        return try db.transaction {
            try db.runV("""
                INSERT INTO report_template (id, purpose, name, active_version_id, archived_at)
                VALUES (?, ?, ?, NULL, NULL)
                """, newId, source.purpose.rawValue, newName)
            try insertVersion(id: newVersionId, templateId: newId, version: 1,
                              instructions: sourceActive.instructions,
                              outputExample: sourceActive.outputExample,
                              skillRef: sourceActive.skillRef, createdAt: clock.now())
            try db.runV("UPDATE report_template SET active_version_id = ? WHERE id = ?", newVersionId, newId)
            guard let created = try template(id: newId) else {
                throw WorkLogError.storage("report_template \(newId) 삽입 후 조회 실패")
            }
            return created
        }
    }

    public func archive(templateId: String) throws {
        try db.transaction {
            let n = try db.runV("UPDATE report_template SET archived_at = ? WHERE id = ?",
                                clock.now(), templateId)
            if n == 0 { throw WorkLogError.notFound("template \(templateId)") }
        }
    }

    /// purpose의 기본 사용 템플릿. 보관되지 않은 것 중 DefaultPrompts id 우선, 없으면 name 순 첫 번째.
    public func preferredTemplate(for purpose: TemplatePurpose) throws -> ReportTemplate? {
        let candidates = try templates(purpose: purpose)
        let defaultId = DefaultPrompts.template(for: purpose).id
        if let preferred = candidates.first(where: { $0.id == defaultId }) {
            return preferred
        }
        return candidates.first
    }

    /// AI 지시문 조립.
    /// 공통 보호 규칙 → 저장된 작업 지침·문체 예시 → 앱 필수 출력 계약 순으로 조립한다.
    /// 문체 예시는 JSON 반환 형식을 대체하지 않는다. 저장된 버전은 변경하지 않는다.
    public func composeInstructions(versionId: String) throws -> String {
        guard let version = try version(id: versionId) else {
            throw WorkLogError.notFound("template_version \(versionId)")
        }
        var composed = DefaultPrompts.commonInstructions + "\n\n" + version.instructions
        if !version.outputExample.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            composed += "\n\n문체 참고용 출력 예시 (JSON 안의 문장에만 적용):\n" + version.outputExample
            composed += "\n\n예시의 문체만 JSON 안의 문장에 반영한다. 최종 응답은 지정된 JSON 객체 하나만 반환한다. 일반 텍스트 보고서, 코드 펜스, 앞뒤 설명은 반환하지 않는다."
        }
        let purpose = try template(id: version.templateId)?.purpose
        if purpose == .submissionWeekly {
            // 사용자 템플릿에서 반환 형식을 지웠거나 예전 버전의 문체 예시를 사용해도
            // 실제 디코더와 turn/start.outputSchema의 계약을 실행 시점에 명시한다.
            composed += """


            앱 필수 주간보고 계약:
            팀별 지침과 출력 예시는 groups의 heading과 항목의 text를 다듬는 문체 참고다. 아래 앱 계약을 바꾸지 않는다.
            입력 업무와 지난주 종료 상태는 facts.tasks, 이번 주 확정 계획은 facts.confirmedPlans에 있다. 상태·날짜·계획은 입력 facts를 따른다.
            submissionDraft는 앱이 실제 업무, 확정 계획, GitHub·Jira 이슈로 계산한 제출용 초안이다. 지침에서 말하는 reportableTasks는 이 초안의 항목을 뜻한다.
            submissionDraft의 모든 항목을 한 번씩 유지한다. 항목을 새로 만들거나 합치거나 나누거나 삭제하지 않는다.
            각 항목의 itemId, category, taskIds, projectIds, planItemIds를 submissionDraft와 동일하게 보존한다. 임의 ID나 예시 ID를 만들거나 다른 업무의 ID로 바꾸지 않는다.
            항목의 text만 업무 제목과 관련 근거를 바탕으로 간결하게 다듬는다. 상태만 변경한 업무도 보고 대상이며, evidenceIds가 []라고 항목을 삭제하지 않는다. 근거가 없으면 수행 내용이나 결과를 덧붙이지 않는다.
            taskIds가 []인 항목은 업무로 등록하지 않은 GitHub·Jira 이슈다. facts.issues에서 evidenceIds가 같은 이슈의 title과 detail, 근거 원문을 바탕으로 무엇을 했는지 쓰고, taskIds는 []로 두고 evidenceIds를 비우지 않는다. 링크가 있으면 앱이 종류 이름으로 표시하므로 문장에 이슈 이름(PAY-12, repo#42)이나 URL을 중복해 넣지 않는다. 링크가 없으면 원본을 찾을 수 있게 이슈 이름을 남긴다.
            업무 항목의 evidenceIds에 GitHub·Jira 근거가 있으면 그 작업 내용도 text에 반영한다.
            세부작업은 각 항목의 subitems에 submissionDraft의 subitems와 같은 순서·개수로 text만 다듬는다. 세부작업의 category·taskIds·planItemIds·evidenceIds·links는 앱이 유지하므로 바꾸거나 추가·삭제하지 않는다.
            groupings는 업무에 연결되지 않은 PR·이슈(taskIds가 []) 항목을 다른 항목 아래 세부작업으로 묶는 제안에만 쓴다. parentItemId와 childItemIds는 submissionDraft의 항목 itemId만 쓰고, 기존 업무 항목이나 세부작업이 있는 항목을 옮기지 않는다. 묶음은 두 단계까지만 하며 순환·중첩을 만들지 않는다. 묶어도 항목의 category·taskIds·projectIds·planItemIds·evidenceIds를 바꾸지 않고 업무를 새로 만들지 않는다.
            evidenceIds에는 해당 항목의 submissionDraft.evidenceIds나 해당 업무의 facts.sources ID만 사용하고, submissionDraft 항목의 기존 evidenceIds는 빼지 않는다. 메모는 facts.memoLinksAccepted에서 해당 업무에 승인된 연결을 확인한 경우에만 항목 근거로 사용한다.
            링크와 `  ㄴ` 들여쓰기·URL 표기는 앱이 붙인다. 문장에 긴 URL을 넣지 않는다.
            독립 메모, 기록 없음, 확정 계획 없음 같은 안내는 reviewNotes에만 작성한다. 이 내용을 완료·진행·예정 항목으로 만들거나 임의 업무에 연결하지 않는다.
            submissionDraft의 reviewNotes도 보존한다. 제출할 항목이 없으면 groups를 []로 두고 이유를 reviewNotes에 적는다.
            category는 completed / in_progress / planned만 사용한다. 완료·진행·예정 표기는 앱이 렌더링한다.
            각 항목의 taskIds는 submissionDraft와 같아야 한다. 업무 ID가 있는 항목을 []로 바꾸거나 null을 반환하지 않는다.
            아래 JSON Schema의 모든 필드를 포함한다. 내용이 없는 배열은 생략하거나 null로 바꾸지 않고 []로 반환한다.
            최종 응답은 이 계약에 맞는 JSON 객체 하나만 반환한다.
            앱 필수 출력 JSON Schema:
            """
            // 지시문도 AI 입력 digest에 포함되므로 키 순서를 고정한다.
            composed += "\n" + (try StableJSON.string(SubmissionOutputSchema.schema))
        }
        if purpose == .performanceDaily || purpose == .performancePeriodic {
            // Daily 템플릿은 "P-03과 동일한 계약"이라고만 적혀 있어 형식을 여기서 함께 보내야 한다.
            composed += """


            앱 필수 상세 리포트 계약:
            위 지침은 내용과 문체에 적용하고, 반환 형식은 아래 앱 계약을 따른다. 입력 사실은 모두 facts에 있다.
            periodType은 facts.periodType 값을 그대로 쓴다. taskIds, projectIds, evidenceIds에는 facts.tasks, facts.projects, facts.sources에 있는 ID만 쓰고 임의 ID나 예시 ID를 만들지 않는다.
            itemId는 리포트 전체에서 서로 다르게 붙인다.
            각 항목의 text에는 업무 제목을 넣어 그 문장만 읽어도 어느 업무인지 알 수 있게 한다. 상태만 적은 "기준 시점 상태는 진행 중임" 같은 문장은 쓰지 않는다. 같은 업무의 항목은 이어서 배치한다.
            text, reason, warnings에는 ID, 필드 이름, 영문 상태값(in_progress 등)을 쓰지 않고 출력 언어의 일반 낱말로 쓴다(한국어면 예정·진행·보류·완료·취소).
            kind가 state인 항목은 업무 하나에 최대 한 번만 만들고 taskIds에 그 업무 하나만 넣는다. 수행 내용은 kind가 activity인 항목으로 쓴다.
            activity 항목의 projectIds에는 인용한 근거(facts.sources)의 projectIds에 있는 프로젝트만 넣는다. 근거의 projectIds가 비어 있으면 그 업무의 프로젝트가 하나일 때만 넣고, 여러 개면 []로 둔다.
            facts.issues는 앱이 기간 안의 GitHub·Jira 활동을 이슈·PR 단위로 묶은 목록이다. 일간·주간 리포트에는 모든 이슈를 한 번씩 activity 항목으로 다루고, 그보다 긴 기간에는 관련된 이슈를 묶어 쓴다.
            이슈 항목의 text에는 이슈 이름(PAY-12, repo#42)과 title, detail에서 확인되는 변화를 쓰고 evidenceIds에 그 이슈의 근거를 넣는다. taskIds는 그 이슈의 taskIds를 쓰며, 비어 있으면 []로 두고 임의 업무에 연결하지 않는다.
            detail에 없는 완료·병합을 쓰지 않는다. 이슈가 끝난 것과 업무 전체가 끝난 것을 구분한다.
            kind가 agent인 source는 사용자가 AI 코딩 도구로 한 작업의 요약이다. 관련된 이슈나 업무의 내용을 보강하는 데 쓰고, 같은 일을 따로 반복하지 않는다.
            업무 상태는 facts.tasks의 statusAtCutoff를 따른다. on_hold 업무는 보류, cancelled 업무는 취소라고 쓰고 업무가 완료되었다고 쓰지 않는다. 일부 작업만 끝났다면 업무 상태와 구분해서 쓴다.
            근거를 찾지 못한 내용은 missingEvidence에 업무마다 최대 한 건, 성과 설명에 꼭 필요한 것만 적는다. 모든 업무에 같은 이유를 반복하지 않는다. 내용이 없는 배열은 생략하거나 null로 바꾸지 않고 []로 반환한다.
            최종 응답은 아래 JSON Schema의 모든 필드를 포함한 JSON 객체 하나만 반환한다.
            앱 필수 출력 JSON Schema:
            """
            composed += "\n" + (try StableJSON.string(PerformanceOutputSchema.schema))
        }
        return composed
    }

    // MARK: - 내부

    private func insertVersion(id: String, templateId: String, version: Int, instructions: String,
                               outputExample: String, skillRef: String?, createdAt: Date) throws {
        try db.runV("""
            INSERT INTO template_version
                (id, template_id, version, instructions, output_example, skill_ref, created_at)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            """, id, templateId, version, instructions, outputExample, skillRef, createdAt)
    }

    private func templateRow(_ row: SQLRow) throws -> ReportTemplate {
        guard let id = row.string("id"), let purposeRaw = row.string("purpose"),
              let purpose = TemplatePurpose(rawValue: purposeRaw), let name = row.string("name") else {
            throw WorkLogError.storage("report_template row 손상")
        }
        return ReportTemplate(id: id, purpose: purpose, name: name,
                              activeVersionId: row.string("active_version_id"),
                              archivedAt: row.date("archived_at"))
    }

    private func versionRow(_ row: SQLRow) throws -> TemplateVersion {
        guard let id = row.string("id"), let templateId = row.string("template_id"),
              let version = row.int("version"), let instructions = row.string("instructions"),
              let outputExample = row.string("output_example") else {
            throw WorkLogError.storage("template_version row 손상")
        }
        return TemplateVersion(id: id, templateId: templateId, version: version,
                               instructions: instructions, outputExample: outputExample,
                               skillRef: row.string("skill_ref"),
                               createdAt: row.date("created_at") ?? Date(timeIntervalSince1970: 0))
    }
}
