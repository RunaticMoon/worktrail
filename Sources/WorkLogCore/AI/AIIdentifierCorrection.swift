import Foundation

/// 모델이 긴 UUID를 옮겨 적다 몇 글자를 틀린 경우만 입력의 ID로 바로잡는다.
/// 입력의 어떤 ID와도 가깝지 않은 값은 그대로 두어 각 기능의 근거 검증에서 걸러지게 한다.
enum AIIdentifierCorrection {
    private static let exact = try! NSRegularExpression(
        pattern: "[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}")
    /// 글자가 하나 빠지거나 더 들어간 것까지 찾는다.
    private static let loose = try! NSRegularExpression(
        pattern: "(?<![0-9A-Za-z-])[0-9A-Fa-f]{7,9}-[0-9A-Fa-f]{3,5}-[0-9A-Fa-f]{3,5}-[0-9A-Fa-f]{3,5}-[0-9A-Fa-f]{11,13}(?![0-9A-Za-z-])")
    /// 한 묶음(4자)이 뒤섞인 실제 사례까지 허용한다. 서로 다른 무작위 UUID는 보통 30자 안팎이 다르다.
    private static let maximumDistance = 5

    static func corrected(_ output: String, input: String) -> String {
        let known = Set(matches(exact, in: input).map { (input as NSString).substring(with: $0) })
        guard !known.isEmpty else { return output }
        var result = output
        var decided: [String: String?] = [:]
        // 뒤에서부터 바꿔 앞쪽 위치가 밀리지 않게 한다.
        for range in matches(loose, in: output).reversed() {
            let value = (output as NSString).substring(with: range)
            if known.contains(value) { continue }
            let replacement = decided[value] ?? nearest(value, in: known)
            decided[value] = .some(replacement)
            if let replacement { result = (result as NSString).replacingCharacters(in: range, with: replacement) }
        }
        return result
    }

    /// 가까운 후보가 정확히 하나일 때만 돌려준다.
    private static func nearest(_ value: String, in known: Set<String>) -> String? {
        let target = Array(value.lowercased().utf8)
        let near = known.filter { distance(target, Array($0.lowercased().utf8)) <= maximumDistance }
        return near.count == 1 ? near.first : nil
    }

    private static func distance(_ a: [UInt8], _ b: [UInt8]) -> Int {
        var row = Array(0...b.count)
        for i in 1...a.count {
            var diagonal = row[0]
            row[0] = i
            for j in 1...b.count {
                let next = min(row[j] + 1, row[j - 1] + 1, diagonal + (a[i - 1] == b[j - 1] ? 0 : 1))
                diagonal = row[j]
                row[j] = next
            }
        }
        return row[b.count]
    }

    private static func matches(_ regex: NSRegularExpression, in text: String) -> [NSRange] {
        regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).map(\.range)
    }
}
