import Foundation

/// On-demand GitHub Releases update check for the standalone macOS helper.
/// Never sends requests automatically in the background; runs only when the user clicks "Check for Updates…".
public struct UpdateChecker: Sendable {
    public static let repositoryURL = URL(string: "https://github.com/InkCitrus/NaturalKana-Helper")!
    public static let releasesPageURL = URL(string: "https://github.com/InkCitrus/NaturalKana-Helper/releases")!
    public static let changelogURL = URL(string: "https://github.com/InkCitrus/NaturalKana-Helper/blob/main/CHANGELOG.md")!
    public static let issuesURL = URL(string: "https://github.com/InkCitrus/NaturalKana-Helper/issues")!
    public static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/InkCitrus/NaturalKana-Helper/releases/latest")!

    public static func documentationURL(for language: InterfaceLanguage) -> URL {
        switch language.resolved {
        case .english:
            return URL(string: "https://github.com/InkCitrus/NaturalKana-Helper/blob/main/README.en.md")!
        case .chinese, .japanese, .system:
            return URL(string: "https://github.com/InkCitrus/NaturalKana-Helper#readme")!
        }
    }

    public struct ReleaseInfo: Equatable, Sendable {
        public let tag: String
        public let version: String
        public let title: String
        public let url: URL
        public let notes: String
        public init(tag: String, version: String, title: String, url: URL, notes: String = "") {
            self.tag = tag; self.version = version; self.title = title; self.url = url; self.notes = notes
        }
    }

    public enum Result: Equatable, Sendable {
        case upToDate(current: String, latest: ReleaseInfo)
        case updateAvailable(current: String, latest: ReleaseInfo)
    }

    public enum Failure: Error, Equatable, Sendable {
        case httpStatus(Int)
        case invalidPayload
    }

    private let transport: any HTTPTransport
    private let endpoint: URL

    public init(transport: any HTTPTransport = EphemeralTransport(), endpoint: URL = Self.latestReleaseAPIURL) {
        self.transport = transport
        self.endpoint = endpoint
    }

    public func check(currentVersion: String) async throws -> Result {
        var request = URLRequest(url: endpoint, timeoutInterval: 15)
        request.httpMethod = "GET"
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("NaturalKana-Helper/\(Self.normalizedVersion(currentVersion))", forHTTPHeaderField: "User-Agent")
        let (data, status) = try await transport.send(request)
        guard (200..<300).contains(status) else { throw Failure.httpStatus(status) }
        let release = try Self.parseRelease(data)
        let current = Self.normalizedVersion(currentVersion)
        if Self.compareVersions(release.version, current) == .orderedDescending {
            return .updateAvailable(current: current, latest: release)
        }
        return .upToDate(current: current, latest: release)
    }

    public static func parseRelease(_ data: Data) throws -> ReleaseInfo {
        guard data.count <= 131_072,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              (object["draft"] as? Bool) != true,
              (object["prerelease"] as? Bool) != true,
              let rawTag = object["tag_name"] as? String else { throw Failure.invalidPayload }
        let tag = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
        let version = normalizedVersion(tag)
        guard !tag.isEmpty, !version.isEmpty, version.first?.isNumber == true else { throw Failure.invalidPayload }
        let rawURL = (object["html_url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let url = URL(string: rawURL), isTrustedReleaseURL(url) else { throw Failure.invalidPayload }
        let rawTitle = (object["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = rawTitle.isEmpty ? tag : rawTitle
        let rawBody = (object["body"] as? String) ?? ""
        let cleanedNotes = rawBody.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        let notes = cleanedNotes.count <= 320 ? cleanedNotes : String(cleanedNotes.prefix(319)) + "…"
        return ReleaseInfo(tag: tag, version: version, title: title, url: url, notes: notes)
    }

    public static func isTrustedReleaseURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "github.com",
              url.path.hasPrefix("/InkCitrus/NaturalKana-Helper/") else { return false }
        return true
    }

    public static func normalizedVersion(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("v") || value.hasPrefix("V") { value.removeFirst() }
        return value
    }

    /// Compares dot-separated numeric semantic versions (`1.9.2` < `1.10.0`, `1.9` == `1.9.0`).
    public static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
        func components(_ version: String) -> [Int] {
            let core = normalizedVersion(version).split(separator: "-", maxSplits: 1).first.map(String.init) ?? ""
            return core.split(separator: ".").map { part in
                Int(part.prefix(while: \.isNumber)) ?? 0
            }
        }
        let a = components(lhs), b = components(rhs)
        let count = max(a.count, b.count)
        for index in 0..<count {
            let left = index < a.count ? a[index] : 0
            let right = index < b.count ? b[index] : 0
            if left < right { return .orderedAscending }
            if left > right { return .orderedDescending }
        }
        return .orderedSame
    }
}
