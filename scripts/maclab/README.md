# Maclab UI 검증

실제 macOS 화면과 키보드 동선을 확인하는 가짜 데이터 전용 도구다. 스크립트가 있다는 사실이나 구문 검사 통과를 GUI 검증 성공으로 간주하지 않는다. 각 실행의 종료 코드, JSON, 스크린샷을 함께 확인한다.

## 이 Mac에서 빠르게 보기

`baton`이 설치된 Mac에서는 `baton screen`이 `.baton/screen.json`대로 fixture 앱을 빌드해 띄우고, 누르고 입력한 뒤 이미지와 요소 목록을 돌려준다. 권한과 Maclab이 필요 없고 화면이 잠겨 있어도 된다. 전역 핫키, OS 알림, 한글 조합 입력, 다른 앱과의 전환은 확인하지 못하므로 아래 도구를 쓴다.

```sh
baton screen --state all --theme light,dark "key cmd+2" "shot 업무"
```

## 업무 알림 전환 회귀

`swift build --build-tests` 뒤 `bash scripts/maclab/run-task-navigation-check.sh`는 실제 AppController와 Core 모델을 가짜 저장소로 검사한다. 전역 핫키는 대역이며 화면·OS 알림·IME 검증을 대신하지 않는다.

`task-notification-navigation-check.js`는 별도의 DEBUG 리뷰 번들(`dev.worklog.TaskNavigationReview`)만 허용한다. 실제 OS 알림 모드는 `~/.local/state/worktrail-issue-52-review/TaskNavigationReview.app` 경로를 요구한다. 번들은 `ditto`로 복사하고 항상 `open -n <번들> --args --ui-test-fixture many --ui-test-task-notification <동작>`처럼 fixture 인자와 함께 실행한다. 인자 없이 실행하면 DEBUG 빌드도 실제 사용자 저장소와 키체인을 열므로 등록만 필요하면 실행 대신 `lsregister -f <번들>`을 쓴다. `/tmp` 아래 번들은 in-temp-dir로 표시되어 usernoted가 `UNErrorCodeNotificationsNotAllowed`로 거부하므로 임시 디렉터리에서는 실행하지 않는다. `--ui-test-fixture many --ui-test-task-notification cancel|discard|same`로 매번 새 프로세스를 실행한 직후 아래 명령을 실행한다. 첫 알림 권한 허용과 화면 깨우기는 호출자가 처리한다. 실제 사용자 앱에는 이 인자를 사용하지 않는다.

```sh
osascript -l JavaScript scripts/maclab/task-notification-navigation-check.js --pid <fixture-pid> --action cancel
```

OS 권한 요청이 실패하면 자동 우회하지 않는다. 콜백만 검사하려면 앱에 추가로 `--ui-test-task-notification-dispatch callback`, helper에 `--dispatch callback`을 명시한다. 콜백 모드는 계속 `/tmp/worktrail-issue-52-review`의 번들을 사용한다. 결과의 `actualNotificationClicked`와 `callbackInvoked`를 구분해 기록한다. `--compose-hangul`은 `--action cancel`과 함께 두벌식 한국어 입력 소스로 `하`를 조합한 뒤 알림을 클릭하는 검사에 쓰고, `--screenshot-dir DIR`은 fixture 창 스크린샷을 남긴다. 실행 결과와 남은 검증은 [업무 알림 보호 문서](../../docs/task-notification-navigation.md)를 따른다.

### 알림·한글 조합 반복 검사

`bash scripts/maclab/run-notification-hangul-check.sh [--output-dir DIR]`는 검토용 DEBUG 번들(`dev.worklog.TaskNavigationReview`)을 `$HOME/.local/state/worktrail-issue-52-review/TaskNavigationReview.app`에 만들고 네 시나리오를 각각 새 프로세스로 실행한다: 실제 OS 알림 클릭 `cancel`, `discard`, `same`과 두벌식 한글 조합 중 `cancel` 알림 클릭(`--compose-hangul`). `baton screen`은 쓰지 않는다. 결과는 지정 출력 디렉터리의 `results.json`과 `screenshots/`에 남고, 기본 출력은 저장소 밖 `$HOME/.local/state/worktrail-notification-hangul/<KST 시각>-<pid>`다.

- `screen-safety-guard.sh`는 다른 maclab 스크립트에서도 source해 쓸 수 있는 공용 가드다. 화면 잠금 해제·콘솔 세션·`HIDIdleTime` 300초 이상을 확인한 뒤에만 화면 조작을 시작한다. 실행 중에는 0.25초 간격으로 감시해 잠금이나 사용자 입력(`HIDIdleTime`이 300초 미만으로 초기화)을 감지하면 기록된 자식·앱 프로세스에 종료 신호를 보내고 사유를 남긴다. `bash scripts/maclab/screen-safety-guard.sh check`로 단독 확인할 수 있다(0=안전, 2=차단).
- 실행 명령은 시작할 때 `caffeinate`로 화면을 깨우고 끝날 때까지 켜 둔다. 암호를 요구하지 않는 화면 꺼짐 잠금은 이때 풀리고, 암호가 필요한 잠금은 풀지 않고 `SCREEN_LOCKED`로 끝난다.
- 집중 모드(방해 금지)가 켜져 있으면 배너가 뜨지 않아 `SYNTHETIC_NOTIFICATION_NOT_VISIBLE`(blocked)로 끝난다. 실행 전에 제어 센터에서 끈다. 스크립트는 집중 모드를 바꾸지 않는다.
- 검사가 보내는 키·클릭도 `HIDIdleTime`을 초기화한다. helper가 보낸 시각을 기록하고(`--input-log`), 가드는 그 순간의 입력만 제외한다. 그 밖의 입력은 전처럼 중단시킨다.
- 2026-12-30 실제 실행: `cancel`은 앱 활성화·키 입력·초기 내용 확인까지 통과하고 집중 모드 때문에 알림 단계에서 `blocked`. 실제 알림 클릭과 한글 조합은 아직 확인하지 못했다.
- 종료 코드는 모두 통과 0, 실패 또는 정리 실패 1, 하나라도 `blocked`면 2다. `blocked`는 절대 `passed`로 세지 않으며, 전체 `status`도 이를 반영한다. 정상 종료·실패·사용자 입력 중단·`INT`/`TERM`/`HUP` 시 입력 소스를 처음 값으로 되돌리고 검토용 앱 프로세스·번들·새로 생긴 `WorkLog-UI-many-*` 임시 데이터를 지운다. 결과 JSON과 스크린샷은 유지한다.
- 같은 시각에 두 실행이 겹치지 않도록 `$HOME/.local/state/worktrail-notification-hangul.lock`으로 잠근다. 다른 실행이 살아 있으면 아무것도 건드리지 않고 네 시나리오 모두 `RUNNER_ALREADY_RUNNING`(blocked, 종료 코드 2)으로 끝난다. 소유 프로세스가 없는 오래된 잠금은 이어받는다.
- `bash scripts/maclab/test-notification-hangul-check.sh`는 화면을 건드리지 않는 검증이다. 문법, 잠금·유휴 5분 미만 차단, 사용자 입력 중단·정리, 시그널 정리, 동시 실행 차단, `blocked` JSON 집계를 가짜 명령·가짜 `HOME`/`TMPDIR`로 확인한다.

## 준비와 실행

- 기존 Maclab 플러그인 연결, 계정·예산 설정, `.build/maclab` 업로드 허용이 필요하다. 이 도구는 계정이나 예산 설정을 생성·변경하지 않는다.
- 원격 Mac에는 macOS 26.0 이상, macOS 26 이상 SDK와 프로젝트가 요구하는 Swift 도구체인, System Events 자동화·손쉬운 사용 권한이 필요하다. 패키지 의존성 다운로드에는 네트워크가 필요할 수 있다.
- 검토할 소스와 `.maclab/tests/*.json`을 커밋하고 작업 트리를 정리한 뒤 저장소 루트에서 아카이브를 만든다. `after`는 현재 작업 트리를 복사하므로 커밋과 아카이브가 일치해야 한다.

```sh
bash scripts/maclab/package-source.sh
# 다른 비교 기준이 필요하면:
bash scripts/maclab/package-source.sh <baseline-commit> .build/maclab/ui-review.tar
```

기본 기준 커밋은 `2bc2a3e367eaf941f9d88190d56d0d96d3af4440`이다. 아카이브 루트에는 `WorkLogReview.app`, `baseline/`, `after/`, `scripts/maclab/`, `review-build.txt`이 들어간다. 두 버전은 동일한 현재 `UITestFixture.swift`와 시작용 `AppController.swift`를 사용한다. 따라서 기준본은 과거 UI와 동일한 가짜 데이터의 비교용이며, 과거 시작 동작 전체를 그대로 재현하는 빌드는 아니다.

Maclab의 `mac_test_start`에 아래 `test_name`과 검증 목적을 전달한다. 실제 준비·실행 결과는 반환된 run ID로 `mac_test_status`에서 확인한다.

| test_name | 정의 | 자동 실행 범위 |
| --- | --- | --- |
| `ui-review` | [ui-review.json](../../.maclab/tests/ui-review.json) | Before/After 빌드, `many` 데이터, 날짜 화면 크기별·주요 화면 스크린샷, AX 창/컨트롤 범위 점검 |
| `ui-flows` | [ui-flows.json](../../.maclab/tests/ui-flows.json) | After 빌드, Memo 핫키 입력·저장·이전 앱 복귀, ⌘N 입력창 회귀 검사 |
| `ui-edge-cases` | [ui-edge-cases.json](../../.maclab/tests/ui-edge-cases.json) | After 빌드, `empty`·`few`의 세 가지 창 크기와 `many` 화면 비교 |
| `keyboard-ux` | [keyboard-ux.json](../../.maclab/tests/keyboard-ux.json) | After 빌드, 실제 fixture 실행 인자 검증, 전역 핫키·⌘N·탭 반복 전환·화면 이동·검색·메모 저장·복귀, 미저장 확인·체크리스트 입력·Secret Tab 순서, 빈 화면 포커스 |

`ui-review`는 약 960×640, 1280×800, 1440×875pt를 요청한다. 호스트의 화면 작업 영역과 앱 최소 크기에 따라 실제 크기는 달라질 수 있으므로 AX 결과의 실제 frame을 기록한다. 스크린샷 이름만으로 해당 화면이 열렸다고 판단하지 않는다.

모든 정의의 빌드 단계 제한은 단계당 600초이며, 자동 실행 후 수동 확인 시간은 최대 900초다. `exploration.ready=true`일 때 한 번에 한 동작을 실행하고 이전 동작의 완료를 확인한다. `accepted:true`는 접수일 뿐 성공이 아니다. 확인을 마치면 `mac_test_finish`를 요청하고 cleanup·정산 상태도 확인한다.

## 가짜 데이터 격리

아카이브에는 소스·테스트·패키지 정의만 포함하며 로컬 DB, 설정, Keychain, 토큰을 포함하지 않는다. 반드시 DEBUG 리뷰 번들 `dev.worklog.UIReview`를 `--ui-test-fixture empty|few|many`로 실행한다. fixture는 임시 저장 경로, 가짜 인증·암호화 키 저장소, 합성 기록을 사용하며 실제 회사 데이터나 자격증명을 읽지 않는다. Secret에는 AI를 호출하지 않는다. 리뷰 번들은 자동 업데이트 피드도 설정하지 않는다.

Before와 After의 프로세스 이름은 모두 `WorkLogApp`이고 번들 ID도 같다. 한 번에 하나만 실행한다. `--fixture` 옵션과 번들 ID 확인만으로 앱이 격리된 데이터로 시작되었다고 증명할 수는 없으므로 실행 인자를 반드시 확인한다. 워크플로 스크립트는 클립보드를 가짜 문장으로 바꾸고 가짜 데이터에 기록·수정을 남길 수 있다. 기존 초안이나 열린 시트가 있으면 닫거나 새 fixture 프로세스로 시작한다.

원격 Mac에서 아카이브를 푼 디렉터리를 작업 경로로 삼아 직접 실행할 수도 있다.

```sh
bash scripts/maclab/build-remote.sh before
bash scripts/maclab/build-remote.sh after
open -n After.app --args --ui-test-fixture many
```

## 추가 동선 검사

현재 메인 창의 화면 이동은 ⌘1 오늘, ⌘2 업무, ⌘3 프로젝트, ⌘4 주간보고, ⌘5 성과자료, ⌘6 리포트 보관함, ⌘7 Secret, ⌘8 검색, ⌘9 관계 그래프다. 회의록·휴지통에는 번호가 없다. `keyboard-empty.js`는 ⌘9 → ⌘0(사이드바 포커스) → ↓(회의록) → ↓(휴지통)로 이동한 뒤 잠금 화면·콘텐츠 포커스를 확인한다. `secret-flow.js`의 대체 진입은 ⌘7이며, `verify-ui.js`의 Secret 캡처와 `resize` 인자도 `7`을 사용한다(지원 인자: `1`, `2`, `4`, `5`, `7`).

검색 범위는 패널 ⌘1–⌘5 / 메인 검색 ⌃1–⌃5 = 전체 / 기록 / 업무 / Secret / 리포트(1 전체 · 2 기록 · 3 업무 · 4 Secret · 5 리포트)이다. 범위 탭의 단축키 키캡은 메인 검색 Control·패널 Command를 누르는 동안에만 표시된다. 빠른 입력의 ⌘1–⌘3 = 메모 / 업무 / Secret은 별도 동선이다. `search-roundtrip.js`와 `capture-search-flow.js`는 현재 숫자로 Secret 범위를 고르는 동작 없이 일반 메모 검색·원문 왕복만 검사한다.

`keyboard-ux`는 `scripts/maclab/keyboard-flow.js --fixture many --entry global`, 같은 helper의 `--action capture --entry command`, `keyboard-safety.js --fixture many`를 순서대로 실행한다. 이어서 해당 가짜 프로세스만 종료하고 새로운 `empty` fixture에서 `keyboard-empty.js --fixture empty`를 실행한다. 전역 진입은 TextEdit의 실제 전면 상태를 확인한 뒤 ⌃⌥Space/⌃⌥D를 누른다. 필요하면 `--action capture|main|search`, `--entry command|global`로 동선을 나눠 실행한다. AX는 상태 확인에만 사용하고 조작은 실제 키 이벤트로 수행한다. 검색 테스트는 고정된 가짜 메모 하나를 수정하므로 반드시 새로운 `many` fixture에서 시작한다. 실제 실행 결과는 run별로 확인하며 스크립트 구문 검사만으로 통과했다고 판단하지 않는다.

`keyboard-safety.js`는 `--action checklist|memo|secret`로 분리할 수 있다. 체크리스트의 Space·좌우 커서 입력, 업무·메모 CmdW 확인·Esc 계속 편집·CmdD 버리기 후 원문 보존, 다른 창에서 편집 중 화면 전환 차단, Secret의 순방향·역방향 Tab과 빈 행 추가·삭제를 검사한다. Secret 값은 읽지 않고 저장 버튼은 포커스만 확인한다. SwiftUI의 목록 AX 프록시가 서로 다르면 같은 창의 유일한 AXScrollArea 역할·라벨·식별자로 포커스를 대조하고 JSON에 보정 사용을 기록한다.

JXA는 **파일 경로로 실행한다**. 특히 `capture-search-flow.js`는 16KB를 넘으므로 실행 도구에 전체 내용을 `osascript -e`로 전달하지 않는다. Maclab `exec`에는 아래 명령을 각각 argv 배열로 전달한다.

```sh
# 같은 fixture 프로세스에서 capture 다음 search를 실행한다.
osascript -l JavaScript scripts/maclab/capture-search-flow.js --action capture
osascript -l JavaScript scripts/maclab/capture-search-flow.js --action search

# 검색 핫키와 별개로 ⌘F 진입 이후 동선만 검증할 때 명시적으로 선택한다.
osascript -l JavaScript scripts/maclab/capture-search-flow.js --action search --search-open command-f

# native AX로 many fixture의 '메모' 결과에서 Down 12회·원문 왕복을 검사한다.
osascript -l JavaScript scripts/maclab/search-roundtrip.js --fixture many

# 기본 Memo·기본 창 크기이며 입력창이 닫힌 상태에서 실행한다.
osascript -l JavaScript scripts/maclab/capture-shortcut.js

# 각 동선은 열린 입력창/시트가 없는 새 many fixture에서 시작한다.
osascript -l JavaScript scripts/maclab/task-flow.js
osascript -l JavaScript scripts/maclab/report-flow.js --fixture many run
osascript -l JavaScript scripts/maclab/secret-flow.js --fixture many

# 크기/탐색만 수행하는 AX 점검 예시
osascript -l JavaScript scripts/maclab/verify-ui.js --phase after --fixture many resize 960 640 2
```

검색 helper는 가짜 Memo를 방향키·Return으로 열고 Esc로 돌아와 검색어·선택·노출된 스크롤 위치를 비교한다. `command-f` 모드는 `entryMethod`로 구분되며 전역 검색 핫키 성공을 뜻하지 않는다. ⌘N helper는 660×500 입력창, 본문 포커스, 추가 주 창이 생기지 않았는지를 확인하고 스크린샷을 위해 입력창을 열어 둔다. 다음 동선 전에 Esc로 닫는다.

`search-roundtrip.js`는 System Events의 결과 탐색 문제를 피하도록 native AX로 검색어·선택·원문 시트를 검사한다. 실제 Mac에서 동일한 native AX 왕복 동작은 확인했지만, 저장된 이 파일 전체의 재실행은 아직 미검증이다. 검색어와 선택 보존만 판정하며 수치 스크롤 위치 보존을 주장하지 않는다. 기존 검색어가 비어 있거나 가짜 검색어 `메모`일 때만 입력을 진행한다.

Task는 가짜 진행 기록 추가, 보고서는 편집·저장·계획 확인·복사, Secret은 검색·복사·부분 편집을 검사한다. 자동 spec에 포함된 동선과 수동으로 실행한 helper 결과를 따로 기록한다. 단계별 실행 옵션은 각 파일 상단에 있다.

## 결과 해석과 한계

- 성공 출력은 JSON의 불리언, 단계명, 창 크기·좌표 등이다. 원문, Secret 값, 클립보드 내용을 출력하지 않는다. `null`인 측정값은 검증 불가능을 뜻하며 통과로 세지 않는다.
- 실패하면 비정상 종료와 내용이 제거된 오류 또는 JSON이 반환된다. `stage`, 실패한 assertion, 포커스·창 존재 여부를 먼저 보고 같은 시점의 스크린샷을 확인한다. 타임아웃은 UI 결함, 권한, 포커스, 잘못된 실행 상태를 추가로 구분해야 한다.
- `verify-ui.js`는 스크롤 내부 잘림·겹침·실제 조작 가능성을 모두 검사하지 않는다. 실제 화면에서 긴 한국어, 다중 프로젝트, 여러 줄 Memo, 많은 Secret key와 접근 가능한 버튼을 확인한다.
- 고유 검색어 하나로는 많은 결과에서의 0이 아닌 스크롤 위치 보존을 충분히 검증할 수 없다. 한글 IME 조합, 실행 재시작 후 초안 보존, Undo 및 모든 화면×창 크기×데이터 수 조합은 별도 확인이 필요하다.
- `empty`·`few`·`many` 실행 결과와 화면 전후 비교를 각각 남긴다. 구문 검사, 빌드, 창 존재 assertion만 통과한 항목을 실제 전체 동선 통과로 보고하지 않는다.

`keyboard-safety.js`는 업무 버튼의 Return/Space 활성화, 도움말 반복 닫기 후 복귀와 Secret 빈 행 삭제 후 동일 프로세스 생존도 검사합니다. `keyboard-empty.js`는 휴지통의 콘텐츠 AX 포커스를 확인한 뒤 실제 Space 활성화로 가짜 잠금 해제까지 통과해야 성공합니다.

## 회의록과 로컬 한국어 전사

`run-meeting-stt-check.sh`는 로컬 Yuna 음성으로 가짜 한국어 문장을 파일로 합성한 뒤 실제 `MeetingSpeechTranscriber`를 macOS 26 대상으로 컴파일합니다. 네트워크를 차단한 테스트 프로세스에서 한국어 전사, 외부 URL 거부, 취소 후 상태 정리·원본 유지가 통과해야 성공합니다. 실제 마이크·계정·회사 자료를 사용하지 않습니다. 설치된 음성이나 한국어 모델이 없으면 다운로드 없이 `SKIP`과 종료 코드 77을 반환합니다.

```sh
scripts/maclab/run-meeting-stt-check.sh
scripts/maclab/run-meeting-fake-audio-check.sh
scripts/maclab/run-meeting-recording-recovery-check.sh
scripts/maclab/run-meeting-termination-check.sh
osascript -l JavaScript scripts/maclab/meeting-ui-check.js --fixture many
```

`run-meeting-fake-audio-check.sh`는 합성/픽스처 음성으로 녹음 이후 전사 → 저장 → 재열기와 오류 안내·복구를 headless로 검사하고 항목별 `passed`/`failed`/`not_run` JSON을 남깁니다. 실제 마이크·설치 모델 정확도·화면 표시는 `remainingManualChecks`로 남기며, `test-meeting-fake-audio-check.sh`가 문법과 경로·JSON 구분을 검증합니다.

UI helper는 잠금 해제된 Mac에서 `dev.worklog.UIReview` 번들과 실제 `--ui-test-fixture many` 실행 인자를 모두 검사합니다. 회의록 키보드 이동, 가짜 회의 생성·키보드 편집·⌘S 저장, 화면 이동 후 편집 보존, 삭제·복구를 확인합니다. 마이크·모델 다운로드·로그인·AI 요약 버튼은 누르지 않습니다. 잠긴 화면에서는 `MAC_SCREEN_LOCKED`로 중단하며 기능 검증 통과로 세지 않습니다. 실제 실행 결과와 한글 IME·실제 마이크·기업 계정 검증 여부는 별도로 기록해야 합니다.

## 설정과 종료 업무 확인 (2026-10-13)

현재 helper는 `settings-task-review.js --action settings|tasks|capture`로 실행한다. 세 action은 각각 실행하며, 마지막 capture는 패널을 열어 둔다. 가짜 `many` 실행 인자를 검사한 뒤 설정 검색·모델 선택기와 종료 업무 접힘·검색, 취소 업무의 입력 후보 제외를 확인한다. 설정 저장·계정 확인·AI 호출·Secret 열기는 하지 않는다. Maclab 대화형 exec의 작업 디렉터리는 prepare 단계와 다를 수 있으므로, 빌드 출력의 `BUILT_APP` 상위 디렉터리를 기준으로 helper 절대 경로를 전달한다. 원격 실제 실행 결과는 `docs/ui-refresh.md`에 기록한다.

## macOS 26 표준 목록 (2026-10-15)

`keyboard-flow.js`는 네이티브 `List`의 AXOutline/AXTable/AXList/AXScrollArea 역할과 입력 유형 segmented Picker의 명시적 AX 선택값을 허용한다. 역할 변경만으로 성공을 추정하지 않고 동일 레이블·창·실제 포커스 조상 관계를 검사한다. `--action main`은 사이드바에서 업무↔프로젝트 방향키 이동을 3회 반복하여 새 화면이 포커스를 빼앗지 않는지도 확인한다. 실제 실행·helper 해시·미검증 범위는 `docs/ui-refresh.md`에 기록한다.
