import Foundation
import Testing
@testable import NaturalSuggestCore

private actor ReleaseMockTransport: HTTPTransport {
    let status: Int
    let body: Data
    var lastRequest: URLRequest?
    init(status: Int = 200, json: String) {
        self.status = status
        self.body = Data(json.utf8)
    }
    func send(_ request: URLRequest) async throws -> (Data, Int) {
        lastRequest = request
        return (body, status)
    }
    func request() -> URLRequest? { lastRequest }
}

struct UpdateCheckerTests {
    @Test func comparesSemanticVersionsNumerically() {
        #expect(UpdateChecker.compareVersions("1.9.3", "1.9.2") == .orderedDescending)
        #expect(UpdateChecker.compareVersions("v1.10.0", "1.9.9") == .orderedDescending)
        #expect(UpdateChecker.compareVersions("v1.9", "1.9.0") == .orderedSame)
        #expect(UpdateChecker.compareVersions("1.9.2", "1.9.3") == .orderedAscending)
        #expect(UpdateChecker.compareVersions("2.0", "1.99.9") == .orderedDescending)
    }

    @Test func parsesTrustedReleaseAndRejectsDraftPrereleaseOrUntrustedURL() throws {
        let valid = """
        {
          "tag_name": "v1.9.3",
          "name": "NaturalKana Helper v1.9.3",
          "html_url": "https://github.com/InkCitrus/NaturalKana-Helper/releases/tag/v1.9.3",
          "draft": false,
          "prerelease": false,
          "body": "Line one\\n\\nLine two"
        }
        """
        let info = try UpdateChecker.parseRelease(Data(valid.utf8))
        #expect(info.tag == "v1.9.3")
        #expect(info.version == "1.9.3")
        #expect(info.title == "NaturalKana Helper v1.9.3")
        #expect(info.url.absoluteString == "https://github.com/InkCitrus/NaturalKana-Helper/releases/tag/v1.9.3")
        #expect(info.notes == "Line one\nLine two")

        let invalidPayloads = [
            #"{"tag_name":"v1.9.3","html_url":"https://evil.example.com/releases/v1.9.3"}"#,
            #"{"tag_name":"v1.9.3","html_url":"https://github.com/other/repo/releases/tag/v1.9.3"}"#,
            #"{"tag_name":"v1.9.3","html_url":"https://github.com/InkCitrus/NaturalKana-Helper/releases/tag/v1.9.3","draft":true}"#,
            #"{"tag_name":"v1.9.3","html_url":"https://github.com/InkCitrus/NaturalKana-Helper/releases/tag/v1.9.3","prerelease":true}"#,
            #"{"tag_name":"not-a-version","html_url":"https://github.com/InkCitrus/NaturalKana-Helper/releases/tag/v1.9.3"}"#
        ]
        for payload in invalidPayloads {
            #expect(throws: UpdateChecker.Failure.invalidPayload) {
                _ = try UpdateChecker.parseRelease(Data(payload.utf8))
            }
        }
    }

    @Test func checksUpdateStatusAndDocumentationLinks() async throws {
        let payload = #"{"tag_name":"v1.9.3","name":"NaturalKana Helper v1.9.3","html_url":"https://github.com/InkCitrus/NaturalKana-Helper/releases/tag/v1.9.3","body":"Highlights"}"#
        let transport = ReleaseMockTransport(json: payload)
        let checker = UpdateChecker(transport: transport)

        let newer = try await checker.check(currentVersion: "1.9.2")
        guard case .updateAvailable(let current, let latest) = newer else {
            Issue.record("Expected updateAvailable"); return
        }
        #expect(current == "1.9.2" && latest.tag == "v1.9.3")
        let req = try #require(await transport.request())
        #expect(req.value(forHTTPHeaderField: "Accept") == "application/vnd.github+json")
        #expect(req.value(forHTTPHeaderField: "User-Agent") == "NaturalKana-Helper/1.9.2")

        let same = try await checker.check(currentVersion: "1.9.3")
        guard case .upToDate(let sameCurrent, _) = same else {
            Issue.record("Expected upToDate"); return
        }
        #expect(sameCurrent == "1.9.3")

        let failing = UpdateChecker(transport: ReleaseMockTransport(status: 403, json: "{}"))
        await #expect(throws: UpdateChecker.Failure.httpStatus(403)) {
            _ = try await failing.check(currentVersion: "1.9.2")
        }

        #expect(UpdateChecker.documentationURL(for: .english).path.hasSuffix("README.en.md"))
        #expect(UpdateChecker.documentationURL(for: .chinese).absoluteString.contains("InkCitrus/NaturalKana-Helper"))
    }
}
