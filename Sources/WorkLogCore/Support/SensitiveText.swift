import Foundation

/// 값의 모양으로 인증 정보를 찾는다. 낱말("access_token")이 아니라 실제 값처럼 보이는 문자열만 대상이다.
enum SensitiveText {
    static let mask = "[가림]"

    private static let valuePatterns = [
        "-----BEGIN [A-Z ]*PRIVATE KEY-----[\\s\\S]*?(?:-----END [A-Z ]*PRIVATE KEY-----|\\z)",
        "eyJ[A-Za-z0-9_-]{10,}\\.[A-Za-z0-9_-]{10,}(?:\\.[A-Za-z0-9_-]*)?",
        "(?<![A-Za-z0-9])(?:sk|pk|rk)-[A-Za-z0-9_-]{16,}",
        "(?<![A-Za-z0-9])(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|glpat-[A-Za-z0-9_-]{16,})",
        "(?<![A-Za-z0-9])(?:xox[a-z]-[A-Za-z0-9-]{10,}|ATATT[A-Za-z0-9_=-]{20,}|(?:AKIA|ASIA)[A-Z0-9]{16})",
        "(?i)(?<=bearer )[A-Za-z0-9._~+/=-]{8,}",
        "(?<=://)[^/\\s:@]+:[^/\\s@]+(?=@)",
    ].map { try! NSRegularExpression(pattern: $0) }

    /// `password: …`, `API_KEY=…`처럼 이름 뒤에 붙은 값.
    private static let assignment = try! NSRegularExpression(
        pattern: "(?i)((?:password|passwd|secret|token|api[_-]?key|비밀번호|암호|토큰)[\"']?\\s*[:=]\\s*[\"']?)([^\\s\"',;]{6,})")
    /// 40자 이상 이어진 무작위 문자열. 커밋 SHA도 가려지지만 요약에는 필요하지 않다.
    private static let longValue = try! NSRegularExpression(pattern: "(?<![A-Za-z0-9+/_=-])[A-Za-z0-9+_=-]{40,}(?![A-Za-z0-9+/_=-])")

    static func redacted(_ text: String) -> String {
        var result = text
        for pattern in valuePatterns + [longValue] {
            result = pattern.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: mask)
        }
        return assignment.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result),
                                                   withTemplate: "$1\(mask)")
    }

    /// 출력에만 있고 입력에는 없는, 인증 정보 모양의 값이 있는지.
    static func containsNewCredential(_ text: String, input: String) -> Bool {
        (valuePatterns + [assignment, longValue]).contains { pattern in
            pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).contains { match in
                let range = match.numberOfRanges > 2 ? match.range(at: 2) : match.range
                guard let value = Range(range, in: text) else { return true }
                return !input.contains(text[value])
            }
        }
    }
}
