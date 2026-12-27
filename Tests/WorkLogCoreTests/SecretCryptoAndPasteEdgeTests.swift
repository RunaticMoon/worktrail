import Foundation
import XCTest
@testable import WorkLogCore

/// Secret 암호화·붙여넣기 파서·클립보드 보호·민감 문자열 마스킹의 경계 회귀 테스트.
/// 실제 자격증명·Keychain·네트워크는 사용하지 않는다.
final class SecretCryptoAndPasteEdgeTests: XCTestCase {
    private let fakeAAD = VaultCrypto.aad(secretId: "secret-1", revisionId: "revision-1", version: 1, schemaVersion: 1)

    private func assertIntegrity(_ expression: @autoclosure () throws -> Data,
                                 file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try expression(), file: file, line: line) { error in
            guard case WorkLogError.integrity = error else {
                return XCTFail("무결성 오류를 기대했지만 \(error)를 받았습니다.", file: file, line: line)
            }
        }
    }

    private func flipped(_ data: Data, at index: Int) -> Data {
        var copy = data
        copy[index] ^= 0x01
        return copy
    }

    // MARK: - AES-GCM

    func testVaultCryptoRoundTripsEmptyUnicodeAndLargePayloads() throws {
        let key = VaultCrypto.generateKey()
        XCTAssertEqual(key.count, 32)

        var large = Data("시작".utf8)
        var bytes = [UInt8](repeating: 0, count: 256_000)
        for index in bytes.indices {
            bytes[index] = UInt8(truncatingIfNeeded: index &* 31 &+ index / 251)
        }
        large.append(Data(bytes))
        large.append(Data("끝".utf8))

        let samples = [
            Data(),
            Data("한글·日本語·🔐·café\n두 번째 줄".utf8),
            large,
        ]
        for sample in samples {
            let sealed = try VaultCrypto.seal(sample, key: key, aad: fakeAAD)
            XCTAssertNotEqual(sealed, sample)
            XCTAssertEqual(try VaultCrypto.open(sealed, key: key, aad: fakeAAD), sample)
        }
    }

    func testVaultCryptoRejectsTamperedNonceCiphertextAndTag() throws {
        let key = VaultCrypto.generateKey()
        let plaintext = Data("fake-secret-body".utf8)
        let sealed = try VaultCrypto.seal(plaintext, key: key, aad: fakeAAD)
        XCTAssertGreaterThan(sealed.count, 28)

        // combined = nonce(12) + ciphertext + tag(16)
        let tampered = [
            flipped(sealed, at: 0),
            flipped(sealed, at: 12),
            flipped(sealed, at: sealed.count - 1),
        ]
        for value in tampered {
            assertIntegrity(try VaultCrypto.open(value, key: key, aad: fakeAAD))
        }
    }

    func testVaultCryptoRejectsWrongMalformedKeyAndAADMismatch() throws {
        let key = VaultCrypto.generateKey()
        let sealed = try VaultCrypto.seal(Data("fake-secret-body".utf8), key: key, aad: fakeAAD)

        var wrongKey = key
        wrongKey[0] ^= 0xFF
        assertIntegrity(try VaultCrypto.open(sealed, key: wrongKey, aad: fakeAAD))
        assertIntegrity(try VaultCrypto.open(sealed, key: Data([0x01]), aad: fakeAAD))
        assertIntegrity(try VaultCrypto.open(sealed, key: key, aad: Data("worklog.secret|v1|other".utf8)))
    }

    // MARK: - SecretPasteParser

    func testPasteParserReturnsNoRowsForEmptyOrWhitespaceOnlyInput() {
        XCTAssertTrue(SecretPasteParser.parse("").isEmpty)
        XCTAssertTrue(SecretPasteParser.parse("   \n\t\r\n").isEmpty)
    }

    func testPasteParserHandlesSeparatorVariantsAndSpecialCharacters() {
        let rows = SecretPasteParser.parse([
            "A = one two",
            "B : 한글 값",
            "C=a,b;c=d!@#$%^&*()",
            "D:=value",
            "E==",
            "F=\"quoted value\"",
            "G=left\tright",
        ].joined(separator: "\n"))
        XCTAssertEqual(rows.map(\.input.key), ["A", "B", "C", "D", "E", "F", "G"])
        XCTAssertEqual(rows.map(\.input.value), [
            "one two",
            "한글 값",
            "a,b;c=d!@#$%^&*()",
            "=value",
            "=",
            "\"quoted value\"",
            "left\tright",
        ])
        XCTAssertTrue(rows.allSatisfy { !$0.ambiguous })
    }

    func testPasteParserPreservesMultilineUnicodeAndDuplicateKeys() {
        let rows = SecretPasteParser.parse("TOKEN=first\r\nTOKEN : 둘째 값\n\nEMPTY=\n중복=αβγ")
        XCTAssertEqual(rows.map(\.input.key), ["TOKEN", "TOKEN", "EMPTY", "중복"])
        XCTAssertEqual(rows.map(\.input.value), ["first", "둘째 값", "", "αβγ"])
        XCTAssertTrue(rows.allSatisfy { !$0.ambiguous })

        let result = SecretNormalizer.apply(
            existing: [],
            changes: SecretChangeSet(upserts: rows.map(\.input)),
            ids: SequentialIDGenerator(prefix: "row"))
        XCTAssertEqual(result.rows.map(\.value), ["first", "둘째 값", "", "αβγ"])
        XCTAssertEqual(result.issues, [
            .duplicateKey(key: "TOKEN", rowIds: ["row-1", "row-2"]),
        ])
    }

    // MARK: - ClipboardGuard

    func testClipboardGuardZeroTimeoutAndRecopyResetsExpiry() {
        let clock = FixedClock(Date(timeIntervalSince1970: 1_700_000_000))
        let board = InMemoryPasteboard()

        let zeroGuard = ClipboardGuard(pasteboard: board, clock: clock, clearAfter: 0)
        zeroGuard.copySecret("fake-zero-timeout")
        XCTAssertTrue(zeroGuard.hasPendingClear)
        XCTAssertTrue(zeroGuard.tick())
        XCTAssertNil(board.string)
        XCTAssertFalse(zeroGuard.hasPendingClear)

        let guard30 = ClipboardGuard(pasteboard: board, clock: clock, clearAfter: 30)
        guard30.copySecret("fake-first")
        clock.advance(by: 30)
        guard30.copySecret("fake-second")
        XCTAssertFalse(guard30.tick(), "새 복사 시각이 기준이어야 한다")
        XCTAssertEqual(board.string, "fake-second")
        clock.advance(by: 29)
        XCTAssertFalse(guard30.tick())
        clock.advance(by: 1)
        XCTAssertTrue(guard30.tick())
        XCTAssertNil(board.string)
        XCTAssertFalse(guard30.hasPendingClear)
    }

    func testClipboardGuardTracksExternalChangeAfterRecopy() {
        let clock = FixedClock(Date(timeIntervalSince1970: 1_700_000_000))
        let board = InMemoryPasteboard()
        let guard30 = ClipboardGuard(pasteboard: board, clock: clock, clearAfter: 60)

        guard30.copySecret("fake-mine")
        clock.advance(by: 20)
        board.simulateExternalCopy("fake-external-before-recopy")
        guard30.copySecret("fake-mine-again")
        clock.advance(by: 60)
        XCTAssertTrue(guard30.tick(), "외부 변경 뒤 새로 복사한 항목은 새 marker로 추적해야 한다")
        XCTAssertNil(board.string)
        XCTAssertFalse(guard30.hasPendingClear)

        guard30.copySecret("fake-third")
        clock.advance(by: 59)
        board.simulateExternalCopy("fake-external-at-expiry")
        clock.advance(by: 1)
        XCTAssertFalse(guard30.tick())
        XCTAssertEqual(board.string, "fake-external-at-expiry")
        XCTAssertFalse(guard30.hasPendingClear)
    }

    // MARK: - SensitiveText

    func testSensitiveTextRedactsAPIKeysTokensBearerAndPasswords() {
        let input = [
            "OPENAI_API_KEY=sk-fake1234567890abcdef",
            "GitHub token: ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZ012345",
            "Slack: xoxb-1234567890-fake",
            "Authorization: Bearer fakeBearerToken123456",
            "password: fakePass123",
            "비밀번호 = 한글비밀번호12",
            "JWT eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJmYWtlIn0.signature123",
            "DB https://fakeuser:fakepass@example.test/db",
        ].joined(separator: "\n")
        let expected = [
            "OPENAI_API_KEY=\(SensitiveText.mask)",
            "GitHub token: \(SensitiveText.mask)",
            "Slack: \(SensitiveText.mask)",
            "Authorization: Bearer \(SensitiveText.mask)",
            "password: \(SensitiveText.mask)",
            "비밀번호 = \(SensitiveText.mask)",
            "JWT \(SensitiveText.mask)",
            "DB https://\(SensitiveText.mask)@example.test/db",
        ].joined(separator: "\n")
        XCTAssertEqual(SensitiveText.redacted(input), expected)
    }

    func testSensitiveTextDoesNotFlagOrdinarySentencesOrURLs() {
        let ordinary = [
            "오늘 비밀번호 정책 문서를 검토하고 API 키 발급 절차를 정리했습니다.",
            "The password policy, token refresh, and API key rotation were reviewed.",
            "Bearer tokens must be rotated every 90 days.",
            "https://example.test/docs?tab=overview#section",
            "작업 a1b2c3d4-e5f6-7890-abcd-ef1234567890 경로 /Users/me/work/docs/2026-10-12-review.md 확인",
        ].joined(separator: "\n")
        XCTAssertEqual(SensitiveText.redacted(ordinary), ordinary)
        XCTAssertFalse(SensitiveText.containsNewCredential(ordinary, input: ""))
    }

    func testSensitiveTextDetectsOnlyNewCredentialValues() {
        XCTAssertTrue(SensitiveText.containsNewCredential("결과 sk-fake1234567890abcdef", input: "입력"))
        XCTAssertTrue(SensitiveText.containsNewCredential("password: newSecretValue123", input: "password: unknown"))
        XCTAssertFalse(SensitiveText.containsNewCredential("password: existingValue123", input: "password: existingValue123"))
    }
}
