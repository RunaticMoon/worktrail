# WorkLog UI/UX · 일일/주간 보고 개선 백로그

최종 갱신: 2026-12-24 13:13 KST (기준 커밋: `2385f71`, Cycle 10 작업 반영)
검증 기준: `AGENTS.md`, `docs/decisions.md`, `docs/ux-components.md`, `docs/ux-flows.md`

> 관찰·검증 환경 참고 (2026-12-24 KST): Cycle 10은 macOS 26 SDK에서 `swift build --build-tests --disable-sandbox`(exit 0), `swift test --disable-sandbox`(1,373개 실행·실패 0, 신규 `DayUIUXPolishTests`·`SettingsUIUXPolishTests`·`TrashUIUXPolishTests`·`TaskNotificationNavigationPolishTests` 17개 포함), `scripts/check-macos.sh`(11단계 전체 통과, 206초)로 확인했다. 다만 이번 세션은 비대화형 셸 검증만 수행했으므로 실제 화면 렌더링, 840·960·1280pt별 시각 배치, 스크린샷·AX 트리 자동 조회, VoiceOver 실제 발화, 한글 IME 조합 동작, 200% 글자 확대, 시스템 '대비 높이기' 실제 전환, 실제 키보드/포커스 이동, 실제 macOS 알림 클릭은 실행하지 못했고 이를 통과로 간주하지 않는다. 아래 `Cycle 10 검증 완료 범위`와 각 항목의 미검증 표기를 함께 본다.

---

## 우선순위 기준
`우선순위 = (사용 빈도 × 불편 정도) ÷ 변경 위험` (높음 / 중간 / 낮음)

---

## 백로그 항목

### [높음] Cycle 1 대상 — 주제: 「오늘」 일일 상태 요약·마감/막힘 가시화 및 일간/주간 연결 (`improve/ux-cycle-1-daily-status`)

#### UX-01 · 오늘 화면 일일 상태 요약 및 이번 주 누적 요약(Core)
- **상태**: 완료 (Ticket 1-1 · Cycle 1 PR)
- **화면**: 오늘 (`DayScreen`)
- **파일:줄**: `Sources/WorkLogCore/Presentation/DayViewModel.swift:4-39`
- **문제**: `DayViewModel`이 `box`와 AI 전용 `aiSummary`만 노출하고, 그날 기준 완료/진행 중/예정/마감 지남/보류/기록 없는 진행 업무 수와 이번 주 누적 현황(주간 완료·기록 수, 주간보고 상태)을 결정적으로 제공하지 않음. 특히 `includeHeldAndCancelled == false` 기본값에서는 보류(막힘) 업무 개수를 알 수 없음.
- **근거**: 코드 근거·미확인 (`DayViewModel.swift:18-29`, `DayBoxService.swift:160-165`)
- **영향**: "오늘 무엇을 했고, 무엇이 진행 중이며, 무엇이 막혔는지" 파악하려면 탭을 옮기고 토글을 켜서 직접 세어야 함.
- **제안**: `DayViewModel`에 결정적 `DayStatusSummary`·`DayWeekSummary` 계산 추가(AI·네트워크·Secret·`Date()` 미사용, `box` 계약 유지) + 단위 테스트.

#### UX-02 · 오늘 화면 상단 일일 상태 요약 스트립 및 주간/일간 보고 연결(App)
- **상태**: 완료 (Ticket 1-2 · Cycle 1 PR)
- **화면**: 오늘 (`DayScreen`)
- **파일:줄**: `Sources/WorkLogApp/DayScreen.swift:32-70`, `141-188`
- **문제**: 상단에 하루 요약 바가 없어 완료·진행·마감 지남·보류 현황을 한눈에 볼 수 없고, 이번 주 누적 현황 및 주간보고/일간 성과자료 바로가기가 우측 `보고서` 메뉴 안에만 숨어 있음. `하루 AI 정리` 펼침 안에서도 일간 성과자료 편집 화면으로 바로 이동할 수 없음.
- **근거**: 코드 근거·미확인 (`DayScreen.swift:32-70`, `141-188`)
- **영향**: 하루 점검과 주간보고·일간 성과자료 간 전환 동선이 김.
- **제안**: 필터 바 위에 간결한 일일 상태 요약 스트립(완료/진행 중/마감 지남/보류 클릭 시 업무 탭+필터 즉시 적용, 보류 클릭 시 `includeHeldAndCancelled` 켜기) + 이번 주 누적·바로가기 표시(960pt 대응 `ViewThatFits`) + `하루 AI 정리` 내 "성과자료에서 열기" 버튼 추가.

#### UX-03 · 오늘 화면 업무 상태 탭 필터·마감 지남/기록 유무 표시·VoiceOver 접근성(App)
- **상태**: 완료 (Ticket 1-3 · Cycle 1 PR)
- **화면**: 오늘 (`DayScreen`)
- **파일:줄**: `Sources/WorkLogApp/DayScreen.swift:225-248`, `292-360`
- **문제**: (1) 미완료 업무의 `dueOn < box.date` 마감 지남 강조(`마감 지남 · 날짜` + 경고 아이콘/톤)가 누락됨(`TaskListScreen`/`ProjectsScreen`과 불일치). (2) `DayTaskRow.hasActivityOnDay`가 표시되지 않아 오늘 기록한 업무와 아직 기록 없는 진행 중 업무 구분 불가. (3) 보류 업무가 토글에 가려져 빈 상태일 때 복구 안내 없음. (4) 업무 행·타임라인 행에 통합 VoiceOver `accessibilityLabel` 누락.
- **근거**: 코드 근거·미확인 (`DayScreen.swift:225-248`, `312-350`)
- **영향**: 마감 지연·기록 누락 업무 파악과 VoiceOver 탐색 품질 저하.
- **제안**: 업무 상태 탭 상단 상태 필터 스트립 + 마감 지남 경고 표기(대비 높이기 대응) + 기록 있음/없음 보조 표기 + 숨겨진 보류 업무 복구 버튼 + 업무/타임라인 행 VoiceOver 라벨 보강.

#### UX-04 · 일간 성과자료 기간 버튼 활성 상태 및 `ReportRangeLabel` 한국어 포함 범위 통일(App)
- **상태**: 완료 (Ticket 1-4 · Cycle 1 PR)
- **화면**: 성과자료(일간 포함) · 주간 계획 · 성과 보충 질문 (`ReportsScreen`, `PlanScreen`, `QuizCard`)
- **파일:줄**: `Sources/WorkLogApp/ReportsScreen.swift:612-650`, `825-832`
- **문제**: (1) `ReportRangeLabel`이 `"2026-10-10부터 2026-10-11 전까지"`처럼 반열린 배타 종료일을 노출해 하루/주간 범위를 하루 길게 오해하기 쉬움. (2) 일간 성과자료의 `어제` 버튼과 주기별 `이번 기간` 버튼이 이미 해당 기간일 때도 비활성화되지 않아 현재 위치를 알기 어려움.
- **근거**: 코드 근거·미확인 (`ReportsScreen.swift:618-634`, `825-832`)
- **영향**: 일일/주간 기간 인지 혼동 및 현재 기간 여부 피드백 부족.
- **제안**: `ReportRangeLabel`을 `WorkCalendar` + `KoreanDateLabel` 기반 포함 범위(단일 일자는 `"2026년 10월 10일(토)"`, 복수 일자는 `"2026년 9월 28일(월) ~ 10월 4일(일)"`)로 개선하고 `어제`·`이번 기간` 버튼의 현재 기간 비활성화 조건 추가.

---

### [높음] Cycle 2 대상 — 주제: 주간보고 제출 전 누락 점검·복사 포맷 확인·버전/계획 동선 (`improve/ux-cycle-2-weekly-report`)

#### UX-05 · 주간보고 제출 전 누락 점검 및 지난주 대비 변화 요약(Core)
- **상태**: 완료 (Ticket 2-1 · PR #109)
- **화면**: 주간보고 (`ReportsScreen` / `ReportsModel`)
- **파일:줄**: `Sources/WorkLogCore/Presentation/ReportsModel.swift:369-396`
- **문제**: `ReportsModel.showVersion`이 스냅샷의 `ReportFacts`를 디코딩하면서도 `sources`만 쓰고 `facts.tasks`를 버림. 제출 전 확인이 필요한 (1) 근거(진행 기록) 없는 실적 항목, (2) 기간 중 상태 변화·활동 없이 진행 중인 업무, (3) 실적 주 종료 기준 마감 지난 미완료 업무, (4) 지난주 대비 완료/진행/예정 건수 변화를 제공하지 않음.
- **근거**: 코드 근거·미확인 (`ReportsModel.swift:369-396`)
- **영향**: 주간보고 복사·확정 전 누락·장기 방치 업무를 놓칠 위험.
- **제안**: `ReportsModel`에 결정적 `SubmissionReviewChecklist`·`SubmissionWeekDelta` 계산 추가 + 단위 테스트.

#### UX-06 · 주간보고 제출 전 점검 UI·복사 원문 미리보기 전환·피드백 가시화(App)
- **상태**: 완료 (Ticket 2-4 · PR #109)
- **화면**: 주간보고 (`ReportsScreen`)
- **파일:줄**: `Sources/WorkLogApp/ReportsScreen.swift:283-390`, `489-515`
- **문제**: (1) 주간보고 미리보기에 `DocumentModeToggle`(미리보기/원문 텍스트)이 없어 복사될 정확한 평문 포맷을 편집 모드 진입 없이 확인 불가(`ReportLibraryScreen`·`MarkdownDocumentView`와 불일치). (2) `본문 복사` 버튼이 `model.content.isEmpty`일 때도 비활성화되지 않음. (3) 복사·확정 `statusMessage`가 본문 아래에 있어 긴 보고서에서 상단 버튼 클릭 시 보이지 않음. (4) 제출 전 점검 영역 부재.
- **근거**: 코드 근거·미확인 (`ReportsScreen.swift:283-390`, `371-373`)
- **영향**: 복사 포맷 불확실, 복사 성공 여부 확인을 위해 스크롤 필요.
- **제안**: `DocumentModeToggle` 추가, 빈 본문 복사 비활성화, 상태 피드백을 상단 가시 영역으로 승격, `SectionDisclosure("제출 전 점검", ...)` 추가.

#### UX-07 · 보고서 버전 상태 배지·다음 행동 안내·재생성 비교 카드·AI 미연결 복구 버튼(App)
- **상태**: 완료 (Ticket 2-3 `ReportDiffView` + Ticket 2-5 `ReportsScreen` · PR #109)
- **화면**: 주간보고 · 성과자료 (`ReportsScreen`, `ReportDiffView`)
- **파일:줄**: `Sources/WorkLogApp/ReportsScreen.swift:89-105`, `267-278`, `417-439`, `Sources/WorkLogApp/ReportDiffView.swift:6-41`
- **문제**: (1) 버전 상태(초안/수정본/확정본/이전 버전) 배지와 다음 행동 안내가 상단에 일관되지 않음. (2) `regenerationNotice`에 카드 경계와 변경 줄 요약(`+N / −M`)이 없음. (3) `ReportDiffView`가 대비 높이기(`colorSchemeContrast`)를 무시하고 `.green`/`.red`를 직접 사용. (4) AI 미연결 시 `설정에서 연결` 복구 버튼이 없음(`docs/ux-flows.md §5` 위반). (5) `ReportsScreen` 하단 키보드 단축키 힌트 부재.
- **근거**: 코드 근거·미확인 (`ReportsScreen.swift:267-278`, `417-439`, `ReportDiffView.swift:36-38`)
- **영향**: 보고서 상태별 다음 행동 파악과 AI 미연결 복구 동선 저하.
- **제안**: 상태 배지+다음 행동 문구 정리, 재생성 알림 `.worklogCard()`+변경 건수 요약, `ReportDiffView` 대비 높이기 대응+요약, AI 미연결 `설정에서 연결` 버튼, 키보드 힌트 추가.

#### UX-08 · 좁은 창(960pt) 주간보고·주간 계획 레이아웃 정리(App)
- **상태**: 완료 (Ticket 2-2 `PlanScreen` + Ticket 2-5 `ReportsScreen` · PR #109)
- **화면**: 주간보고 · 주간 계획 (`ReportsScreen`, `PlanScreen`)
- **파일:줄**: `Sources/WorkLogApp/PlanScreen.swift:124-143`, `Sources/WorkLogApp/ReportsScreen.swift:207-230`, `355-360`
- **문제**: (1) `PlanScreen` 각 항목이 `HStack`에 긴 한국어 제목과 버튼 3개(`확정 해제`·`제외`·`문구·포함 수정`)를 고정 배치해 960pt 창에서 제목이 극도로 좁아짐(`ViewThatFits` 미적용). (2) `ReportsScreen.submissionSelection`의 `이전 주`/`다음 주` 버튼이 아이콘+텍스트를 모두 노출해 상단 바 폭을 과도하게 차지(`DayScreen`은 `.iconOnly`).
- **근거**: 코드 근거·미확인 (`PlanScreen.swift:124-143`, `ReportsScreen.swift:207-230`)
- **영향**: 960pt 창에서 줄바꿈 깨짐·가로 압박.
- **제안**: `PlanScreen` 항목 행에 `ViewThatFits` 적용, `ReportsScreen` 이전/다음 주·기간 버튼을 `.labelStyle(.iconOnly)`로 통일(접근성 라벨·툴팁 유지).

---

### [중간] Cycle 3 대상 — 주제: 성과 보충 질문·리포트 보관함 문구/접근성·오류 복구 일관성 (`improve/ux-cycle-3-quiz-library-ux`)

#### UX-09 · `QuizModel` AI 작업 상태 한국어화 및 `QuizCard` AI 미연결 복구 동선(Core + App)
- **상태**: 완료 (Ticket 3-1 `QuizModel` + Ticket 3-2 `QuizCard`/`ReportsScreen` · PR #110)
- **화면**: 성과 보충 질문 (`QuizModel`, `QuizCard`)
- **파일:줄**: `Sources/WorkLogCore/Presentation/QuizModel.swift:39`, `Sources/WorkLogApp/QuizCard.swift:20-23`
- **문제**: `QuizModel`이 `result.jobStatus.rawValue` 영어 내부 코드(`blocked_auth`, `failed` 등)를 사용자에게 노출. `QuizCard`에 AI 미연결 시 설정 이동 버튼이 없음.
- **근거**: 코드 근거·미확인 (`QuizModel.swift:39`, `QuizCard.swift:20-23`)
- **영향**: 한국어 문구 일관성 저하, 복구 동선 단절.
- **제안**: `QuizModel`의 `jobStatus` 한국어 매핑 + 단위 테스트, `QuizCard`에 선택적 `onOpenSettings` 복구 버튼 연결.

#### UX-10 · `ReportLibraryScreen` 확정본 배지 VoiceOver 라벨 보강 및 복사 단축키(⇧⌘C) 지원(App)
- **상태**: 완료 (Ticket 3-3 `ReportLibraryScreen` · PR #110)
- **화면**: 리포트 보관함 (`ReportLibraryScreen`)
- **파일:줄**: `Sources/WorkLogApp/ReportLibraryScreen.swift:141-145`, `253-256`
- **문제**: 최신 버전과 별개로 `확정 vN` 배지가 표시되는 행에서 `.accessibilityLabel`에 확정본 버전 정보가 빠짐. 또한 보관함의 `[본문 복사]`에 `⇧⌘C` 단축키와 툴팁이 빠져 `ReportsScreen`과 불일치.
- **근거**: 코드 근거·미확인 (`ReportLibraryScreen.swift:141-145`, `253-256`)
- **영향**: VoiceOver 정보 누락 및 키보드 복사 동선 불일치.
- **제안**: `accessibilityLabel`에 `확정 vN` 포함, `[본문 복사]`에 `.keyboardShortcut("c", modifiers: [.command, .shift])`와 `.worklogHelp` 추가.

---

### [중간] Cycle 4 대상 — 주제: 업무·프로젝트·검색·주간보고 서식 마감/날짜 한국어 통일·좁은 창 래핑·VoiceOver 정합성 (`improve/ux-cycle-4-task-project-search-ux`)

#### UX-11 · `SubmissionReportRichView` 긴 그룹 제목 줄바꿈 및 항목 VoiceOver 보강(App)
- **상태**: 완료 (Ticket 4-4 · Cycle 4 PR; 실기 렌더링 육안 점검은 미검증 유지)
- **화면**: 주간보고 (`SubmissionReportRichView`)
- **파일:줄**: `Sources/WorkLogApp/SubmissionReportRichView.swift:29-48`
- **문제**: `.heading`에 `.fixedSize(horizontal: false, vertical: true)`가 누락되어 좁은 창에서 긴 한국어 그룹 제목이 잘릴 수 있고, `.item` 행의 VoiceOver 읽기 순서가 명시적 라벨로 고정되어 있지 않음. (실기 렌더링 육안 점검은 별도 미검증으로 유지)
- **근거**: 코드 근거·미확인 (`SubmissionReportRichView.swift:32-44`)
- **영향**: 좁은 창에서의 가독성 및 VoiceOver 안내 정확도.
- **제안**: `.heading` 줄바꿈 보강 및 `.item` 명시적 `.accessibilityLabel("\(status.koreanLabel), \(displayText(text))")` 추가.

#### UX-12 · `TaskListScreen` VoiceOver 마감 문구 중복 버그 수정 및 960pt 필터·하단 바 래핑(App)
- **상태**: 완료 (Ticket 4-1 · Cycle 4 PR)
- **화면**: 업무 목록 (`TaskListScreen`)
- **파일:줄**: `Sources/WorkLogApp/TaskListScreen.swift:127-132`, `241-255`, `423`
- **문제**: (1) `TaskListRow.dueLabel`에 이미 `"마감 지남 · ..."` / `"마감 ..."`이 포함되어 있는데 `rowLabel(_:)`가 접두사를 한 번 더 붙여 VoiceOver가 `"마감 지남 마감 지남 · ..."` / `"마감 마감 ..."`으로 중복 발화함. (2) `executionControls`와 하단 동작·단축키 바가 고정 `HStack`이라 960pt 창에서 눌리거나 잘릴 수 있음. (3) 단축키 힌트에 VoiceOver 라벨 누락.
- **근거**: 코드 근거·미확인 (`TaskListScreen.swift:127-132`, `241-255`, `423`; `TaskListModel.swift:66`)
- **영향**: VoiceOver 중복 읽기 결함 및 좁은 창 필터 가독성 저하.
- **제안**: `rowLabel` 중복 접두사 제거, `executionControls`·하단 바 `ViewThatFits` 적용, 단축키 VoiceOver 라벨 추가.

#### UX-13 · `TaskDetailScreen` 마감 지남 경고 표기·한국어 날짜 통일·단축키 VoiceOver(App)
- **상태**: 완료 (Ticket 4-2 · Cycle 4 PR)
- **화면**: 업무 상세 (`TaskDetailScreen`)
- **파일:줄**: `Sources/WorkLogApp/TaskDetailScreen.swift:67`, `85`, `211`, `243`, `315-317`
- **문제**: (1) `taskStatus`에서 마감일을 `"마감 2026-10-05"` 원시 ISO로 표시하며 미완료 마감 지남 경고(`마감 지남 · 날짜`, 경고 아이콘/대비 높이기)가 누락됨(`TaskListScreen`·`ProjectsScreen`·`DayScreen`과 불일치). (2) `asOfBanner`와 `completionConfirmation`도 원시 ISO 날짜를 노출함. (3) 안내/단축키 문구에 줄바꿈·VoiceOver 라벨 누락.
- **근거**: 코드 근거·미확인 (`TaskDetailScreen.swift:67`, `85`, `211`, `243`, `315-317`)
- **영향**: 마감 지연 업무 인지 일관성 저하 및 날짜 표시 불일치.
- **제안**: `KoreanDateLabel` 한국어 날짜 통일, `taskStatus` 마감 지남 경고(대비 높이기 대응) 추가, 단축키 VoiceOver 라벨·줄바꿈 보강.

#### UX-14 · `ProjectsScreen` VoiceOver 한국어 날짜 통일·좁은 폭 줄바꿈·회의 버튼 툴팁(App)
- **상태**: 완료 (Ticket 4-3 · Cycle 4 PR)
- **화면**: 프로젝트 (`ProjectsScreen`)
- **파일:줄**: `Sources/WorkLogApp/ProjectsScreen.swift:43`, `119`, `264`, `446`, `462`
- **문제**: (1) `taskRowLabel`이 VoiceOver에 `row.dueOn?.iso` 원시 ISO 날짜를 노출(화면 표시는 한국어 날짜). (2) 긴 프로젝트명·컴팩트 마감 문구·하단 단축키 안내에 줄바꿈(`.fixedSize(horizontal: false, vertical: true)`) 및 단축키 VoiceOver 라벨 누락. (3) `연결된 회의 N개` 버튼 툴팁 누락.
- **근거**: 코드 근거·미확인 (`ProjectsScreen.swift:43`, `119`, `264`, `446`, `462`)
- **영향**: VoiceOver 날짜 불일치 및 좁은 창 줄바꿈 깨짐.
- **제안**: `taskRowLabel` 한국어 날짜 통일, 줄바꿈·단축키 VoiceOver·회의 버튼 툴팁 보강.

#### UX-15 · `SearchScreen` 좁은 창 상단 범위 바 `ViewThatFits` 래핑(App)
- **상태**: 완료 (Ticket 4-4 · PR #112)
- **화면**: 검색 (`SearchScreen`)
- **파일:줄**: `Sources/WorkLogApp/SearchScreen.swift:81-86`
- **문제**: 상단 `HStack`에 5개 세그먼트 `scopePicker`(최대 600pt)와 `회의 (로컬)` 버튼이 고정 배치되어 960pt 창이나 `SearchPanel`에서 가로 압박 발생.
- **근거**: 코드 근거·미확인 (`SearchScreen.swift:81-86`)
- **영향**: 좁은 폭에서 검색 범위 버튼 잘림.
- **제안**: `ViewThatFits(in: .horizontal)` 적용 및 회의 버튼 툴팁 추가.

---

### [중간] Cycle 5 대상 — 주제: 기록 상세·이력·검색·근거·문서 한국어 날짜 통일·대비 높이기·좁은 폭 줄바꿈·접근성 (`improve/ux-cycle-5-detail-dates-a11y`)

#### UX-16 · `MemoDetailScreen` 한국어 날짜·`"개정"` 용어 통일·대비 높이기 경고·좁은 시트 래핑·툴팁(App)
- **상태**: 완료 (Ticket 5-1 · Cycle 5 PR)
- **화면**: 메모 상세 (`MemoDetailScreen`)
- **파일:줄**: `Sources/WorkLogApp/MemoDetailScreen.swift:35-44`, `66-133`, `222-229`
- **문제**: 업무일·변경 이력에 원시 ISO 날짜와 영어 `"revision"` 혼용, 빈 프로젝트/태그 시 `"프로젝트: "` 공백 노출, 개정 불일치 경고에 대비 높이기 미적용(`.orange`), 연결 결정 버튼 고정 `HStack`, `timestamp(_:)` 매 렌더 `DateFormatter` 생성.
- **근거**: 코드 근거·미확인 (`MemoDetailScreen.swift`)
- **영향**: 날짜·용어 일관성 저하, 대비 높이기 가독성·좁은 시트 깨짐.
- **제안**: `KoreanDateLabel` 및 `"개정"` 통일, `StatusTone.warning`/대비 높이기 적용, 빈 목록 `"없음"`, `ViewThatFits`·`DateFormatter` 캐싱·툴팁 보강.

#### UX-17 · `TaskDetailScreen` 진행 기록·이력 한국어 날짜 통일 및 좁은 `activityComposer` 래핑(App)
- **상태**: 완료 (Ticket 5-2 · Cycle 5 PR)
- **화면**: 업무 상세 (`TaskDetailScreen`)
- **파일:줄**: `Sources/WorkLogApp/TaskDetailScreen.swift:508-605`
- **문제**: 진행 기록·시작일·완료 이력·상태 정정 이력(화면+VoiceOver)에 원시 `.iso` 노출, `activityComposer` 상/하단 행이 고정 `HStack`.
- **근거**: 코드 근거·미확인 (`TaskDetailScreen.swift:508-605`)
- **영향**: 업무 상세 상단(한국어 날짜)과 하단 이력(ISO) 불일치, 좁은 시트 압박.
- **제안**: 이력·근거 날짜를 `KoreanDateLabel`로 통일(`task-notification-navigation-check.js` 호환 저장 안내 문구는 유지), `activityComposer`에 `ViewThatFits` 및 줄바꿈 적용.

#### UX-18 · `TaskEditingSheets` 상태 정정 한국어 날짜·충돌 줄바꿈·취소/저장 툴팁(App)
- **상태**: 완료 (Ticket 5-3 · Cycle 5 PR)
- **화면**: 업무 편집 시트 (`TaskEditingSheets`)
- **파일:줄**: `Sources/WorkLogApp/TaskEditingSheets.swift:36-48`, `72-90`, `120-156`
- **문제**: `StatusCorrectionEditor` 원래 기록이 원시 `.iso`, 충돌 목록/범위 안내에 줄바꿈 누락, 3개 시트 취소/저장 버튼 툴팁 누락.
- **근거**: 코드 근거·미확인 (`TaskEditingSheets.swift`)
- **영향**: 날짜 불일치 및 긴 충돌 안내 가독성 저하.
- **제안**: `KoreanDateLabel` 적용, 줄바꿈 및 `.worklogHelp` 보강.

#### UX-19 · `SearchScreen` 검색 결과·원문 시트 한국어 날짜 통일·VoiceOver·좁은 헤더(App)
- **상태**: 완료 (Ticket 5-4 · Cycle 5 PR)
- **화면**: 검색 (`SearchScreen`, `SourceRecordSheet`)
- **파일:줄**: `Sources/WorkLogApp/SearchScreen.swift:900-922`, `1027-1039`, `1225-1260`
- **문제**: 검색 결과 행(화면+VoiceOver)과 `SourceRecordSheet`가 원시 `.iso` 날짜 노출, 장식 아이콘 VoiceOver 미숨김, `SourceRecordSheet` 상단 바 고정 `HStack`.
- **근거**: 코드 근거·미확인 (`SearchScreen.swift`)
- **영향**: 날짜·VoiceOver 불일치 및 좁은 시트 헤더 압박.
- **제안**: `KoreanDateLabel` 통일, 장식 아이콘 `.accessibilityHidden(true)`, `SourceRecordSheet` 상단 `ViewThatFits` 및 닫기 툴팁 추가.

#### UX-20 · `ReportsScreen` 상세 성과 근거 한국어 날짜 및 긴 문구 줄바꿈(App)
- **상태**: 완료 (Ticket 5-5 · Cycle 5 PR)
- **화면**: 성과자료 (`ReportsScreen`)
- **파일:줄**: `Sources/WorkLogApp/ReportsScreen.swift:737-750`
- **문제**: `상세 성과 근거`의 업무일이 원시 `.iso`이고 긴 근거 본문·메타데이터에 줄바꿈 누락.
- **근거**: 코드 근거·미확인 (`ReportsScreen.swift:737-750`)
- **영향**: 보고서 본문/기간(한국어 날짜)과 근거(ISO) 불일치.
- **제안**: `KoreanDateLabel` 통일 및 `.fixedSize(horizontal: false, vertical: true)` 보강.

#### UX-21 · `MarkdownDocumentView` 제목/인용구 줄바꿈 및 코드 블록 언어 VoiceOver(App)
- **상태**: 완료 (Ticket 5-6 · Cycle 5 PR)
- **화면**: 성과자료·리포트 보관함 (`MarkdownDocumentView`)
- **파일:줄**: `Sources/WorkLogApp/MarkdownDocumentView.swift:88-122`
- **문제**: `.heading`과 `.quote`에 `.fixedSize(horizontal: false, vertical: true)` 누락, `.code`의 VoiceOver 라벨에 언어명 미포함.
- **근거**: 코드 근거·미확인 (`MarkdownDocumentView.swift:88-122`)
- **영향**: 960pt 좁은 창에서 긴 한국어 제목·인용구 잘림 가능성 및 코드 블록 안내 부족.
- **제안**: `.heading`·`.quote` 줄바꿈 보강 및 코드 블록 언어 VoiceOver 라벨 적용.

---

### [중간] Cycle 6 대상 — 주제: 그래프·외부활동 상세·백업·설정·활동 수집 960pt/한국어 날짜/대비 높이기/접근성 마무리 (`improve/ux-cycle-6-secondary-screens-ux`)

#### UX-22 · `GraphScreen` 인스펙터 한국어 날짜 통일·좁은 액션 바·이웃/범례 줄바꿈(App)
- **상태**: 완료 (Ticket 6-1 · Cycle 6 PR)
- **화면**: 관계 그래프 (`GraphScreen`, `AppRootView`)
- **파일:줄**: `Sources/WorkLogApp/GraphScreen.swift:7-11`, `465-560`, `Sources/WorkLogApp/AppRootView.swift:310`
- **문제**: 인스펙터 노드 날짜가 원시 `date.iso`로 노출되고 `WorkCalendar`가 전달되지 않음; `열기`·`주변 보기` 고정 `HStack` 및 이웃 노드 제목·부제·범례 안내에 줄바꿈·툴팁 누락.
- **근거**: 코드 근거·미확인 (`GraphScreen.swift:474-560`)
- **영향**: 타 화면과 날짜 형식 불일치 및 좁은 인스펙터 가독성 저하.
- **제안**: `AppRootView`에서 `calendar: environment.calendar` 전달, `KoreanDateLabel` 통일, `ViewThatFits`·줄바꿈·`.worklogHelp` 추가.

#### UX-23 · `SourceActivityDetailView` 캘린더/로케일 명시·제목/본문 줄바꿈·좁은 헤더/액션 바(App)
- **상태**: 완료 (Ticket 6-2 · Cycle 6 PR)
- **화면**: 외부활동 상세 (`SourceActivityDetailView`)
- **파일:줄**: `Sources/WorkLogApp/SourceActivityDetailView.swift:107-154`
- **문제**: 발생 시각이 `.environment(\.timeZone, ...)`만 설정하고 `calendar`/`ko_KR` 로케일을 누락; 제목·부제·본문 줄바꿈 및 좁은 시트 헤더/액션 바 `ViewThatFits`·툴팁 누락.
- **근거**: 코드 근거·미확인 (`SourceActivityDetailView.swift:107-154`)
- **영향**: 좁은 시트에서 긴 PR/Jira 제목 잘림 및 날짜 로케일 불일치.
- **제안**: `calendar`/`timeZone`/`ko_KR` 명시, 줄바꿈·`ViewThatFits`·`.worklogHelp` 추가.

#### UX-24 · `BackupScreen` 한국어 로케일 타임스탬프·실패 경고 대비 높이기·복원 행 줄바꿈(App)
- **상태**: 완료 (Ticket 6-3 · Cycle 6 PR)
- **화면**: 백업 (`BackupScreen`)
- **파일:줄**: `Sources/WorkLogApp/BackupScreen.swift:27-31`, `79-89`, `170-173`
- **문제**: `timestamp(_:)`에 `ko_KR` 로케일·`calendar.calendar` 미지정, `마지막 실패` 경고에 대비 높이기·경고 톤 미적용, 복원 지점 행 텍스트 줄바꿈 누락.
- **근거**: 코드 근거·미확인 (`BackupScreen.swift`)
- **영향**: 시스템 로케일에 따른 날짜 형식 흔들림 및 대비 높이기 가독성 저하.
- **제안**: `Date.FormatStyle`에 `ko_KR`/calendar/timeZone 명시, 대비 높이기 대응 경고 라벨 및 줄바꿈 보강.

#### UX-25 · `SettingsScreen` 하단 푸터·API 키 버튼 `ViewThatFits`·오류 배너 대비 높이기·툴팁(App)
- **상태**: 완료 (Ticket 6-4 · Cycle 6 PR)
- **화면**: 설정 (`SettingsScreen`)
- **파일:줄**: `Sources/WorkLogApp/SettingsScreen.swift:210-235`, `379-391`, `416-425`, `515`
- **문제**: 하단 푸터와 API 키 액션 행이 고정 `HStack`, 검증 오류 배너가 대비 높이기 테두리 미지원, 모델 목록/API 키 버튼 툴팁 및 백업 상태 줄바꿈 누락.
- **근거**: 코드 근거·미확인 (`SettingsScreen.swift`)
- **영향**: 960pt 좁은 창에서 설정 저장 바 압박 및 대비 높이기 시 오류 구역 경계 약화.
- **제안**: `ViewThatFits` 적용(단일 `.confirmationDialog` 유지), 대비 높이기 테두리, `.worklogHelp` 및 줄바꿈 보강.

#### UX-26 · `ActivityIntegrationSettingsView` 안내 문구 줄바꿈·액션 바 `ViewThatFits`·VoiceOver(App)
- **상태**: 완료 (Ticket 6-5 · Cycle 6 PR)
- **화면**: 설정 > 활동 수집 (`ActivityIntegrationSettingsView`)
- **파일:줄**: `Sources/WorkLogApp/ActivityIntegrationSettingsView.swift:11-59`
- **문제**: 긴 설명 문구·상태 메시지에 `.fixedSize(horizontal: false, vertical: true)` 누락, 액션 바 고정 `HStack`, `ProgressView` VoiceOver 라벨 및 버튼 툴팁 누락.
- **근거**: 코드 근거·미확인 (`ActivityIntegrationSettingsView.swift`)
- **영향**: 좁은 설정 폼에서 설명 문구 잘림 및 VoiceOver 진행 안내 부족.
- **제안**: 줄바꿈·`ViewThatFits`·`.worklogHelp`·`ProgressView` VoiceOver 라벨 보강.

---

### [중간] Cycle 7 대상 — 주제: 프롬프트 편집기·진단 설정·마감 알림·회의록·보조 시트 좁은 폭/대비 높이기/한국어 날짜/접근성 (`improve/ux-cycle-7-sheets-meetings-alerts-ux`)

#### UX-27 · `PromptEditorView` 4버튼 하단 푸터 `ViewThatFits` 및 성과자료 편집 대상 VoiceOver(App)
- **상태**: 완료 (Ticket 7-1 · Cycle 7 PR)
- **화면**: 양식·프롬프트 편집 (`PromptEditorView`)
- **파일:줄**: `Sources/WorkLogApp/PromptEditorView.swift:50-56`, `100-115`
- **문제**: 하단 푸터가 고정 `HStack`에 4개 버튼(`기본값으로 복원`, `변경 취소`, `닫기`, `저장 ⌘S`)을 배치해 `minWidth` 560pt나 큰 글씨에서 압박됨; 성과자료 편집 대상 `Picker`에 명시적 VoiceOver 라벨 누락.
- **근거**: 코드 근거·미확인 (`PromptEditorView.swift`)
- **영향**: 좁은 시트에서 푸터 버튼 잘림 가능성 및 VoiceOver 컨텍스트 부족.
- **제안**: `ViewThatFits` 2행 폴백 및 `.accessibilityLabel("성과자료 프롬프트 편집 대상")` 보강.

#### UX-28 · `DiagnosticSettingsSection` 저장 불가 경고 대비 높이기·액션 바 `ViewThatFits`·VoiceOver(App)
- **상태**: 완료 (Ticket 7-2 · Cycle 7 PR)
- **화면**: 설정 > 진단 로그 (`DiagnosticSettingsSection`)
- **파일:줄**: `Sources/WorkLogApp/DiagnosticSettingsSection.swift:20-50`
- **문제**: 저장 불가 경고에 대비 높이기·경고 톤 미적용, 액션 바 고정 `HStack`, `ProgressView` VoiceOver 라벨·버튼 툴팁·피드백/하단 안내 줄바꿈 누락.
- **근거**: 코드 근거·미확인 (`DiagnosticSettingsSection.swift`)
- **영향**: 대비 높이기 시 경고 가독성 저하 및 좁은 폭 잘림.
- **제안**: `colorSchemeContrast` 대응 경고, `ViewThatFits` 액션 바(`ProgressView` 분리), 툴팁·줄바꿈 보강.

#### UX-29 · `TaskNotificationScheduler` 마감 알림 본문 한국어 날짜 통일(App)
- **상태**: 완료 (Ticket 7-3 · Cycle 7 PR)
- **화면**: 마감 알림 (`TaskNotificationScheduler`)
- **파일:줄**: `Sources/WorkLogApp/TaskNotificationScheduler.swift:70-71`
- **문제**: 예약 알림 본문에 원시 ISO 날짜(`reminder.dueOn.iso`)가 남아 앱 내 한국어 날짜 표기와 불일치.
- **근거**: 코드 근거·미확인 (`TaskNotificationScheduler.swift:71`)
- **영향**: 알림 배너와 앱 화면 간 날짜 표현 불일치.
- **제안**: `KoreanDateLabel.monthDayWeekday(..., calendar: environment.calendar, includeYear: true)`로 통일.

#### UX-30 · `MeetingsScreen` 좁은 헤더/고아 녹음 액션 `ViewThatFits`·배너 닫기 겹침 방지·툴팁(App)
- **상태**: 완료 (Ticket 7-4 · Cycle 7 PR)
- **화면**: 회의록 (`MeetingsScreen`)
- **파일:줄**: `Sources/WorkLogApp/MeetingsScreen.swift:25-27`, `69-75`, `91-96`, `145-161`, `191-203`
- **문제**: 제목+날짜 헤더와 고아 녹음 버튼이 고정 `HStack`, `messageBanner`의 닫기 `xmark`가 `.overlay(alignment: .topTrailing)`로 긴 안내 문구와 겹칠 수 있음, 전사 안내 줄바꿈·툴바/액션 툴팁 누락.
- **근거**: 코드 근거·미확인 (`MeetingsScreen.swift`)
- **영향**: 좁은 분할 창에서 제목 입력 압박 및 안내 텍스트 겹침.
- **제안**: `ViewThatFits` 적용, `messageBanner` `HStack` 분리(`AppRootView` 동일 패턴), 줄바꿈·툴팁 보강.

#### UX-31 · `ProjectCreationSheet` 유연 폭 범위·안내 줄바꿈·취소/추가 툴팁(App)
- **상태**: 완료 (Ticket 7-5 · Cycle 7 PR)
- **화면**: 프로젝트 추가 시트 (`ProjectCreationSheet`)
- **파일:줄**: `Sources/WorkLogApp/ProjectCreationSheet.swift:19-54`
- **문제**: 고정 `.frame(width: 380)`과 안내 문구 줄바꿈·취소/추가 버튼 툴팁 누락.
- **근거**: 코드 근거·미확인 (`ProjectCreationSheet.swift`)
- **영향**: 큰 글자 크기에서 시트 여유 부족.
- **제안**: `.frame(minWidth: 360, idealWidth: 400, maxWidth: 480)`, 줄바꿈, 툴팁 추가.

#### UX-32 · `RelatedRecordPicker` 단축키 VoiceOver 라벨·줄바꿈·툴팁(App)
- **상태**: 완료 (Ticket 7-6 · Cycle 7 PR)
- **화면**: 관련 기록 선택 팝오버 (`RelatedRecordPicker`)
- **파일:줄**: `Sources/WorkLogApp/RelatedRecordPicker.swift:50-62`, `116-138`
- **문제**: 하단 단축키 안내에 줄바꿈·VoiceOver 라벨 누락, `관련 기록 추가`·`완료` 버튼 툴팁 누락.
- **근거**: 코드 근거·미확인 (`RelatedRecordPicker.swift`)
- **영향**: VoiceOver 단축키 안내 일관성 부족.
- **제안**: 단축키 줄바꿈·VoiceOver 라벨 및 `.worklogHelp` 추가(IME/키보드 처리 유지).

---

### [중간] Cycle 8 대상 — 주제: 회의록 작성·아카이브·로컬 검색·근거·녹음 컨트롤 960pt/대비 높이기/캘린더/접근성 (`improve/ux-cycle-8-meeting-workflows-ux`)

#### UX-33 · `MeetingAuthoringViews` 대비 높이기 경고·`DatePicker` 캘린더 명시·좁은 행 래핑(App)
- **상태**: 완료 (Ticket 8-1 · Cycle 8 PR)
- **화면**: 회의록 작성·업무 연결 검토 (`MeetingAuthoringViews`)
- **파일:줄**: `Sources/WorkLogApp/MeetingAuthoringViews.swift:12-60`, `84`, `165-182`
- **문제**: 원시 `.foregroundStyle(.orange)` 경고 4건이 대비 높이기를 무시, `DatePicker("실제 회의 시각")`에 `WorkCalendar` calendar/timeZone/`ko_KR` 미명시, 저장/액션 행 고정 `HStack` 및 긴 문구 줄바꿈·툴팁 누락.
- **근거**: 코드 근거·미확인 (`MeetingAuthoringViews.swift`)
- **영향**: 대비 높이기 가독성·시간대/로케일 일관성 저하 및 좁은 창 압박.
- **제안**: `colorSchemeContrast` 대응 경고 `Label`, `DatePicker` 환경 명시, `ViewThatFits`·줄바꿈·`.worklogHelp` 적용.

#### UX-34 · `MeetingArchiveControls` 유연 시트 폭·줄바꿈·작업 중 행 분리·툴팁(App)
- **상태**: 완료 (Ticket 8-2 · Cycle 8 PR)
- **화면**: 회의 아카이브 (`MeetingArchiveControls`)
- **파일:줄**: `Sources/WorkLogApp/MeetingArchiveControls.swift:9`, `36-75`
- **문제**: 고정 `.frame(width: 540)`, 내보내기 버튼 고정 `HStack`, 긴 제목/안내 줄바꿈 누락, 작업 중 행과 닫기 버튼이 한 줄에 혼재.
- **근거**: 코드 근거·미확인 (`MeetingArchiveControls.swift`)
- **영향**: 큰 글씨/좁은 폭에서 아카이브 시트 잘림.
- **제안**: `.frame(minWidth: 480, idealWidth: 540, maxWidth: 640)`, 내보내기 `ViewThatFits`, 작업 중 행 분리·`.accessibilityHidden(true)` 스피너·툴팁 보강.

#### UX-35 · `MeetingLocalSearchSheet` 오류 대비 높이기·IME 보호·좁은 푸터·VoiceOver(App)
- **상태**: 완료 (Ticket 8-3 · Cycle 8 PR)
- **화면**: 회의 로컬 검색 (`MeetingLocalSearchSheet`)
- **파일:줄**: `Sources/WorkLogApp/MeetingLocalSearchSheet.swift:18-50`
- **문제**: 오류 메시지가 원시 `.red`이고 줄바꿈 누락, `.onKeyPress(.return)`에 `worklogHasMarkedText` IME 가드 누락, 결과 행 통합 VoiceOver 라벨 누락, 하단 푸터 고정 `HStack`.
- **근거**: 코드 근거·미확인 (`MeetingLocalSearchSheet.swift`)
- **영향**: 한국어 IME 조합 중 Enter 오동작 위험, 대비 높이기/VoiceOver 일관성 저하.
- **제안**: `colorSchemeContrast` 대응 오류 `Label`, `worklogHasMarkedText` 가드, 행 VoiceOver 라벨, 푸터 `ViewThatFits`·툴팁 적용.

#### UX-36 · `TaskMeetingEvidenceView` 원문 변경 경고 대비 높이기·줄바꿈·툴팁(App)
- **상태**: 완료 (Ticket 8-4 · Cycle 8 PR)
- **화면**: 업무 상세 > 회의 근거 (`TaskMeetingEvidenceView`)
- **파일:줄**: `Sources/WorkLogApp/TaskMeetingEvidenceView.swift:13-32`
- **문제**: 원문 변경 경고가 원시 `.orange`이고 로컬 전용/휴지통/담당자/인용구 문구에 줄바꿈 누락, 원 회의 열기 버튼 툴팁 누락.
- **근거**: 코드 근거·미확인 (`TaskMeetingEvidenceView.swift`)
- **영향**: 좁은 업무 상세 시트에서 근거 잘림 및 대비 높이기 불일치.
- **제안**: `colorSchemeContrast` 대응 경고 `Label`, 전체 문구 줄바꿈, `.worklogHelp` 추가.

#### UX-37 · `MeetingAudioViews` 진행 행 분리/래핑·녹음 피커 `ViewThatFits`·모델 준비 대비 높이기(App)
- **상태**: 완료 (Ticket 8-5 · Cycle 8 PR)
- **화면**: 회의록 > 녹음·모델 준비 (`MeetingAudioViews`)
- **파일:줄**: `Sources/WorkLogApp/MeetingAudioViews.swift:15-160`
- **문제**: 가져오기 `ProgressView`가 `primaryControls` `ViewThatFits` 내부에 혼재, 녹음 장치·회의 앱 피커·정밀 처리 행이 고정 `HStack`, 모델 준비 체크마크가 원시 `Color.green`, 설명 캡션 줄바꿈 누락.
- **근거**: 코드 근거·미확인 (`MeetingAudioViews.swift`)
- **영향**: 좁은 분할 창에서 피커/진행 행 압박 및 대비 높이기 불일치.
- **제안**: 가져오기 행 분리 + 가져오기/정밀 처리 `ViewThatFits`·장식 스피너 `.accessibilityHidden(true)`(교차 검토 반영), 장치/앱 피커 `ViewThatFits`, 체크마크 대비 높이기, 줄바꿈·툴팁 보강.

---

### [중간] Cycle 9 대상 — 주제: 핵심 동선(주간보고·성과자료·회의록·빠른 입력/검색·Secret) 960pt/대비 높이기/한국어 날짜/접근성/IME 보호 마무리 (`improve/ux-cycle-9-core-flows-ux`)

> **Cycle 9 검증 완료 범위 (2026-12-24 KST)**
> - **실행해 통과**: `swift build --build-tests --disable-sandbox`(exit 0, 변경 파일 경고 0건) · `swift test --disable-sandbox`(exit 0, 1,356개 실행·실패 0, 신규 `*UIUXPolishTests` 24개 포함) · `scripts/check-macos.sh`(exit 0, 11단계 전체 통과, 206초 — Swift build, Core tests, ChatGPT identity/loopback, meeting recording recovery/termination/audio, diagnostics privacy, release build, distribution/signing, DMG package).
> - **실행 못 함(통과로 간주하지 않음)**: 실제 화면 렌더링과 840·960·1280pt별 시각 배치, 스크린샷·AX 트리 자동 조회, VoiceOver 실제 발화, 한글 IME 조합 동작, 200% 글자 확대, 시스템 '대비 높이기' 실제 전환, 실제 키보드/포커스 이동. 사유: 이번 세션은 비대화형 셸 검증만 수행했고 `scripts/check-macos.sh`에도 GUI 자동 조작 검증이 포함되지 않으며, TCC/화면 자동화 권한이 필요한 수동 앱 세션을 열지 않았다. 이전 작업자가 보고 화면의 960·1280·840pt를 수동 확인했다는 기록은 이번 세션에서 재현하지 않았으므로 검증 완료 범위에 합산하지 않는다.

#### UX-38 · 주간보고·성과자료 핵심 동선 헤더/기간/날짜/보관함/근거 정리(App)
- **상태**: 완료 (Cycle 9 PR)
- **화면**: 주간보고·성과자료·리포트 보관함 (`ReportsScreen`, `ReportLibraryScreen`, `ReportEvidenceViews`, `ReportDiffView`, `QuizCard`, `MarkdownDocumentView`, `AppRootView`)
- **파일:줄**: `Sources/WorkLogApp/ReportsScreen.swift:96`, `350-356`, `555-570`, `776-915`, `914-965`; `Sources/WorkLogApp/ReportLibraryScreen.swift:7-9`, `188-233`, `283-330`; `Sources/WorkLogApp/ReportEvidenceViews.swift:9-58`; `Sources/WorkLogApp/MarkdownDocumentView.swift:11-17`, `128-132`; `Sources/WorkLogApp/ReportDiffView.swift:26-29`; `Sources/WorkLogApp/QuizCard.swift:45-49`; `Sources/WorkLogApp/AppRootView.swift:325`
- **문제**: 보고서 헤더가 공용 `ScreenHeader` 목적 부제와 어긋나고, 저장한 보고서 선택이 기간 행과 붙어 960pt에서 기간 날짜가 잘릴 수 있음. 성과자료 기간 이동·기준일이 좁은 폭에서 세로로 압축되고 평가 기간 팝오버가 고정 420pt임. 보관함 기간 라벨이 편집 화면과 다른 표기(`item.periodLabel`)이고 상태 배지 아이콘·톤이 단순화되어 있으며, 근거 목록 날짜가 `M/D` 원시 표기이고 `MarkdownDocumentView` 목록 날짜에 `WorkCalendar`가 전달되지 않음. 빈 본문·빈 보관함의 다음 행동 안내와 장식 스피너 VoiceOver 숨김이 부족함.
- **근거**: 코드 근거·회귀 테스트 (`ReportsUIUXPolishTests` 6개 통과; 실제 렌더링·VoiceOver 실제 발화는 미검증)
- **영향**: 좁은 창에서 보고서 기간·근거 날짜 잘림과 화면 간 날짜/상태 표기 불일치, 빈 화면에서 다음 조작 혼동.
- **제안(반영 완료)**: `ScreenHeader` 통일, 저장 보고서 선택 별도 행 분리, `ViewThatFits` 2행 폴백과 기준일 `fixedSize`, 평가 기간 팝오버 유연 폭, `ReportLibraryScreen`·`MarkdownDocumentView`·근거 팝오버에 화면 `WorkCalendar` 전달과 `KoreanDateLabel` 적용, 보관함 기간·상태 배지 통일과 계열별 빈 상태 안내, 근거 팝오버 유연 폭·힌트, 빈 본문 다음 행동 안내, 장식 스피너 `.accessibilityHidden(true)`. 주간보고↔성과자료 전환 날짜는 `weeklyReportTargetDate()`로 일간·주간은 선택 기간이 속한 주를 실적으로 다루는 보고 주에, 월간·분기·평가 기간은 시작일이 속한 주에 맞추고 안내 문구도 기간 유형에 따라 구분하며 계열 분리·초안 보존·IME 가드는 유지.

#### UX-39 · 회의록 핵심 동선(녹음·전사·요약·검토) 대비 높이기·한국어 날짜·유연 폭·IME 보호(App)
- **상태**: 완료 (Cycle 9 PR)
- **화면**: 회의록 (`MeetingsScreen`, `MeetingAudioViews`)
- **파일:줄**: `Sources/WorkLogApp/MeetingAudioViews.swift:9-26`, `123-127`, `368-430`, `585-615`, `788-844`; `Sources/WorkLogApp/MeetingsScreen.swift:21-24`, `304-345`, `432-475`, `657-662`
- **문제**: 요약 갱신·녹음 중·미확정 구간·중단 복구 경고가 원시 `.orange`/`.red`/`.green`으로 대비 높이기를 무시함. 보관한 녹음 날짜가 시스템 로케일·시간대의 `Text(startedAt, format:)`으로 표시되고 회의 시간 표기 함수가 중복(`meetingDuration`)되어 KST 업무일·다른 화면 표기와 어긋날 수 있음. 전사 구간·화자 편집 시트와 메모 선택 시트가 고정 560/420pt·560x440pt이고 전사 구간·화자 이름·메모 선택 저장에 한글 IME 조합 가드가 누락됨. 장식 스피너의 VoiceOver 중복 발화와 좁은 행/액션의 고정 `HStack`도 남아 있음.
- **근거**: 코드 근거·회귀 테스트 (`MeetingUIUXPolishTests` 5개 통과, KST 업무일 단위 검증 포함; 실제 렌더링·IME·VoiceOver 실제 발화는 미검증)
- **영향**: 대비 높이기/한국어 날짜/시간대 일관성 저하, 좁은 분할 창에서 시트·행 잘림, IME 조합 중 Enter/Return 오동작 위험, VoiceOver 중복 안내.
- **제안(반영 완료)**: `MeetingWarningLabel`로 대비 높이기 대응 경고 통일, `MeetingTimeText.duration` 단일화, `MeetingRecordingLibraryView` 날짜를 `WorkCalendar` 업무일 + `ko_KR`/`calendar`/`timeZone` 명시 `Date.FormatStyle`로 표시, 시트 유연 폭과 `ViewThatFits`·줄바꿈·툴팁, 전사 구간·화자·메모 저장 `worklogHasMarkedText` 가드, 장식 스피너 `.accessibilityHidden(true)`, 선택 구간 대비 높이기 테두리, 장치/전사/재생/메모 접근성 라벨·힌트 보강.

#### UX-40 · 빠른 입력·검색 핵심 동선 경고 대비 높이기·복구 초안 안내·유연 폭·Secret 선택 표현(App)
- **상태**: 완료 (Cycle 9 PR)
- **화면**: 빠른 입력·검색 (`CapturePanel`, `CaptureTokenPicker`, `SearchPanel`, `SearchScreen`, `SearchSecretScope`, `SecretCaptureView`)
- **파일:줄**: `Sources/WorkLogApp/CapturePanel.swift:106-125`, `236-248`, `568-735`, `1128-1138`, `1442-1464`, `1670-1685`; `Sources/WorkLogApp/CaptureTokenPicker.swift:118-121`; `Sources/WorkLogApp/SearchPanel.swift:327`, `337-340`; `Sources/WorkLogApp/SearchScreen.swift:42`, `268-285`, `772-790`, `904`, `1123`, `1380`; `Sources/WorkLogApp/SearchSecretScope.swift:40-90`; `Sources/WorkLogApp/SecretCaptureView.swift:32`, `98`
- **문제**: 빠른 입력 경고가 원시 `.orange`/`.secondary`이고, 복구한 초안을 이어 쓰기 확인 없이 저장하려 하면 실패 재시도처럼 보이며 복구 초안 저장 차단 안내가 없음. 삭제된 업무/프로젝트·태그 선택 해제 버튼이 구분되지 않고, 업무 검색 목록 높이가 한 줄(`36pt`) 기준이라 두 줄 제목이 잘릴 수 있으며 관련 기록·날짜·토큰 팝오버가 고정 폭임. 검색 상단 필터 바와 Secret key 목록 헤더가 고정 `HStack`이고, 검색 Secret 선택 표시가 대비 높이기를 무시하며, 검색 결과·키보드 안내의 VoiceOver/툴팁이 부족함.
- **근거**: 코드 근거·회귀 테스트 (`CaptureSearchUIUXPolishTests` 7개 통과, Secret 잠금/검색 격리 단위 검증 포함; 실제 렌더링·IME·VoiceOver 실제 발화는 미검증)
- **영향**: 좁은 폭에서 팝오버·업무 목록 잘림, 복구 초안 저장 시 원인 불명 실패, 대비 높이기 검색 선택 식별 저하, Secret 값을 노출하지 않는 경계 유지 필요.
- **제안(반영 완료)**: `CaptureWarningLabel` 대비 높이기 대응, `recoveryBlocked` 상태로 복구 초안 저장 시 `이어 쓰기` 안내 표시·복구 초안 저장 차단, 누락 참조별 해제 버튼 분리, 업무 목록 행 높이 `52pt`·최대 `156pt` 보정과 제목·선택 안내 단일 툴팁, 관련 기록/날짜/태그/검색 필터/Secret 목록 팝오버 유연 폭, 검색 필터 바 560pt 기준 2행 전환, `KoreanDateLabel`·`WorkDatePicker` `WorkCalendar` 명시, Secret 선택 대비 높이기 강조, VoiceOver 라벨·힌트·툴팁 보강. IME 가드, 전역 단축키, 초안 보존, Secret 비노출·로컬 전용 경계 유지.

#### UX-41 · Secret 목록·조회·편집 화면 레이아웃·한국어 버전 날짜·대비 높이기·접근성 정리(App)
- **상태**: 완료 (Cycle 9 PR)
- **화면**: Secret (`SecretsScreen`, `SecretEditorView`, `SecretViewerTable`, `SecretCaptureView`)
- **파일:줄**: `Sources/WorkLogApp/SecretsScreen.swift:34`, `56-76`, `111-118`, `152`, `336-357`, `493-532`; `Sources/WorkLogApp/SecretEditorView.swift:47-50`, `73-105`, `236-270`, `320`, `425-438`; `Sources/WorkLogApp/SecretViewerTable.swift:13`, `80-96`, `164`; `Sources/WorkLogApp/SecretCaptureView.swift:32`, `98`
- **문제**: Secret 헤더 목적 부제가 비어 있고 콘텐츠 폭 700pt 기준 분할이라 960pt 창에서도 목록이 팝오버로 접힐 수 있으며 목록 팝오버가 고정 320x380임. 이전 버전 날짜가 시스템 로케일·캘린더에 따라 달라지고, 편집 검증 경고가 원시 색·대비 높이기를 무시하며, 편집 헤더·붙여넣기 버튼·하단 작업 행이 고정 `HStack`임. 상태 표기·접근성 라벨·힌트·툴팁과 편집 휴지통 버튼 키보드 활성화가 부족함.
- **근거**: 코드 근거·회귀 테스트 (`SecretsUIUXPolishTests` 6개 통과, 가짜 값의 work.sqlite/vault.sqlite/검색/메시지 비유입 검증 포함; 실제 렌더링·VoiceOver 실제 발화는 미검증)
- **영향**: 좁은 창/큰 글자에서 편집·버전 목록 잘림, 버전 시각 불일치, 대비 높이기 가독성 저하, VoiceOver 조작 안내 부족.
- **제안(반영 완료)**: `ScreenHeader` 목적 부제, 640pt 기준 분할과 목록 팝오버 유연 폭, 휴지통 시트 유연 폭, 이전 버전 날짜 `ko_KR`/`calendar`/`timeZone` 명시, 상태 배지·잠금 표기 통일, `SecretEditorWarningLabel` 대비 높이기 대응, 편집 헤더·붙여넣기 미리보기·하단 작업 행 `ViewThatFits`, 우클릭/키보드 휴지통 이동 활성화, 접근성 라벨·힌트·툴팁 보강(값 비노출 유지). Secret 경로의 로컬 전용·네트워크/AI/Keychain 호출 없음과 값 가림·평문 비저장 경계 유지.

---

### [중간] Cycle 10 대상 — 주제: 오늘·설정·Secret 휴지통 마무리와 알림 업무 전환 IME·문구 정합성 (`improve/ux-cycle-10-polish`)

> **Cycle 10 검증 완료 범위 (2026-12-24 KST)**
> - **실행해 통과**: `swift build --build-tests --disable-sandbox`(exit 0) · `swift test --disable-sandbox`(exit 0, 1,373개 실행·실패 0, 신규 `DayUIUXPolishTests`·`SettingsUIUXPolishTests`·`TrashUIUXPolishTests`·`TaskNotificationNavigationPolishTests` 17개 포함) · `scripts/check-macos.sh`(exit 0, 11단계 전체 통과, 206초 — Swift build, Core tests, ChatGPT identity/loopback, meeting recording recovery/termination/audio, diagnostics privacy, release build, distribution/signing, DMG package).
> - **실행 못 함(통과로 간주하지 않음)**: 실제 화면 렌더링과 840·960·1280pt별 시각 배치, 스크린샷·AX 트리 자동 조회, VoiceOver 실제 발화, 한글 IME 조합 동작(알림 클릭 중 조합 대기 포함), 200% 글자 확대, 시스템 '대비 높이기' 실제 전환, 실제 키보드/포커스 이동, 실제 macOS 알림 클릭. 사유: 이번 세션은 비대화형 셸 검증만 수행해 GUI 세션·TCC 화면 자동화 권한이 필요한 수동 앱 조작을 열지 않았고 `scripts/check-macos.sh`에도 GUI 자동 조작 검증이 포함되지 않는다. 헤드리스 G1~G4(`scripts/maclab/run-task-navigation-check.sh`)는 샌드박스 밖에서 재시도했으나 `MeetingCohereEngine.swift:3`의 `import FluidAudio`가 요구하는 `MachTaskSelfWrapper` 모듈이 검사 빌드 입력에 없어 컴파일 단계에서 실패(exit 1)했고 11그룹을 실행하지 못했다.

#### UX-42 · 오늘 화면(`DayScreen`) 한국어 날짜·시각 통일·좁은 폭/대비 높이기·접근성(App)
- **상태**: 완료 (Cycle 10)
- **화면**: 오늘 (`DayScreen`, `DayFlowLayout`)
- **파일:줄**: `Sources/WorkLogApp/DayScreen.swift:34-57`, `65-108`, `150-263`, `291-412`, `457-599`, `654-672`, `1009-1053`
- **문제**: 타임라인·수집 활동 시각이 시스템 로케일·시간대의 `.time` 표기이고 `timeZone`만 환경으로 주입해 `WorkCalendar`의 calendar·업무일과 어긋날 수 있었음. AI 정리 생성 시각도 `.date`/`.time`을 분리 표시해 한국어 날짜·시간 통일이 빠졌음. 날짜 컨트롤·요약 칩·주간 링크·업무 헤더가 고정 `HStack`이라 좁은 폭에서 압박되고, 텍스트 강조가 원시 `.secondary`/`.orange`/`.red`/`.green`이라 시스템 '대비 높이기'를 무시했으며, 행·단축키 안내의 VoiceOver 라벨·힌트·툴팁과 장식 아이콘 숨김이 부족했음.
- **근거**: 코드 근거·회귀 테스트 (`DayUIUXPolishTests` 4개 통과; 실제 렌더링·VoiceOver 실제 발화·실제 대비·확대는 미검증)
- **영향**: 다른 화면과의 날짜·시각 불일치, 좁은 창에서 요약·업무 메타데이터 잘림, 대비 높이기 가독성 저하, VoiceOver 정보 누락.
- **제안(반영 완료)**: `koreanTime`/`koreanDateTime`으로 `ko_KR`·`calendar.calendar`·`timeZone` 명시, `WorkCalendar` 업무일 기준 `KoreanDateLabel` 적용, `WorkDatePicker`에 `calendar:` 명시. `mutedText`와 대비 높이기 분기로 보조 문구·경고·상태 색 정리, `DayFlowLayout`과 `ViewThatFits`·줄바꿈·`.fixedSize`로 좁은 폭 대응, 고정 폭 프레임 제거. 장식 아이콘 `.accessibilityHidden(true)`, 단축키·AI 정리 시각·요약 칩·보류 토글·업무/수집 활동 행의 VoiceOver 라벨·힌트와 `.worklogHelp` 보강.

#### UX-43 · 설정 화면(`SettingsScreen`) 유연 레이아웃·대비 높이기·접근성·Secret 격리(App)
- **상태**: 완료 (Cycle 10)
- **화면**: 설정 (`SettingsScreen`)
- **파일:줄**: `Sources/WorkLogApp/SettingsScreen.swift:50-53`, `122-165`, `206-280`, `298-355`, `402-564`, `653-785`
- **문제**: 설정 라벨과 입력이 고정 `HStack`과 `minWidth` 180/150pt로 배치되어 좁은 창·큰 글자에서 가로로 넘칠 수 있었음. 보조 문구·키캡·미등록 표시가 공용 muted 색을 직접 써서 대비 높이기를 반영하지 않았고, 작업 이름·도움말이 한 줄로 잘릴 수 있었음. 설정 검색·입력 필드·모델/사고 수준/스킬 선택·백업 경로·알림 시각·API 키 저장/삭제·DeepSeek 기본값 버튼에 VoiceOver 라벨·힌트·툴팁·키보드 활성화가 부족했고 AI 연결 요약이 여러 요소로 분리되어 읽혔음.
- **근거**: 코드 근거·회귀 테스트 (`SettingsUIUXPolishTests` 4개 통과, Secret 설정 구역의 격리 안내·비네트워크/비AI 불변식 포함; 실제 렌더링·VoiceOver 실제 발화·실제 대비·확대·키보드 탐색은 미검증)
- **영향**: 좁은 창에서 설정 행 잘림, 대비 높이기 가독성 저하, VoiceOver 탐색·키보드만의 설정 조작 불편.
- **제안(반영 완료)**: `field`·`numberField`가 `LabeledContent`와 `ViewThatFits`로 라벨과 입력을 세로 분리하고, API 키·연결 상태·모델 목록·백업·푸터 동작 행을 좁은 폭에서 래핑. 고정 최소 폭과 `.lineLimit(1)` 제거, 백업 경로 `textSelection(.enabled)`. `mutedText`·대비 높이기 경고색·테두리 적용, 검색/필드/버튼의 접근성 라벨·힌트·툴팁·`.focusable()`·`.worklogKeyboardActivation` 보강, AI 연결 요약 `.accessibilityElement(children: .combine)`. Secret 격리 안내와 Secret 설정 영역의 네트워크·AI·Keychain 호출 없음 유지.

#### UX-44 · Secret 휴지통(`TrashScreen`·`SecretTrashList`) 문구·대비 높이기·유연 폭·접근성·격리 정리(App)
- **상태**: 완료 (Cycle 10)
- **화면**: Secret 휴지통 (`TrashScreen`, `SecretsScreen`의 `SecretTrashList`)
- **파일:줄**: `Sources/WorkLogApp/TrashScreen.swift:14-31`, `Sources/WorkLogApp/SecretsScreen.swift:108-118`, `454-591`
- **문제**: 휴지통 헤더·안내가 Secret 전용·일반 기록/AI/검색/로그 비유입 경계를 충분히 설명하지 않았고, 빈/잠금/초안/영구 삭제 문구가 복원과 영구 삭제의 차이·과거 백업 한계를 일관되게 안내하지 않았음. 제목·그룹·안내가 공용 muted 색을 직접 써서 대비 높이기를 무시했고 행 동작이 고정 `HStack`이었음. 잠금 해제·복원·영구 삭제의 VoiceOver 라벨·힌트·키보드 활성화와 상태 변화 시 포커스 이동이 부족했고, 영구 삭제 확인창이 대상 이름을 표시하지 않았으며 목록 변경 뒤 이전 `purgeId`가 남을 수 있었음.
- **근거**: 코드 근거·회귀 테스트 (`TrashUIUXPolishTests` 4개 통과 — 가짜 Secret으로 복원 시 이력 유지, 영구 삭제가 현재 보관함에만 적용되고 과거 백업 한계 안내, 잠금 시 휴지통 메타데이터 제거, work/vault SQLite·검색·메시지에 값 미유입 검증; 실제 렌더링·VoiceOver 실제 발화·키보드 포커스 이동은 미검증)
- **영향**: 좁은 폭에서 동작 버튼 압박, 대비 높이기 가독성 저하, 삭제 대상·복원 결과 오해와 VoiceOver 조작 불편.
- **제안(반영 완료)**: 두 화면 헤더 목적 문구를 'Secret 전용'으로 통일하고 Secret 격리·복원/영구 삭제/과거 백업 안내 보강. `mutedText`·대비 높이기 적용, 행 동작 `ViewThatFits`·뷰포트 폭 채움·줄바꿈, 빈 그룹명 숨김, 제목 헤더 trait. 접근성 라벨·힌트·툴팁과 Return/Space 키보드 활성화, 상태 변경 시 포커스 이동. `purgeTitle` 폴백('선택한 Secret')과 목록에서 사라진 `purgeId` 정리, 확인창에 대상 이름·과거 백업 한계 표시.

#### UX-45 · 알림 업무 전환 IME 판정 공용화·Secret 복사 문구 정합성(App + Docs)
- **상태**: 완료 (Cycle 10)
- **화면**: 업무 상세·중첩 편집창·마감 알림 전환 (`AppController`, `KeyboardNavigation`, `TaskDetailScreen`, `TaskEditingSheets`, `SecretsModel`, 문서)
- **파일:줄**: `Sources/WorkLogApp/KeyboardNavigation.swift:183-198`, `Sources/WorkLogApp/AppController.swift:427-495`, `Sources/WorkLogApp/TaskDetailScreen.swift:352-354`, `Sources/WorkLogApp/TaskEditingSheets.swift:187-189`, `Sources/WorkLogCore/Presentation/SecretsModel.swift:356-364`, `scripts/maclab/task-navigation-check.swift:232-236`, `326-331`
- **문제**: 알림 활성화 중 `NSApp.keyWindow`가 nil이거나 다른 창이 되면 `keyWindow`만 보던 한글 IME 조합 판정이 조합을 놓칠 수 있었음. 업무 전환(`AppController`)은 이미 메인 창+시트 체인을 보도록 수정돼 있었지만 `TaskDetailScreen`·`TaskEditingSheets`의 저장·취소 가드는 `keyWindow`만 확인했음. `SecretsModel.copyRow` 문구와 `docs/ux-flows.md §3.8` 예시가 서로 달랐음(코드가 설정 시간·조건을 정확히 설명).
- **근거**: 코드 근거·회귀 테스트 (`TaskNotificationNavigationPolishTests` 5개 통과, 소스 불변식·복사 문구·문서 정합성 포함; 2026-12-30 KST 헤드리스 11그룹 통과, 실제 알림 클릭·실제 한글 IME 조합은 화면 잠금으로 실행 못 함)
- **영향**: 알림 클릭 시 편집 중 한글 조합·초안을 잃거나 다른 업무로 전환될 위험, 복사 안내 문서와 실제 문구 불일치.
- **제안(반영 완료)**: 공용 `worklogMainWindowChainHasMarkedText()`를 추가해 키 창 상태와 무관하게 모든 메인 창과 `attachedSheet` 체인에서만 조합을 검사(체인 밖 키 창·패널은 무시)하고 `AppController`·`TaskDetailScreen`·`TaskEditingSheets`가 같은 판정을 사용. 조합 중 알림 요청 보류·첫 요청 유지·조합 종료 후 공통 경로 재진입·상세 닫기/재시작 시 대기 취소를 유지. 헤드리스 G1·G4에 공용 판정 확인 추가. `ux-flows.md §3.8`을 실제 복사 문구("복사했습니다. N초 후 같은 복사 항목이 남아 있을 때만 지웁니다.", 값·key 미표시)에 맞추고 `ux-verification.md`·`task-notification-navigation.md`를 최신 코드·검증 결과로 갱신. Core 계약(`Models.swift` 등)·기존 DB Migration SQL은 변경하지 않음.

---

### [낮음] 후속 후보 — 추후 관찰·검토 대상
- Cycle 8 교차 검토에서 남았던 `MeetingAudioViews.swift` 잔여 `.foregroundStyle(.orange)` 경고와 `CapturePanel`·`SearchPanel`·`SecretsScreen`·`SecretEditorView` 960pt/VoiceOver/대비 높이기 점검 항목은 Cycle 9에서 처리했다.
- 실제 화면 렌더링·VoiceOver 발화·한글 IME 조합·200% 글자 확대·대비 높이기 실제 전환은 Cycle 9에서 자동 검증하지 못했으므로, 다음 GUI 검증 세션에서 확인할 후속 후보다.
- 2026-12-30 KST 재검증: `bash scripts/maclab/run-task-navigation-check.sh` exit 0으로 11그룹 전체 통과(업무 전환 7그룹 + IME 대기 G1~G4). `bash scripts/maclab/run-meeting-fake-audio-check.sh` exit 0으로 가짜 음성 검사 통과 5·실패 0·실행 못 함 3(실제 마이크·설치 모델 정확도·화면 확인). `bash scripts/maclab/run-notification-hangul-check.sh --output-dir /tmp/worklog-notification-hangul-20261230-1325`는 화면 잠금(`SCREEN_LOCKED`)으로 종료 코드 2, 통과 0·실패 0·실행 못 함 4(`cancel`·`discard`·`same`·`hangul`)였다. 실제 화면 렌더링·VoiceOver 실제 발화·한글 IME 조합(알림 클릭 중 포함)·200% 글자 확대·대비 높이기 실제 전환·실제 키보드/포커스 이동·실제 macOS 알림 클릭은 실행하지 못했으며 다음 GUI 검증 세션에서 확인할 후속 후보다.

---

## 완료 이력
- **Cycle 10 — Cycle 10 PR (2026-12-24 13:13 KST 작성)**: UX-42 ~ UX-45 완료 (`DayScreen` 한국어 날짜·시각 통일·`DayFlowLayout`/`ViewThatFits`·대비 높이기·접근성, `SettingsScreen` `field`/`numberField` 유연 레이아웃·대비 높이기·접근성·Secret 격리, Secret 휴지통 문구·대비·유연 폭·접근성·`purgeTitle`/포커스 정리, 알림 업무 전환 공용 `worklogMainWindowChainHasMarkedText()` IME 판정·`SecretsModel.copyRow` 문구 문서 정합성 + 신규 `DayUIUXPolishTests`·`SettingsUIUXPolishTests`·`TrashUIUXPolishTests`·`TaskNotificationNavigationPolishTests` 17개 + 읽기 전용 교차 검토에서 재현한 메인 창 체인 밖 키 창 조합 차단 지적 반영). 검증: macOS 26 SDK `swift build --build-tests --disable-sandbox` exit 0, `swift test --disable-sandbox` 1,373/1,373 통과, `scripts/check-macos.sh` 11단계 전체 통과(206초). 미검증(실행 못 함): 실제 화면 렌더링·840/960/1280pt 시각 배치·스크린샷·AX 트리 자동 조회·VoiceOver 실제 발화·한글 IME 조합(알림 클릭 중 포함)·200% 글자 확대·대비 높이기 실제 전환·실제 키보드/포커스 이동·실제 macOS 알림 클릭(비대화형 셸이라 GUI/TCC 수동 세션 미실행), 헤드리스 G1~G4(검사 빌드에 `MachTaskSelfWrapper` 모듈 누락으로 컴파일 단계 exit 1). `scripts/release.sh`와 앱 배포는 수행하지 않았다.
- **Cycle 9 — Cycle 9 PR (2026-12-24 07:56 KST 작성, 머지 전)**: UX-38 ~ UX-41 완료 (주간보고·성과자료 헤더/기간/보관함/근거/전환 날짜, 회의록 경고/한국어 녹음 날짜/유연 폭/IME 가드, 빠른 입력 복구 초안 안내·검색 필터 2행·Secret 선택 대비, Secret 목록/편집 유연 폭·버전 날짜·접근성 + 신규 `ReportsUIUXPolishTests`·`MeetingUIUXPolishTests`·`CaptureSearchUIUXPolishTests`·`SecretsUIUXPolishTests` 24개 + 읽기 전용 교차 검토에서 재현한 업무 행 중복 툴팁·월간 이상 주간보고 전환 안내 지적 반영). 검증: macOS 26 SDK `swift build --build-tests --disable-sandbox` 통과(변경 파일 경고 0건), `swift test --disable-sandbox` 1,356/1,356 통과, `scripts/check-macos.sh` 11단계 전체 통과(206초). 미검증: 실제 화면 렌더링·840/960/1280pt 시각 배치·스크린샷·AX 트리 자동 조회·VoiceOver 실제 발화·한글 IME 조합·200% 글자 확대·대비 높이기 실제 전환·실제 키보드/포커스 이동(비대화형 셸 세션이라 GUI 검증 미실행, 통과로 간주하지 않음). PR 머지·`scripts/release.sh` 실행은 범위 밖으로 수행하지 않았다.
- **Cycle 7 — PR #119 (`3826a59`, 2026-12-22 18:40 KST 머지)**: UX-27 ~ UX-32 완료 (`PromptEditorView` 4버튼 푸터 `ViewThatFits`·편집 대상 VoiceOver, `DiagnosticSettingsSection` 저장 불가 경고 대비 높이기·액션 바 `ViewThatFits`·`ProgressView` 분리, `TaskNotificationScheduler` 마감 알림 `KoreanDateLabel`, `MeetingsScreen` 헤더/고아 녹음 `ViewThatFits`·배너 닫기 겹침 방지, `ProjectCreationSheet` 유연 폭·툴팁, `RelatedRecordPicker` 단축키 VoiceOver·툴팁 + 읽기 전용 교차 검토 M1 반영). 검증: macOS 26 SDK `swift build --build-tests` 통과(변경 파일 경고 0건), `swift test` 1,301/1,301 통과, `distribution/tests` 64/64 OK(2 skip), `WorkLogReviewCycle7.app --ui-test-fixture empty|many` 기동 확인, GitHub Actions `macOS build/build-and-test` 통과(11m43s).
- **Cycle 6 — PR #116 (`9a21bf6`, 2026-12-22 16:48 KST 머지)**: UX-22 ~ UX-26 완료 (`GraphScreen`/`AppRootView` 명시적 `WorkCalendar`·인스펙터 날짜 통일·`ViewThatFits`, `SourceActivityDetailView` `ko_KR`/calendar/timeZone·좁은 헤더/액션, `BackupScreen` `ko_KR` 타임스탬프·실패 경고 대비 높이기, `SettingsScreen` 푸터/API 키 `ViewThatFits`·오류 배너 대비 높이기, `ActivityIntegrationSettingsView` 줄바꿈·`ViewThatFits`·`ProgressView` VoiceOver + 읽기 전용 교차 검토 반영). 검증: macOS 26 SDK `swift build --build-tests` 통과(변경 파일 경고 0건), `swift test` 1,301/1,301 통과, `distribution/tests` 63/63 OK(2 skip), `WorkLogReviewCycle6.app --ui-test-fixture empty|many` 기동 확인, GitHub Actions `macOS build/build-and-test` 통과(8m28s).
- **Cycle 5 — PR #113 (`ea022cb`, 2026-12-22 15:24 KST 머지)**: UX-16 ~ UX-21 완료 (`MemoDetailScreen` 한국어 날짜·`"개정"`·대비 높이기·`ViewThatFits`·`DateFormatter` 캐싱, `TaskDetailScreen` 이력 날짜 통일·`activityComposer` `ViewThatFits`, `TaskEditingSheets` 원래 기록 날짜·줄바꿈·툴팁, `SearchScreen`/`SourceRecordSheet` 날짜 통일·좁은 헤더, `ReportsScreen` 상세 성과 근거 날짜·줄바꿈, `MarkdownDocumentView` 제목/인용구 줄바꿈·코드 블록 언어 VoiceOver + 읽기 전용 교차 검토 반영). 검증: macOS 26 SDK `swift build --build-tests` 통과(변경 파일 경고 0건), `swift test` 1,294/1,294 통과, `distribution/tests` 60/60 OK(5 skip), `WorkLogReviewCycle5.app --ui-test-fixture empty|many` 기동 확인, GitHub Actions `macOS build/build-and-test` 통과(12m50s).
- **Cycle 4 — PR #112 (`ffce87a`, 2026-12-22 09:48 KST 머지)**: UX-11 ~ UX-15 완료 (`TaskListScreen` 중복 VoiceOver 마감 문구 수정·`ViewThatFits`, `TaskDetailScreen` 마감 지남 경고·한국어 날짜 통일, `ProjectsScreen` VoiceOver 한국어 날짜·줄바꿈·툴팁, `SearchScreen` 상단 범위 바 `ViewThatFits`, `SubmissionReportRichView` 제목 줄바꿈·항목 VoiceOver + 읽기 전용 교차 검토 반영). 검증: macOS 26 SDK `swift build --build-tests` 통과(변경 파일 경고 0건), `swift test` 1,294/1,294 통과, `distribution/tests` 60/60 OK(5 skip), `WorkLogReviewCycle4.app --ui-test-fixture empty|many` 기동 확인, GitHub Actions `macOS build/build-and-test` 통과(11m35s).
- **Release v0.18.0 — PR #111 (`213c798`, 2026-12-22 09:10 KST 머지 · 09:53 KST 정식 배포 완료)**: `VERSION` `0.17.0` → `0.18.0`, `macos-release.yml` Run `50932399456` 통과, `WorkLog-0.18.0-arm64.dmg` · `release-manifest.json` · `appcast.xml` 정식 릴리즈 게시 완료(PR #107, #108, #109, #110 포함).
- **Cycle 3 — PR #110 (`c8891f9`, 2026-12-22 04:07 KST 머지)**: UX-09 ~ UX-10 완료 (Ticket 3-1 `QuizModel` 한국어 작업 상태 라벨 + `QuizModelStatusTests`, Ticket 3-2 `QuizCard` AI 미연결 `설정에서 연결`·`WorkCalendar` 명시·줄바꿈, Ticket 3-3 `ReportLibraryScreen` 확정본 배지 VoiceOver 라벨·`⇧⌘C` 복사 단축키 + 읽기 전용 교차 검토 반영 `ReportsScreen.aiJobStatusTitle` 단일화). 검증: macOS 26 SDK `swift build --build-tests` 통과(변경 파일 경고 0건), `swift test` 1,294/1,294 통과, `distribution/tests` 60/60 OK(5 skip), `WorkLogReviewCycle3.app --ui-test-fixture empty|many` 기동 확인, GitHub Actions `macOS build/build-and-test` 통과(12m10s). 미검증: 로컬 비대화형 셸 권한 제한으로 스크린샷 렌더링·AX 트리 자동화·IME·VoiceOver 실제 발화.
- **Cycle 2 — PR #109 (`7cb5a06`, 2026-12-22 03:37 KST 머지)**: UX-05 ~ UX-08 완료 (Ticket 2-1 `ReportsModel` 제출 전 점검·지난주 대비·다음 행동 안내 + `ReportsReviewSummaryTests`, Ticket 2-2 `PlanScreen` 좁은 창 `ViewThatFits`, Ticket 2-3 `ReportDiffView` 줄 수 요약·대비 높이기, Ticket 2-4 `ReportsScreen` 제출 전 점검·원문/미리보기 토글·상단 상태 피드백, Ticket 2-5 `ReportsScreen` 버전 배지·재생성 카드·AI 설정 복구 링크·아이콘 버튼·단축키 안내 + 읽기 전용 교차 검토 반영). 검증: macOS 26 SDK `swift build --build-tests` 통과(변경 파일 경고 0건), `swift test` 1,279/1,279 통과, `distribution/tests` 60/60 OK(5 skip), `WorkLogReviewCycle2.app --ui-test-fixture empty|many` 기동 확인, GitHub Actions `macOS build/build-and-test` 통과(11m25s). 미검증: 로컬 비대화형 셸 권한 제한으로 스크린샷 렌더링·AX 트리 자동화·IME·VoiceOver 실제 발화.
- **Cycle 1 — PR #107 (`a887155`, 2026-12-22 02:27 KST 머지)**: UX-01 ~ UX-04 완료 (Ticket 1-1 `DayViewModel` 일일·주간 요약, Ticket 1-2 `DayScreen` 요약 스트립·주간/일간 연결, Ticket 1-3 `DayScreen` 마감 지남·기록 유무·빈 상태 복구·VoiceOver, Ticket 1-4 `ReportRangeLabel` 포함 범위 한국어화 및 일간/기간 버튼 비활성화). 검증: macOS 26 SDK `swift build --build-tests` 통과, `swift test` 1,276/1,276 통과, `distribution/tests` 60/60 OK(5 skip), GitHub Actions `macOS build/build-and-test` 통과. 미검증: 로컬 비대화형 셸 권한 제한으로 스크린샷 렌더링·AX 트리 자동화·IME·VoiceOver 실제 발화.
