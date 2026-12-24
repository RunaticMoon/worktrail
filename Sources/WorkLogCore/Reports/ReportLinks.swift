import Foundation

/// 보고서 사실에 담는 링크. URL과 화면에 표시할 짧은 종류 이름을 함께 둔다.
public struct FactLink: Codable, Hashable, Sendable {
    public var url: String
    public var kind: String

    public init(url: String, kind: String? = nil) {
        self.url = url
        self.kind = kind ?? FactLinkKind.name(for: url)
    }
}

/// 링크 종류 이름 규칙.
/// - agit.in 또는 그 하위 도메인: agit
/// - GitHub PR: pr
/// - Jira 이슈: jira
/// - 그 밖의 http(s) 링크: 호스트의 짧은 이름(www 제거), 알 수 없으면 link
public enum FactLinkKind {
    public static func name(for url: String) -> String {
        guard let host = host(of: url) else { return "link" }
        if host == "agit.in" || host.hasSuffix(".agit.in") { return "agit" }
        switch LinkType.classify(url) {
        case .githubPullRequest: return "pr"
        case .jiraIssue: return "jira"
        case .generic: break
        }
        var labels = host.split(separator: ".").map(String.init)
        if labels.first == "www", labels.count > 1 { labels.removeFirst() }
        guard let short = labels.first, !short.isEmpty, short != "agit",
              short.contains(where: \.isLetter),
              short.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) else { return "link" }
        return short
    }

    private static func host(of url: String) -> String? {
        guard let components = URLComponents(string: url),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return nil }
        let raw = components.host ?? fallbackHost(of: url)
        guard let raw else { return nil }
        var host = raw.lowercased()
        while host.hasSuffix(".") { host.removeLast() }
        return host.isEmpty ? nil : host
    }

    /// URLComponents가 한글 경로 등으로 실패해도 authority에서 호스트만 꺼낸다.
    private static func fallbackHost(of url: String) -> String? {
        guard let separator = url.range(of: "://") else { return nil }
        let rest = url[separator.upperBound...]
        let authority = rest.prefix { !"/?#".contains($0) }
        let hostPort = authority.split(separator: "@").last ?? authority
        guard let host = hostPort.split(separator: ":").first, !host.isEmpty else { return nil }
        return String(host)
    }
}

/// 원문·저장 링크에서 중복 없는 FactLink 목록을 만든다. 순서는 처음 나온 순서를 유지한다.
enum FactLinkBuilder {
    static func links(urls: [String]) -> [FactLink] {
        var seen = Set<String>()
        var result: [FactLink] = []
        for url in urls where !url.isEmpty && seen.insert(url).inserted {
            result.append(FactLink(url: url))
        }
        return result
    }

    static func links(stored: [String], text: String? = nil, extra: [String] = []) -> [FactLink] {
        links(urls: stored + (text.map(LinkExtractor.urls(in:)) ?? []) + extra)
    }
}
