import Foundation
import XCTest
@testable import WorkLogCore

/// BackupManifest·RecoveryMessage·DiagnosticEvent·CloseLifetimeWatch 경계 검증.
/// 기존 BackupServiceTests·SecretSettingsUXTests·DiagnosticLogStoreTests·CloseLifetimeWatchTests와
/// 겹치지 않는 입력·경계·복구 안내·프라이버시 제약만 다룬다.
final class BackupAndRecoveryEdgeTests: XCTestCase {
    private var tempRoots: [URL] = []

    override func tearDown() {
        for root in tempRoots { try? FileManager.default.removeItem(at: root) }
        tempRoots = []
        super.tearDown()
    }

    private let kst = WorkCalendar(timeZone: TimeZone(identifier: "Asia/Seoul")!)
    private let utc = WorkCalendar(timeZone: TimeZone(identifier: "UTC")!)

    private var fixedInstant: Date {
        // 2026-10-04T15:00:00Z = 2026-10-05 00:00 KST (하루 경계).
        kst.startOfDay(WorkDate(year: 2026, month: 10, day: 5))
    }

    private func makeManifest(files: [BackupFileEntry]? = nil) -> BackupManifest {
        BackupManifest(
            formatVersion: 1,
            backupId: "backup-edge-1",
            appDirectoryName: "WorkLog",
            createdAt: fixedInstant,
            reason: .preRestore,
            workSchemaVersion: 1,
            vaultSchemaVersion: 1,
            vaultKeyVersion: "key-version-7",
            files: files ?? [
                BackupFileEntry(name: "work.sqlite", sha256: String(repeating: "a", count: 64), size: 4_096),
                BackupFileEntry(name: "settings.json", sha256: String(repeating: "b", count: 64), size: 0)
            ])
    }

    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("backup-edge-" + UUIDGenerator().make())
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        tempRoots.append(url)
        return url
    }

    private func writeManifest(_ manifest: BackupManifest, in directory: URL) throws {
        try StableJSON.encode(manifest)
            .write(to: directory.appendingPathComponent(BackupService.manifestFileName), options: .atomic)
    }

    // MARK: - BackupManifest

    func testManifestRoundTripPreservesFieldsAndKSTDayBoundary() throws {
        let original = makeManifest()
        let data = try StableJSON.encode(original)
        let decoded = try StableJSON.decode(BackupManifest.self, from: data)

        XCTAssertEqual(decoded, original)
        XCTAssertEqual(decoded.formatVersion, 1)
        XCTAssertEqual(decoded.reason, .preRestore)
        XCTAssertEqual(decoded.vaultKeyVersion, "key-version-7")
        XCTAssertEqual(decoded.files.map(\.name), ["work.sqlite", "settings.json"])
        XCTAssertEqual(decoded.files.map(\.size), [4_096, 0])
        XCTAssertEqual(decoded.files[0].sha256.utf8.count, 64)
        XCTAssertEqual(decoded.note, BackupManifest.standardNote)

        // 같은 순간이 UTC로는 10월 4일, KST로는 10월 5일 경계에 놓인다.
        XCTAssertEqual(decoded.createdAt, fixedInstant)
        XCTAssertEqual(kst.workDate(of: decoded.createdAt), WorkDate(year: 2026, month: 10, day: 5))
        XCTAssertEqual(utc.workDate(of: decoded.createdAt), WorkDate(year: 2026, month: 10, day: 4))

        // 키 식별자가 없으면 선택 필드는 nil로 왕복하고 키 이름은 생략된다.
        var withoutKey = original
        withoutKey.vaultKeyVersion = nil
        let withoutKeyData = try StableJSON.encode(withoutKey)
        let decodedWithoutKey = try StableJSON.decode(BackupManifest.self, from: withoutKeyData)
        XCTAssertNil(decodedWithoutKey.vaultKeyVersion)
        XCTAssertEqual(decodedWithoutKey, withoutKey)
        let json = try XCTUnwrap(String(data: withoutKeyData, encoding: .utf8))
        XCTAssertFalse(json.contains("vaultKeyVersion"))
        XCTAssertFalse(json.contains("PRIVATE KEY"), "manifest에는 키 값이 들어가지 않는다")
    }

    func testManifestRejectsEachMissingRequiredFieldButAcceptsMissingOptionalKeyVersion() throws {
        let data = try StableJSON.encode(makeManifest())
        let base = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        let requiredKeys = ["formatVersion", "backupId", "appDirectoryName", "createdAt",
                            "reason", "workSchemaVersion", "vaultSchemaVersion", "files", "note"]
        for key in requiredKeys {
            var object = base
            object.removeValue(forKey: key)
            let mutated = try JSONSerialization.data(withJSONObject: object)
            XCTAssertThrowsError(try StableJSON.decode(BackupManifest.self, from: mutated),
                                 "필수 필드 \(key) 누락은 거부해야 한다")
        }

        var withoutOptional = base
        withoutOptional.removeValue(forKey: "vaultKeyVersion")
        let optionalData = try JSONSerialization.data(withJSONObject: withoutOptional)
        XCTAssertNil(try StableJSON.decode(BackupManifest.self, from: optionalData).vaultKeyVersion)

        var unknownReason = base
        unknownReason["reason"] = "scheduled"
        XCTAssertThrowsError(try StableJSON.decode(BackupManifest.self,
                                                   from: try JSONSerialization.data(withJSONObject: unknownReason)))

        var extraKey = base
        extraKey["unknownField"] = "ignored"
        XCTAssertEqual(try StableJSON.decode(BackupManifest.self,
                                             from: try JSONSerialization.data(withJSONObject: extraKey)),
                       makeManifest())
    }

    func testVerifyRejectsUnsupportedManifestVersionAndMissingManifest() throws {
        let directory = try makeTempDirectory()
        XCTAssertThrowsError(try BackupService.verifyBackup(at: directory)) { error in
            XCTAssertEqual(error as? BackupFailure, .manifestMissing)
        }

        for version in [0, 2, -1] {
            var manifest = makeManifest(files: [])
            manifest.formatVersion = version
            try writeManifest(manifest, in: directory)
            XCTAssertThrowsError(try BackupService.verifyBackup(at: directory)) { error in
                guard case .manifestInvalid(let message) = error as? BackupFailure else {
                    return XCTFail("버전 불일치는 manifestInvalid여야 한다: \(error)")
                }
                XCTAssertTrue(message.contains("\(version)"), "안내에 거부된 버전이 포함되어야 한다")
                XCTAssertFalse(message.contains("PRIVATE KEY"))
            }
        }
    }

    func testVerifyChecksEveryListedFileSizeAndChecksumBoundary() throws {
        let directory = try makeTempDirectory()
        // "abc"의 SHA256과 빈 파일의 SHA256(공개 상수).
        let abcSHA = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        let emptySHA = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        try Data("abc".utf8).write(to: directory.appendingPathComponent("settings.json"))
        try Data().write(to: directory.appendingPathComponent("activity.json"))

        let valid = makeManifest(files: [
            BackupFileEntry(name: "settings.json", sha256: abcSHA, size: 3),
            BackupFileEntry(name: "activity.json", sha256: emptySHA, size: 0)
        ])
        try writeManifest(valid, in: directory)
        XCTAssertNoThrow(try BackupService.verifyBackup(at: directory))

        // 목록에 없는 파일이 있어도 검증·복원 대상은 목록으로 제한된다.
        try Data("unlisted".utf8).write(to: directory.appendingPathComponent("other.json"))
        XCTAssertNoThrow(try BackupService.verifyBackup(at: directory))

        // 두 번째 파일의 크기·체크섬 불일치도 거부한다.
        var wrongSecondSize = valid
        wrongSecondSize.files[1].size = 1
        try writeManifest(wrongSecondSize, in: directory)
        XCTAssertThrowsError(try BackupService.verifyBackup(at: directory)) { error in
            XCTAssertEqual(error as? BackupFailure, .hashMismatch(file: "activity.json"))
        }

        var wrongSecondHash = valid
        wrongSecondHash.files[1].sha256 = String(repeating: "0", count: 64)
        try writeManifest(wrongSecondHash, in: directory)
        XCTAssertThrowsError(try BackupService.verifyBackup(at: directory)) { error in
            XCTAssertEqual(error as? BackupFailure, .hashMismatch(file: "activity.json"))
        }

        var missingListedFile = valid
        missingListedFile.files.append(BackupFileEntry(name: "missing.json", sha256: emptySHA, size: 0))
        try writeManifest(missingListedFile, in: directory)
        XCTAssertThrowsError(try BackupService.verifyBackup(at: directory)) { error in
            XCTAssertEqual(error as? BackupFailure, .hashMismatch(file: "missing.json"))
        }
    }

    // MARK: - RecoveryMessage

    func testRecoveryMessagesKeepFailedPreservedRetryOrderForEachError() {
        let presets = [
            RecoveryMessage.captureSaveFailed,
            RecoveryMessage.aiDraftFailed,
            RecoveryMessage.searchFailed
        ]
        for message in presets {
            XCTAssertFalse(message.failed.isEmpty)
            XCTAssertFalse(message.preserved.isEmpty)
            XCTAssertFalse(message.retry.isEmpty)
            XCTAssertEqual(message.text,
                           "\(message.failed) · \(message.preserved) · \(message.retry)")
            XCTAssertEqual(message.text.components(separatedBy: " · ").count, 3)
            // 보존 대상이 실패 대상과 뒤바뀌지 않는다: 문구 순서를 그대로 유지한다.
            XCTAssertLessThan(message.text.range(of: message.failed)!.lowerBound,
                              message.text.range(of: message.preserved)!.lowerBound)
            XCTAssertLessThan(message.text.range(of: message.preserved)!.lowerBound,
                              message.text.range(of: message.retry)!.lowerBound)
        }
        XCTAssertEqual(Set(presets.map(\.text)).count, presets.count, "오류 유형별 안내가 서로 달라야 한다")
        XCTAssertEqual(Set(presets.map(\.retry)).count, 2, "캡처 실패는 저장 재시도, 나머지는 일반 재시도 안내를 쓴다")
        XCTAssertEqual(RecoveryMessage(failed: "실패", preserved: "보존", retry: "재시도").text,
                       "실패 · 보존 · 재시도")
    }

    func testRecoveryMessagesContainNoSensitiveOrCredentialLikeText() {
        let presets = [
            RecoveryMessage.captureSaveFailed,
            RecoveryMessage.aiDraftFailed,
            RecoveryMessage.searchFailed
        ]
        let forbidden = ["sk-", "ghp_", "github_pat_", "glpat-", "xox", "AKIA", "Bearer ",
                         "://", "-----BEGIN", "password", "token", "secret"]
        for message in presets {
            let text = message.text
            XCTAssertEqual(SensitiveText.redacted(text), text, "안내 문구가 인증 정보 모양을 포함하면 안 된다")
            XCTAssertFalse(SensitiveText.containsNewCredential(text, input: ""))
            for marker in forbidden {
                XCTAssertFalse(text.lowercased().contains(marker.lowercased()),
                               "민감 정보 표식 \(marker)가 안내에 있으면 안 된다")
            }
            XCTAssertFalse(text.contains("/"), "파일 경로를 노출하지 않는다")
            XCTAssertFalse(text.contains("@"), "계정 형태의 값을 노출하지 않는다")
        }
    }

    // MARK: - DiagnosticEvent

    private let allCategories: [DiagnosticCategory] = [
        .application, .storage, .keychain, .recording, .transcription, .ai,
        .backup, .settings, .integrations, .update, .diagnostics
    ]
    private let allLevels: [DiagnosticLevel] = [.debug, .info, .warning, .error]

    func testDiagnosticEntryRoundTripPreservesTypedFieldsAndSupportsCategoryLevelFilter() throws {
        var entries: [DiagnosticEntry] = []
        for category in allCategories {
            entries.append(DiagnosticEntry(timestamp: fixedInstant, category: category,
                                           event: .operationFailed, level: .info,
                                           fields: [.reason: .state(.storage)]))
        }
        for level in allLevels {
            entries.append(DiagnosticEntry(timestamp: fixedInstant, category: .backup,
                                           event: .maintenanceCompleted, level: level,
                                           fields: [.attempt: .integer(2), .itemCount: .integer(0)]))
        }
        entries.append(DiagnosticEntry(timestamp: fixedInstant, category: .backup,
                                       event: .operationFailed, level: .error,
                                       fields: [.durationMilliseconds: .decimal(12.5),
                                                .engineRunning: .flag(true),
                                                .osStatus: .integer(-25308),
                                                .reason: .state(.denied)]))
        let data = try StableJSON.encode(entries)
        let decoded = try StableJSON.decode([DiagnosticEntry].self, from: data)

        XCTAssertEqual(decoded.count, entries.count)
        XCTAssertEqual(Set(decoded.map(\.category)), Set(allCategories))
        XCTAssertEqual(decoded.filter { $0.category == .backup }.count, 6)
        XCTAssertEqual(decoded.filter { $0.level == .error }.count, 2)
        XCTAssertEqual(decoded.filter { $0.category == .backup && $0.level == .error }
            .compactMap { $0.fields["reason"] }, [.state(.denied)])
        let typed = try XCTUnwrap(decoded.last)
        XCTAssertEqual(typed.timestamp, fixedInstant)
        XCTAssertEqual(typed.event, .operationFailed)
        XCTAssertEqual(typed.fields["durationMilliseconds"], .decimal(12.5))
        XCTAssertEqual(typed.fields["engineRunning"], .flag(true))
        XCTAssertEqual(typed.fields["osStatus"], .integer(-25308))
        XCTAssertEqual(typed.level, .error)
        let levelEntry = try XCTUnwrap(decoded.first { $0.fields["attempt"] != nil })
        XCTAssertEqual(levelEntry.fields["attempt"], .integer(2))
        XCTAssertEqual(levelEntry.fields["itemCount"], .integer(0))
    }

    func testDiagnosticValueDecodingKeepsTypeBoundariesAndRejectsNonFiniteEncoding() throws {
        XCTAssertEqual(try StableJSON.decode(DiagnosticValue.self, from: "true"), .flag(true))
        XCTAssertEqual(try StableJSON.decode(DiagnosticValue.self, from: "false"), .flag(false))
        XCTAssertEqual(try StableJSON.decode(DiagnosticValue.self, from: "1"), .integer(1))
        XCTAssertEqual(try StableJSON.decode(DiagnosticValue.self, from: "1.5"), .decimal(1.5))
        XCTAssertEqual(try StableJSON.decode(DiagnosticValue.self, from: "\"denied\""), .state(.denied))
        XCTAssertEqual(try StableJSON.decode(DiagnosticValue.self, from: "\"unknown\""), .state(.unknown))
        XCTAssertThrowsError(try StableJSON.decode(DiagnosticValue.self, from: "\"PRIVATE_NOTE\""))
        XCTAssertThrowsError(try StableJSON.decode(DiagnosticValue.self, from: "\"sk-FAKE_SECRET\""))
        XCTAssertThrowsError(try StableJSON.encode(DiagnosticValue.decimal(.infinity)))
        XCTAssertThrowsError(try StableJSON.encode(DiagnosticValue.decimal(.nan)))
    }

    func testDiagnosticEntryDecodingRejectsUnreviewedFieldsAndFreeText() throws {
        let entry = DiagnosticEntry(timestamp: fixedInstant, category: .keychain,
                                    event: .operationFailed, level: .warning,
                                    fields: [.reason: .state(.denied), .osStatus: .integer(-1)])
        let data = try StableJSON.encode(entry)
        let base = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let baseText = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertFalse(baseText.contains("message"))
        XCTAssertFalse(baseText.contains("PRIVATE"))

        // 알 수 없는 필드·자유 문자열·인증 정보 모양의 긴 값은 필드 allowlist에서 거부한다.
        var invalidField = base
        var fields = try XCTUnwrap(base["fields"] as? [String: Any])
        fields["errorMessage"] = "FAKE_PRIVATE_NOTE"
        invalidField["fields"] = fields
        XCTAssertThrowsError(try StableJSON.decode(DiagnosticEntry.self,
                                                   from: try JSONSerialization.data(withJSONObject: invalidField)))

        var freeTextValue = base
        fields = try XCTUnwrap(base["fields"] as? [String: Any])
        fields["reason"] = "FAKE_PRIVATE_NOTE"
        freeTextValue["fields"] = fields
        XCTAssertThrowsError(try StableJSON.decode(DiagnosticEntry.self,
                                                   from: try JSONSerialization.data(withJSONObject: freeTextValue)))

        var longStringValue = base
        fields = try XCTUnwrap(base["fields"] as? [String: Any])
        fields["inputDeviceMatches"] = String(repeating: "A", count: 200)
        longStringValue["fields"] = fields
        XCTAssertThrowsError(try StableJSON.decode(DiagnosticEntry.self,
                                                   from: try JSONSerialization.data(withJSONObject: longStringValue)))

        // 허용되지 않은 카테고리·이벤트·레벨과 필수 필드 누락은 거부한다.
        for (key, value) in [("category", "private"), ("level", "critical"), ("event", "arbitrary")] {
            var mutated = base
            mutated[key] = value
            XCTAssertThrowsError(try StableJSON.decode(DiagnosticEntry.self,
                                                       from: try JSONSerialization.data(withJSONObject: mutated)))
        }
        for key in ["timestamp", "category", "event", "level", "fields"] {
            var mutated = base
            mutated.removeValue(forKey: key)
            XCTAssertThrowsError(try StableJSON.decode(DiagnosticEntry.self,
                                                       from: try JSONSerialization.data(withJSONObject: mutated)))
        }

        // 임의의 최상위 문자열 키는 해석되지 않고 재직렬화 때도 사라진다(민감 텍스트 미보존).
        var extra = base
        extra["message"] = "FAKE_PRIVATE_NOTE"
        let extraData = try JSONSerialization.data(withJSONObject: extra)
        let decoded = try StableJSON.decode(DiagnosticEntry.self, from: extraData)
        XCTAssertEqual(decoded.category, .keychain)
        XCTAssertEqual(decoded.fields["reason"], .state(.denied))
        let reencoded = try XCTUnwrap(String(data: StableJSON.encode(decoded), encoding: .utf8))
        XCTAssertFalse(reencoded.contains("FAKE_PRIVATE_NOTE"))
    }

    func testDiagnosticReportMetadataBoundsVersionStringAndRejectsUnsafeText() {
        let version32 = String(repeating: "1", count: 32)
        let version33 = String(repeating: "1", count: 33)
        let valid = DiagnosticReportMetadata(
            appVersion: "1.2.3", appBuild: "123",
            operatingSystemVersion: OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 1))
        XCTAssertEqual(valid.appVersion, "1.2.3")
        XCTAssertEqual(valid.appBuild, "123")
        XCTAssertEqual(valid.operatingSystemMajor, 26)
        XCTAssertEqual(valid.operatingSystemMinor, 0)
        XCTAssertEqual(valid.operatingSystemPatch, 1)

        let boundary = DiagnosticReportMetadata(
            appVersion: version32, appBuild: "",
            operatingSystemVersion: OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0))
        XCTAssertEqual(boundary.appVersion, version32, "32바이트 경계는 허용한다")
        XCTAssertEqual(boundary.appBuild, "unknown", "빈 값은 unknown으로 치환한다")

        for unsafe in [version33, "", ".1.2", "1.2.", "1..2", "sk-FAKE_SECRET_TOKEN",
                       "1.2.3\nFAKE", "/private/path", "1.2.3-alpha"] {
            let metadata = DiagnosticReportMetadata(
                appVersion: unsafe, appBuild: unsafe,
                operatingSystemVersion: OperatingSystemVersion(majorVersion: 1, minorVersion: 2, patchVersion: 3))
            XCTAssertEqual(metadata.appVersion, "unknown", "허용 목록 밖 버전 문자열: \(unsafe)")
            XCTAssertEqual(metadata.appBuild, "unknown")
        }
    }

    // MARK: - CloseLifetimeWatch

    private final class Holder {}

    func testNormalShutdownBecomesQuiescentBeforeFirstPollWithZeroWait() {
        var first: Holder? = Holder()
        var second: Holder? = Holder()
        weak let weakFirst = first
        weak let weakSecond = second
        var watch = CloseLifetimeWatch()
        watch.track("first") { weakFirst != nil }
        watch.track("second") { weakSecond != nil }
        first = nil
        second = nil

        let policy = CloseWaitPolicy.restoreClose
        XCTAssertTrue(watch.isQuiescent, "첫 폴링 전에 모두 해제되면 대기하지 않는다")
        XCTAssertEqual(watch.aliveCount, 0)
        XCTAssertEqual(watch.aliveNames, [])
        XCTAssertEqual(watch.aliveMask, 0)
        XCTAssertEqual(policy.elapsedMilliseconds(afterPolls: 0), 0)
        XCTAssertEqual(watch.slotNames, ["first", "second"], "해제된 슬롯 이름도 진단용으로 남는다")
    }

    func testResidualObjectIsDetectedUntilMaximumPollsAndClearedWhenReleased() {
        var released: Holder? = Holder()
        let retained: Holder? = Holder()
        weak let weakReleased = released
        weak let weakRetained = retained
        var watch = CloseLifetimeWatch()
        watch.track("released") { weakReleased != nil }
        watch.track("retained") { weakRetained != nil }
        released = nil

        let policy = CloseWaitPolicy.restoreClose
        var polls = 0
        if !watch.isQuiescent {
            for poll in 0..<policy.maximumPolls {
                polls += 1
                XCTAssertFalse(watch.isQuiescent, "잔류 객체가 살아 있는 동안 조용하지 않다")
                XCTAssertEqual(watch.aliveNames, ["retained"])
                XCTAssertEqual(watch.aliveCount, 1)
                XCTAssertEqual(watch.aliveMask, 0b10)
                XCTAssertGreaterThan(policy.intervalMilliseconds(forPoll: poll), 0)
                _ = retained // 잔류 참조가 풀스코프에 남아 있음을 보장
            }
        }
        XCTAssertEqual(polls, policy.maximumPolls)
        XCTAssertEqual(policy.elapsedMilliseconds(afterPolls: polls), 6_000)
        XCTAssertFalse(watch.isQuiescent)

        // 잔류 참조를 해제하면 다음 확인에서 조용해진다(별도 장부로 수명 갱신 없이 검증).
        var box: Holder? = Holder()
        weak let weakBox = box
        var releaseWatch = CloseLifetimeWatch()
        releaseWatch.track("box") { weakBox != nil }
        XCTAssertFalse(releaseWatch.isQuiescent)
        box = nil
        XCTAssertTrue(releaseWatch.isQuiescent)
        XCTAssertEqual(releaseWatch.aliveMask, 0)
    }

    func testWatchEvaluatesLivenessLiveAndHandlesFullWidthBitmaskBoundary() {
        var alive = Array(repeating: false, count: 64)
        var watch = CloseLifetimeWatch()
        for index in 0..<64 {
            watch.track("slot-\(index)") { alive[index] }
        }
        XCTAssertTrue(watch.isQuiescent, "처음엔 모두 해제 상태다")

        // 64비트 Int의 최상위 비트(슬롯 63)까지 비트마스크로 구분한다.
        alive[0] = true
        alive[31] = true
        alive[63] = true
        let expectedMask = (1 << 0) | (1 << 31) | (1 << 63)
        XCTAssertEqual(watch.aliveMask, expectedMask)
        XCTAssertEqual(watch.aliveNames, ["slot-0", "slot-31", "slot-63"])
        XCTAssertEqual(watch.aliveCount, 3)
        XCTAssertFalse(watch.isQuiescent)

        // 등록 뒤에도 생존 여부를 캐시하지 않고 매번 클로저를 읽는다.
        alive = Array(repeating: false, count: 64)
        XCTAssertTrue(watch.isQuiescent)
        alive[63] = true
        XCTAssertEqual(watch.aliveMask, 1 << 63)
        alive[63] = false
        XCTAssertTrue(watch.isQuiescent)

        var lateAlive = false
        var lateWatch = CloseLifetimeWatch()
        lateWatch.track("late") { lateAlive }
        XCTAssertTrue(lateWatch.isQuiescent, "해제 상태로 추가된 슬롯은 조용함을 깨지 않는다")
        lateAlive = true
        XCTAssertFalse(lateWatch.isQuiescent)
        XCTAssertEqual(lateWatch.aliveNames, ["late"])
        XCTAssertEqual(lateWatch.aliveCount, 1)
        XCTAssertEqual(lateWatch.aliveMask, 1)
    }
}
