# 릴리즈와 앱 자동 업데이트

## 버전

- 저장소 루트 `VERSION`이 유일한 버전 원본이다. 현재 개발·개선 릴리즈는 `0.x.x`를 사용한다.
- 기능 추가·UX 개편은 minor, 수정은 patch를 올린다. major(`v1`, `v2`)는 제품 세대를 교체하기로 명시적으로 결정했을 때만 올린다.
- 릴리즈 태그는 `v` + `VERSION`이다. 형식이나 값이 다르면 빌드 전에 실패한다.
- 앱의 `CFBundleShortVersionString`과 `CFBundleVersion` 모두 `VERSION`이다. Sparkle은 후자를 비교한다. 워크플로마다 독립적인 `run_number`는 업데이트 순서에 쓰지 않는다.
- 잘못 발행된 `1.x.x` 릴리즈·태그는 이번 사용자 요청에 한해 회수하고 `0.2.0`으로 이어간다. 그 외 이미 공개된 태그를 덮어쓰거나 재사용하지 않는 원칙은 유지한다.

## 자동 업데이트

[공식 Sparkle 2](https://sparkle-project.org/documentation/)의 `SPUStandardUpdaterController`를 사용한다. 의존성은 `2.10.0`에 고정하고 macOS에서만 resolve한다. Linux Core 빌드·테스트에는 Sparkle 의존성이 없다.

- WorkLog 메뉴, 메뉴 막대 상주 메뉴, 설정에서 **업데이트 확인…**을 실행할 수 있다.
- 기본적으로 하루에 한 번 새 버전을 확인한다. 설정에서 자동 확인·다운로드를 바꾸면 즉시 적용된다. 다운로드 후 설치·재시작은 Sparkle UI에서 선택한다.
- 공개 feed는 `https://github.com/RunaticMoon/worktrail/releases/latest/download/appcast.xml`이다. draft 공개 전에는 기존 latest feed가 유지된다.
- DMG와 feed 모두 전용 Ed25519 키로 서명한다. 앱에 포함된 공개키로 서명을 확인하고 **검증 후에만** DMG를 연다(`SURequireSignedFeed`, `SUVerifyUpdateBeforeExtraction`).
- 회사 기록·Secret·AI 입력은 업데이터에 전달하지 않는다. Sparkle 시스템 프로필 전송도 켜지 않는다.
- 업데이터가 없던 기존 `1.x.x`/`0.1.0` 앱은 `0.2.0`을 한 번 직접 설치해야 한다.

Apple Developer ID/공증과 Sparkle의 Ed25519 업데이트 서명은 별개이며 둘 다 사용한다([Sparkle 공식 보안 지침](https://sparkle-project.org/documentation/#3-segue-for-security-concerns)). Developer ID 전환과 Ed25519 키 교체를 같은 릴리즈에서 함께 하면 기존 앱이 업데이트를 거부할 수 있으므로, 한 번에 하나만 바꾼다.

## Developer ID 서명과 공증

릴리즈 앱과 DMG는 Apple Developer 팀 `976KFG2B34`의 **Developer ID Application** 인증서로 서명하고 Apple 공증을 받는다. 서명 순서는 Sparkle의 `Installer.xpc`·`Downloader.xpc`·`Autoupdate`·`Updater.app`·`Sparkle.framework`, 마지막이 앱이다([Sparkle 수동 서명 안내](https://sparkle-project.org/documentation/sandboxing/#code-signing)). 모두 Hardened Runtime과 보안 타임스탬프를 쓴다. 앱 entitlement는 회의 녹음용 마이크(`com.apple.security.device.audio-input`) 하나이며 `distribution/WorkLog.entitlements`에 있다. Sparkle도 같은 팀으로 서명하므로 라이브러리 검증 예외는 넣지 않는다.

designated requirement(DR)는 bundle ID + Apple Developer ID 체인 + 팀 ID다([Apple TN3127](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements)). 특정 인증서에 묶이지 않으므로 같은 팀에서 인증서를 갱신해도 Keychain의 **항상 허용**이 유지된다. 0.18.0 이하의 자체서명 버전에서 처음 업데이트할 때는 서명자가 바뀌므로 Keychain 승인과 마이크·화면 녹음 권한을 한 번 더 요청할 수 있다. 기존 vault 키·service/account·암호문·ACL은 수정하거나 삭제하지 않는다.

### 최초 등록

1. Apple Developer **계정 소유자**가 [인증서 추가](https://developer.apple.com/account/resources/certificates/add)에서 **Developer ID Application**(G2 Sub-CA)을 고르고 CSR을 올려 `.cer`를 받는다. App Store Connect API 키로는 발급할 수 없다(403).
2. 중간 인증서 [`DeveloperIDG2CA.cer`](https://www.apple.com/certificateauthority/DeveloperIDG2CA.cer)를 받는다.
3. 인증된 `gh` CLI와 OpenSSL 3 이상이 있는 환경에서 등록한다. 팀·인증서 종류·개인키 일치·발급자·만료를 확인한 뒤에만 secret **`WORKLOG_DEVELOPER_ID_P12`**를 만든다. 갱신할 때는 `--renew`를 붙인다.

```sh
python3 distribution/provision-code-signing-key.py \
  --key developer-id.key --certificate developer-id.cer --intermediate DeveloperIDG2CA.cer
```

4. 공증용 App Store Connect **팀 API 키**(역할은 Developer면 충분)를 등록한다: `WORKLOG_NOTARY_KEY_P8`(.p8 파일 내용), `WORKLOG_NOTARY_KEY_ID`, `WORKLOG_NOTARY_ISSUER_ID`.

```sh
gh secret set WORKLOG_NOTARY_KEY_P8 --repo RunaticMoon/worktrail < AuthKey_XXXXXXXXXX.p8
gh secret set WORKLOG_NOTARY_KEY_ID --repo RunaticMoon/worktrail
gh secret set WORKLOG_NOTARY_ISSUER_ID --repo RunaticMoon/worktrail
```

개인키·`.p8`은 저장소·로그·artifact에 두지 않는다. PKCS#12 암호는 macOS/OpenSSL의 빈 암호 호환성 문제를 피하기 위한 공개 고정 문자열이므로 비밀성은 GitHub Secret 암호화가 보호한다. 개인키 원본은 안전한 곳에 따로 보관한다. 인증서는 함부로 폐기하지 않는다. 폐기하면 이미 설치된 앱의 실행까지 막힐 수 있다.

### 서명과 공증의 동작

서명 step은 PKCS#12의 팀·종류를 먼저 대조한 뒤 전용 임시 keychain으로만 가져온다. [Apple DTS 설명](https://developer.apple.com/forums/thread/728073)에 따라 `--keychain`만으로는 인증서를 찾을 수 없으므로, 서명 중에만 사용자 keychain 검색 목록 끝에 임시 keychain을 추가한다. 기존 keychain은 계속 보이므로 다른 앱에 영향이 없고, 성공/실패 후 추가한 항목만 빼고 임시 keychain·파일을 삭제한다. 일회용 GitHub 러너에서는 임시 keychain만 검색한다. 인증서 신뢰 설정은 바꾸지 않는다.

순서는 앱 서명 → DMG 생성 → DMG 서명 → 공증·티켓 첨부(staple) → 검증 → manifest → Ed25519 서명이다. 티켓 첨부는 DMG 바이트를 바꾸므로 뒤의 두 단계보다 먼저 해야 한다. 공증이 거절되면 Apple이 알려준 파일과 이유를 로그에 남기고 실패한다. Apple 처리가 60분을 넘으면 거절과 구분해 제출 ID를 남기고 실패한다. 새 팀의 첫 공증이나 Apple 장애 때는 몇 시간에서 며칠까지 걸릴 수 있으므로, [Apple 시스템 상태](https://developer.apple.com/system-status/)와 `xcrun notarytool info <제출 ID>`를 확인하고 처리가 끝난 뒤 다시 실행한다. 반복 제출로 빨라지지 않는다. secret 누락·다른 팀·ad-hoc 서명·공증 누락은 모두 실패하며 약한 서명으로 대체하지 않는다.

예전 자체서명 secret `WORKLOG_CODESIGN_P12`는 더 이상 쓰지 않는다.

## 전용 업데이트 키 최초 등록

한 번만 실행한다. 인증되어 있는 `gh` CLI와 Ed25519를 지원하는 OpenSSL이 필요하다.

```sh
python3 distribution/provision-update-key.py
```

이 명령은 **새 업데이트 전용 키**만 생성한다. 기존 Keychain·회사 자격증명·Codex 토큰을 읽지 않는다. 비밀키는 메모리와 `gh` 표준입력으로만 전달해 `RunaticMoon/worktrail` 저장소 Actions secret **`WORKLOG_SPARKLE_PRIVATE_KEY`**에 등록한다. 디스크에는 공개키 `distribution/sparkle-public-key.txt`만 저장하며 이 파일은 커밋한다. 기존 공개키 또는 같은 이름의 secret이 있으면 덮어쓰지 않는다.

Sparkle 2.10의 현재 키 포맷은 `base64(32-byte seed)`다([공식 소스](https://github.com/sparkle-project/Sparkle/blob/2.10.0/common_cli/Secret.swift)). 비밀키를 인자·로그·소스·artifact에 넣지 않는다. SwiftPM 도구 resolve는 비밀키 없는 별도 step에서 수행한다. 서명 step은 CryptoKit으로 seed에서 공개키를 재계산해 커밋된 공개키와 비교하고 `sign_update --ed-key-file -`의 표준입력으로만 키를 보내며 Keychain fallback을 허용하지 않는다. 전용 secret을 삭제하면 같은 키를 복구할 수 없으므로 보존해야 한다. 키를 잃으면 기존 앱의 자동 업데이트가 끊길 수 있다.

## 새 버전 릴리즈 절차

릴리즈는 키가 있는 Mac에서 만든다. GitHub macOS 러너는 배정되지 않아 취소되는 일이 잦아 평소에는 쓰지 않는다.

1. `VERSION`을 올리는 PR을 main에 머지한다. 머지 전에 `scripts/check-macos.sh`를 통과해야 한다.
2. Mac에서 실행한다.

```sh
scripts/release.sh           # verify: 서명·공증한 DMG를 만들고 검증만 한다
scripts/release.sh publish   # 위 + 공개 Release로 게시
```

| 모드 | 결과 |
|---|---|
| `verify` (기본) | 전체 검사·빌드·Developer ID 서명·공증·검증 후 `.build/local-release/<태그>-<커밋>/`에 보관. GitHub에 올리지 않음 |
| `draft` | 위 + 전용 키로 DMG·appcast 서명, 비공개 초안 Release 생성, 업로드·재다운로드 바이트 비교 |
| `publish` | 위 + 초안을 공개 Release/latest로 전환. 설치된 앱의 새 feed가 됨 |

스크립트는 작업 폴더의 파일을 쓰지 않는다. GitHub `main`의 정확한 커밋을 새 폴더에 꺼내 그 안의 스크립트로 처음부터 빌드하므로, 미커밋 변경이나 이전 빌드 결과가 섞이지 않는다. 전체 검사가 끝난 뒤에만 키 파일을 읽는다.

### 키 파일

`~/.appstoreconnect/worktrail-developer-id/`(다른 위치는 `WORKLOG_RELEASE_CREDENTIALS`)에 있다. 소유자만 읽을 수 있는 권한(0600)이 아니면 실패한다. **이 폴더와 `.p8`은 안전한 곳에 백업한다.** GitHub secret의 값은 다시 볼 수 없다.

| 파일 | 용도 |
|---|---|
| `developer-id.key`, `developer-id.cer`, `DeveloperIDG2CA.cer` | 앱·DMG 서명 |
| `notary.json` | 공증 API 키의 경로(`key`)와 `key_id`, `issuer_id` |
| `sparkle-update.key` | 업데이트 DMG·appcast의 Ed25519 서명. 잃으면 기존 앱의 자동 업데이트가 끊길 수 있음 |

### 예비: GitHub Actions 릴리즈

Mac을 쓸 수 없을 때를 위해 수동 `macos-release.yml`과 GitHub secret을 유지한다. 인증서나 키를 갱신하면 secret도 함께 갱신한다.

```sh
gh workflow run macos-release.yml --ref main \
  -f commit=<main의 40자 SHA> -f tag=v<VERSION> -f publish=artifact-only
# publish는 artifact-only / draft / publish 중 선택
```

빌드·테스트·의존성 다운로드에는 쓰기 권한·서명키가 없다. 서명 step만 Developer ID secret을, 공증 step만 공증 키를 받는다. publish job의 업데이트 서명 step만 Sparkle secret을 받으며, `GITHUB_TOKEN`은 실제 Release 게시 step에만 주입된다.

산출물은 `WorkLog-<VERSION>-arm64.dmg`, DMG SHA-256을 담는 `release-manifest.json`, 서명된 `appcast.xml`이다. feed의 버전·다운로드 원본·파일명·크기를 검증하고 DMG/feed 서명을 공식 Sparkle 도구로 다시 검증한다. 업로드 후 세 파일을 다시 받아 로컬 바이트와 비교한 뒤 공개한다. 같은 태그의 tag/Release(초안 포함)가 있으면 덮어쓰지 않고 실패한다.

## 빌드 검증

`scripts/check-macos.sh`와 릴리즈는 다음을 확인한다. PR의 GitHub CI(`checks.yml`)는 Linux에서 Core 테스트와 배포 도구 테스트만 실행한다.

1. `swift build --build-tests`, `swift test`
2. 아이콘을 `.icns`로 만들고 Sparkle framework를 symlink·실행권한·helper 서명 그대로 앱에 포함
3. DMG 안 앱 이름·버전·최소 macOS 26.0·bundle ID·arm64 실행 파일·아이콘·Sparkle 공개키/feed 설정 검사
4. `codesign --verify --deep --strict`, 실행 파일의 framework 링크·런타임 검색 경로 검사. 릴리즈는 팀 서명·DR·Hardened Runtime·entitlement를 패키징 전과 마운트된 DMG에서 각각 검사하고, 앱·DMG의 공증과 DMG에 첨부된 티켓도 검사
5. 마운트된 앱의 `--updater-smoke-test` 실행: 실제 dyld framework 로딩과 updater 생성 확인. 앱 `AppController`를 만들기 전에 종료하므로 저장소·Keychain·AI·업데이트 네트워크에 접근하지 않음
6. DMG manifest·SHA-256 확인

`--skip-build`는 기존 앱 버전이 `VERSION`과 다르면 실패한다. 공개키가 없는 개발용 `.app`은 자동 업데이트를 비활성화하며 릴리즈 workflow는 공개키 누락 시 실패한다.

## 서명과 설치

- 릴리즈 앱은 **Developer ID**로 서명하고 Apple 공증을 받는다. 첫 실행 때 macOS가 인터넷에서 받은 앱인지 묻는 일반 확인만 나와야 한다. 0.18.0 이하 버전은 공증이 없어 시스템 설정 › 개인정보 보호 및 보안에서 직접 허용해야 했다.
- `build-macos-app.sh`와 `check-macos.sh`는 ad-hoc 서명으로 조립하며 개인키를 읽지 않는다. 이 산출물을 릴리즈 대신 설치하면 Keychain 재승인이 필요할 수 있다.
- Apple Silicon(arm64), macOS 26.0 이상 전용이다. Package.swift·번들 `LSMinimumSystemVersion`·Sparkle `minimumSystemVersion`을 모두 26.0으로 유지한다. 이전 macOS에는 이 업데이트를 제공하지 않는다.
- 검사의 smoke는 framework 로딩까지 검증한다. 사용자 Mac에서의 첫 설치 승인과 실제 다운로드 → 교체 → 재시작 전체 흐름은 별도 수동 검증 대상이다.

## 로컬 확인

```sh
scripts/check-macos.sh                                  # 전체 macOS 검사(M1 Max에서 약 6분)
python3 -m unittest discover -s distribution/tests -v   # 배포 도구만
```

같은 release 디렉터리에 이전 버전 DMG가 있으면 manifest 검사가 실패한다. 빌드·DMG·Sparkle 런타임 검증은 macOS에서 실행한다.

서명 회귀 테스트는 Linux에서 P12 생성·검증·공증 절차와 실패 시 차단을, `scripts/check-macos.sh`에서는 새 가짜 인증서·임시 keychain으로 같은 팀의 갱신된 인증서로 서명한 앱의 DR 호환성과 가짜 항목의 재승인 없는 읽기·다른 팀 거부를 확인한다. 패키징한 앱의 임시 복사본에도 가짜 인증서와 Hardened Runtime으로 서명해 Sparkle 로더 smoke를 실행한다. 가짜 인증서에는 팀 ID가 없으므로 이 복사본에만 라이브러리 검증 예외를 준다. 실제 Developer ID 서명과 공증은 `scripts/release.sh`(verify)로 확인한다. macOS 테스트에는 Homebrew OpenSSL 3 이상을 PATH 앞에 둔다. 이 테스트는 실제 사용자의 Keychain 경고나 기존 항목의 최초 재승인을 자동으로 검증하지 않는다.

2026-10-19 검증: [macOS CI 39239121884](https://github.com/RunaticMoon/worktrail/actions/runs/39239121884)에서 앱 전체 빌드, Core 테스트 826개, 배포 도구 테스트, 가짜 Keychain 업데이트 연속성·다른 서명자 거부, DMG 패키징과 자체서명 앱의 Sparkle 로더 실행을 통과했다. 실제 사용자 항목의 최초 재승인과 Sparkle의 전체 업데이트 설치는 별도 확인 대상이다.

### 업데이트 후 시작 시 Keychain 창 방지

2026-10-28 재조사에서 공개 v0.15.0 DMG를 읽기 전용으로 마운트하여 `code_signing.py verify`를 통과했다(앱 실행 없음). 공개 앱 DR은 `identifier "dev.worklog.WorkLog" and certificate leaf = H"bc82901fe15589e2a0f095c2b84dc6915680ccc8"`로 고정돼 있었다. 원본 체크아웃 `.build/app/WorkLog.app`의 v0.13.0은 개발용 ad-hoc 서명(`cdhash`)이었다. 두 산출물을 혼동하면 안 된다. 사용자 설치본은 기본 설치 경로에서 발견하지 못했으므로 실제 경고가 이전 ad-hoc 항목의 ACL 때문인지, 잠긴 login Keychain 때문인지는 미확인이다.

앱을 여는 과정에서 `SecretVault.init`이 곧바로 키를 조회·생성하던 경로를 제거했다. 앱 시작, 백업 생성, 잠금 상태 제목 검색은 Keychain에 접근하지 않는다. 기존 키 버전을 보존하고 사용자가 Secret 잠금 해제를 요청할 때만 조회하며, 일시적인 접근 거절은 다음 명시적 요청에서 재시도한다. 키가 실제로 없으면 새 키로 덮어쓰지 않는다. 기존 기기 인증과 암호화는 유지한다.

자동 활동 수집과 예약 AI 요청은 Keychain 인증창 없이 읽기를 시도한다. 승인이 필요하면 실패 상태를 남기고 해당 작업을 중단한다. 앱 시작 시 연결 확인, 설정의 연결 상태 확인·모델 조회, 지금 가져오기, 키 저장/삭제는 승인 UI를 허용한다. 시작 확인은 켜진 서비스 토큰과 API 키를 한 번 읽고 실행 중 메모리에만 보관하므로, 같은 실행 안의 자동 작업은 창 없이 그 값을 사용한다. 저장·삭제는 보관 값을 함께 갱신하고, 앱 밖에서 바꾼 Keychain 값은 다음 실행부터 반영된다. 정상 서명의 기존 승인 항목은 그대로 읽으며, 이전 ACL을 우회하거나 모든 앱에 접근 권한을 주지 않는다.

macOS 파일 기반 Keychain은 `kSecUseNoAuthenticationUI` 같은 Data Protection 전용 쿼리 플래그만으로 UI를 차단할 수 없다(macOS SDK `SecItem.h` 명시). [Apple의 UI 제어 문서](https://developer.apple.com/documentation/security/seckeychainsetuserinteractionallowed(_:))에 따라 비대화형 조회 동안 `SecKeychainSetUserInteractionAllowed(false)`를 적용하고 원래 상태를 복원한다. 앱의 모든 파일 Keychain 연산은 같은 동기 잠금을 거치므로 자동 조회가 명시적 승인 요청의 정책을 바꾸지 않는다. [Apple 동시성 지침](https://developer.apple.com/documentation/security/working-with-concurrency)도 macOS Security API 호출의 직렬화를 안내한다. 검색 목록, 인증서 신뢰, Keychain 잠금 설정, 기존 항목·ACL은 변경하지 않는다.

가짜 저장소 회귀 테스트는 첫 실행/업데이트 재실행의 Keychain 무접근, 시작 백업, 명시적 재시도, 키 누락 시 암호문 보존을 검증한다. 가짜 UI 정책 테스트는 성공·실패 후 복원, 중첩/동시 요청, 정책 변경 실패 시 조회 차단을 검증한다. 실제 사용자 Keychain·토큰·회사 데이터는 검증에 사용하지 않는다. 이전 승인 기록이 없는 항목의 최초 승인과 실제 설치본 업데이트 후 동작은 사용자 환경에서 추가 확인해야 한다.
