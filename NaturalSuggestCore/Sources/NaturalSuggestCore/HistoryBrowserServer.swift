#if os(macOS)
import CryptoKit
import Darwin
import Foundation
import Security

/// Loopback-only (`127.0.0.1`) HTTP/1.1 sync server backing the **Open in Browser** History view.
/// All reads/writes go straight through `HistoryStore` (`flock` + atomic `0600` rename), so browser actions,
/// macOS `History` window actions, editor acceptances, and `nk_history.py` CLI writes stay synced two-way.
public final class HistoryBrowserServer: @unchecked Sendable {
    public enum ServerError: Error, Sendable {
        case socketFailed(Int32)
        case bindFailed(Int32)
        case listenFailed(Int32)
        case invalidURL
    }

    private struct StateEntryDTO: Codable, Sendable {
        let id: String
        let createdAt: String
        let htmlLang: String
        let originalDraft: String
        let acceptedText: String
        let highlightedSentenceHTML: String
        let draftReading: String?
        let userIntent: String?
        let intentDifference: String?
        let explanation: String?
        let note: String?
        let cardStatus: String
        let ankiModel: String?
        let ankiDeck: String?
        let sourceKind: String
        let alternatives: [String]
    }

    private struct StateResponse: Codable, Sendable {
        let ok: Bool
        let changed: Bool
        let rev: String
        let canUndo: Bool
        let entries: [StateEntryDTO]?
    }

    private struct PromptResponse: Codable, Sendable {
        let ok: Bool
        let prompt: String
    }

    private struct ActionRequest: Decodable, Sendable {
        let action: String
        let id: String?
        let ids: [String]?
        let status: String?
    }

    private struct ErrorResponse: Codable, Sendable {
        let ok: Bool
        let error: String
    }

    private static let maxHeaderBytes = 16_384
    private static let maxBodyBytes = 65_536
    private static let maxUndoDepth = 20
    private static let sessionCookieName = "nk_hist_session"

    public let store: HistoryStore
    private let apiToken: String
    private let stateLock = NSLock()
    private let actionLock = NSLock()
    private let acceptQueue = DispatchQueue(label: "com.inkorange.naturalkana.history-browser.accept")
    private let clientQueue = DispatchQueue(label: "com.inkorange.naturalkana.history-browser.clients", attributes: .concurrent)

    private var listenFD: Int32 = -1
    private var boundPort: UInt16 = 0
    private var acceptSource: DispatchSourceRead?
    private var currentInterfaceLanguage: InterfaceLanguage = .english
    private var undoStack: [[HistoryEntry]] = []

    public init(store: HistoryStore) {
        self.store = store
        self.apiToken = Self.generateToken()
    }

    deinit {
        stop()
    }

    public var token: String { apiToken }

    public var port: UInt16 {
        stateLock.lock()
        defer { stateLock.unlock() }
        return boundPort
    }

    private static func generateToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status != errSecSuccess {
            for idx in bytes.indices {
                bytes[idx] = UInt8.random(in: 0...255)
            }
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func timingSafeEqual(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for idx in a.indices {
            diff |= a[idx] ^ b[idx]
        }
        return diff == 0
    }

    @discardableResult
    public func startIfNeeded() throws -> UInt16 {
        stateLock.lock()
        if listenFD >= 0, boundPort > 0 {
            let existing = boundPort
            stateLock.unlock()
            return existing
        }

        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            let err = errno
            stateLock.unlock()
            throw ServerError.socketFailed(err)
        }

        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        let flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: in_addr_t(INADDR_LOOPBACK).bigEndian)

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            let err = errno
            close(fd)
            stateLock.unlock()
            throw ServerError.bindFailed(err)
        }

        guard listen(fd, 32) == 0 else {
            let err = errno
            close(fd)
            stateLock.unlock()
            throw ServerError.listenFailed(err)
        }

        var boundAddr = sockaddr_in()
        var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &boundAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                getsockname(fd, sockPtr, &boundLen)
            }
        }
        guard nameResult == 0 else {
            let err = errno
            close(fd)
            stateLock.unlock()
            throw ServerError.bindFailed(err)
        }

        let assignedPort = UInt16(bigEndian: boundAddr.sin_port)
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: acceptQueue)
        source.setEventHandler { [weak self] in
            self?.acceptPendingConnections()
        }
        source.setCancelHandler {
            close(fd)
        }

        self.listenFD = fd
        self.boundPort = assignedPort
        self.acceptSource = source
        stateLock.unlock()

        source.resume()
        return assignedPort
    }

    public func stop() {
        stateLock.lock()
        let source = acceptSource
        acceptSource = nil
        listenFD = -1
        boundPort = 0
        stateLock.unlock()
        source?.cancel()
    }

    public func browserURL(
        initialTab: String = "pending",
        selectedIDs: [String] = [],
        interfaceLanguage: InterfaceLanguage = UIText.language
    ) throws -> URL {
        let assignedPort = try startIfNeeded()
        stateLock.lock()
        currentInterfaceLanguage = interfaceLanguage
        stateLock.unlock()

        var components = URLComponents()
        components.scheme = "http"
        components.host = "127.0.0.1"
        components.port = Int(assignedPort)
        components.path = "/"
        var items = [
            URLQueryItem(name: "token", value: apiToken),
            URLQueryItem(name: "tab", value: Self.sanitizedTab(initialTab)),
        ]
        if !selectedIDs.isEmpty {
            items.append(URLQueryItem(name: "ids", value: selectedIDs.joined(separator: ",")))
        }
        components.queryItems = items
        guard let url = components.url else {
            throw ServerError.invalidURL
        }
        return url
    }

    private static func sanitizedTab(_ raw: String?) -> String {
        switch (raw ?? "").lowercased() {
        case "pending", "created", "skipped":
            return (raw ?? "pending").lowercased()
        default:
            return "pending"
        }
    }

    private func hasUndoSnapshot() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return !undoStack.isEmpty
    }

    private func pushUndoSnapshot(_ snapshot: [HistoryEntry]) {
        stateLock.lock()
        defer { stateLock.unlock() }
        undoStack.append(snapshot)
        if undoStack.count > Self.maxUndoDepth {
            undoStack.removeFirst(undoStack.count - Self.maxUndoDepth)
        }
    }

    private func popUndoSnapshot() -> [HistoryEntry]? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return undoStack.popLast()
    }

    private func acceptPendingConnections() {
        stateLock.lock()
        let fd = listenFD
        stateLock.unlock()
        guard fd >= 0 else { return }

        while true {
            var clientAddr = sockaddr_storage()
            var clientLen = socklen_t(MemoryLayout<sockaddr_storage>.size)
            let clientFD = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    accept(fd, sockPtr, &clientLen)
                }
            }
            if clientFD < 0 {
                if errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR {
                    break
                }
                break
            }
            clientQueue.async { [weak self] in
                self?.handleClient(clientFD)
            }
        }
    }

    private func handleClient(_ fd: Int32) {
        defer { close(fd) }

        // On macOS, accepted sockets can inherit O_NONBLOCK from the listening socket.
        // Switch the client FD back to blocking mode so SO_RCVTIMEO/SO_SNDTIMEO govern reads/writes.
        let cflags = fcntl(fd, F_GETFL, 0)
        if cflags >= 0 {
            _ = fcntl(fd, F_SETFL, cflags & ~O_NONBLOCK)
        }
        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        guard let request = readHTTPRequest(from: fd) else {
            writeResponse(fd: fd, status: "400 Bad Request", contentType: "application/json; charset=utf-8", body: encodeError("bad_request"))
            return
        }

        let currentPort = self.port
        guard currentPort > 0 else { return }
        let expectedHost = "127.0.0.1:\(currentPort)"
        guard let host = request.headers["host"], host.lowercased() == expectedHost else {
            writeResponse(fd: fd, status: "403 Forbidden", contentType: "application/json; charset=utf-8", body: encodeError("invalid_host"))
            return
        }

        if request.method == "POST", let origin = request.headers["origin"] {
            guard origin.lowercased() == "http://\(expectedHost)" else {
                writeResponse(fd: fd, status: "403 Forbidden", contentType: "application/json; charset=utf-8", body: encodeError("invalid_origin"))
                return
            }
        }

        switch (request.method, request.path) {
        case ("GET", "/"):
            handleIndex(fd: fd, request: request)
        case ("GET", "/api/state"):
            handleGetState(fd: fd, request: request)
        case ("GET", "/api/prompt"):
            handleGetPrompt(fd: fd, request: request)
        case ("POST", "/api/action"):
            handlePostAction(fd: fd, request: request)
        default:
            writeResponse(fd: fd, status: "404 Not Found", contentType: "application/json; charset=utf-8", body: encodeError("not_found"))
        }
    }

    private func handleIndex(fd: Int32, request: HTTPRequest) {
        let queryToken = request.queryItems["token"] ?? ""
        let cookieToken = parseCookie(request.headers["cookie"], name: Self.sessionCookieName) ?? ""
        guard Self.timingSafeEqual(queryToken, apiToken) || Self.timingSafeEqual(cookieToken, apiToken) else {
            writeResponse(fd: fd, status: "403 Forbidden", contentType: "text/plain; charset=utf-8", body: Data("Forbidden".utf8))
            return
        }

        let entries = (try? store.load()) ?? []
        let selectedIDs = (request.queryItems["ids"] ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let initialTab = Self.sanitizedTab(request.queryItems["tab"])

        stateLock.lock()
        let lang = currentInterfaceLanguage
        stateLock.unlock()

        let html = HistoryStore.renderYomitanReviewHTML(
            entries: entries,
            interfaceLanguage: lang,
            apiToken: apiToken,
            initialTab: initialTab,
            selectedIDs: selectedIDs
        )
        let extraHeaders = [
            "Set-Cookie: \(Self.sessionCookieName)=\(apiToken); Path=/; HttpOnly; SameSite=Strict",
            "X-Content-Type-Options: nosniff",
        ]
        writeResponse(
            fd: fd,
            status: "200 OK",
            contentType: "text/html; charset=utf-8",
            extraHeaders: extraHeaders,
            body: Data(html.utf8)
        )
    }

    private func handleGetState(fd: Int32, request: HTTPRequest) {
        let providedToken = request.headers["x-nk-token"] ?? ""
        guard Self.timingSafeEqual(providedToken, apiToken) else {
            writeResponse(fd: fd, status: "403 Forbidden", contentType: "application/json; charset=utf-8", body: encodeError("forbidden"))
            return
        }

        do {
            let entries = try store.load()
            let (rev, dtos) = try makeStateSnapshot(entries)
            let since = request.queryItems["since"]
            let canUndo = hasUndoSnapshot()
            let payload: StateResponse
            if let since, since == rev {
                payload = StateResponse(ok: true, changed: false, rev: rev, canUndo: canUndo, entries: nil)
            } else {
                payload = StateResponse(ok: true, changed: true, rev: rev, canUndo: canUndo, entries: dtos)
            }
            let data = try JSONEncoder().encode(payload)
            writeResponse(fd: fd, status: "200 OK", contentType: "application/json; charset=utf-8", body: data)
        } catch {
            writeResponse(fd: fd, status: "500 Internal Server Error", contentType: "application/json; charset=utf-8", body: encodeError("store_read_failed"))
        }
    }

    private func handleGetPrompt(fd: Int32, request: HTTPRequest) {
        let providedToken = request.headers["x-nk-token"] ?? ""
        guard Self.timingSafeEqual(providedToken, apiToken) else {
            writeResponse(fd: fd, status: "403 Forbidden", contentType: "application/json; charset=utf-8", body: encodeError("forbidden"))
            return
        }

        let requestedIDs = (request.queryItems["ids"] ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !requestedIDs.isEmpty else {
            writeResponse(fd: fd, status: "400 Bad Request", contentType: "application/json; charset=utf-8", body: encodeError("missing_id"))
            return
        }

        do {
            let entries = try store.load()
            let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
            let selectedEntries = requestedIDs.compactMap { byID[$0] }
            guard !selectedEntries.isEmpty else {
                writeResponse(fd: fd, status: "404 Not Found", contentType: "application/json; charset=utf-8", body: encodeError("not_found"))
                return
            }
            let cliPath = Bundle.main.url(forResource: "nk_history", withExtension: "py")?.path ?? "tools/nk_history.py"
            let prompt = HistoryStore.agentCardInstruction(for: selectedEntries, cliPath: cliPath, historyPath: store.fileURL.path)
            let data = try JSONEncoder().encode(PromptResponse(ok: true, prompt: prompt))
            writeResponse(fd: fd, status: "200 OK", contentType: "application/json; charset=utf-8", body: data)
        } catch {
            writeResponse(fd: fd, status: "500 Internal Server Error", contentType: "application/json; charset=utf-8", body: encodeError("store_read_failed"))
        }
    }

    private func handlePostAction(fd: Int32, request: HTTPRequest) {
        let providedToken = request.headers["x-nk-token"] ?? ""
        guard Self.timingSafeEqual(providedToken, apiToken) else {
            writeResponse(fd: fd, status: "403 Forbidden", contentType: "application/json; charset=utf-8", body: encodeError("forbidden"))
            return
        }

        guard let actionReq = try? JSONDecoder().decode(ActionRequest.self, from: request.body) else {
            writeResponse(fd: fd, status: "400 Bad Request", contentType: "application/json; charset=utf-8", body: encodeError("invalid_json"))
            return
        }

        var targetIDs = Set((actionReq.ids ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        if let singleID = actionReq.id?.trimmingCharacters(in: .whitespacesAndNewlines), !singleID.isEmpty {
            targetIDs.insert(singleID)
        }

        actionLock.lock()
        defer { actionLock.unlock() }

        do {
            var didChange = false
            switch actionReq.action {
            case "setStatus":
                guard !targetIDs.isEmpty else {
                    writeResponse(fd: fd, status: "400 Bad Request", contentType: "application/json; charset=utf-8", body: encodeError("missing_id"))
                    return
                }
                let rawStatus = (actionReq.status ?? "").lowercased()
                let status: HistoryCardStatus? = switch rawStatus {
                case "pending": .pending
                case "created": .created
                case "skipped", "ignored": .skipped
                default: nil
                }
                guard let status else {
                    writeResponse(fd: fd, status: "400 Bad Request", contentType: "application/json; charset=utf-8", body: encodeError("invalid_status"))
                    return
                }
                let previous = try store.load()
                let wouldChange = previous.contains { targetIDs.contains($0.id) && $0.cardStatus != status }
                if wouldChange {
                    if targetIDs.count == 1, let single = targetIDs.first {
                        try store.updateStatus(id: single, status: status)
                    } else {
                        try store.updateStatus(ids: targetIDs, status: status)
                    }
                    pushUndoSnapshot(previous)
                    didChange = true
                }
            case "delete":
                guard !targetIDs.isEmpty else {
                    writeResponse(fd: fd, status: "400 Bad Request", contentType: "application/json; charset=utf-8", body: encodeError("missing_id"))
                    return
                }
                let previous = try store.load()
                if previous.contains(where: { targetIDs.contains($0.id) }) {
                    try store.remove(ids: targetIDs)
                    pushUndoSnapshot(previous)
                    didChange = true
                }
            case "clearStatus":
                let rawStatus = (actionReq.status ?? "").lowercased()
                let status: HistoryCardStatus? = switch rawStatus {
                case "created": .created
                case "skipped", "ignored": .skipped
                default: nil
                }
                guard let status else {
                    writeResponse(fd: fd, status: "400 Bad Request", contentType: "application/json; charset=utf-8", body: encodeError("invalid_status"))
                    return
                }
                let previous = try store.load()
                if previous.contains(where: { $0.cardStatus == status }) {
                    try store.clear(status: status)
                    pushUndoSnapshot(previous)
                    didChange = true
                }
            case "clearAll":
                let previous = try store.load()
                if !previous.isEmpty {
                    try store.clearAll()
                    pushUndoSnapshot(previous)
                    didChange = true
                }
            case "undo":
                if let snapshot = popUndoSnapshot() {
                    do {
                        try store.replaceAll(snapshot)
                        didChange = true
                    } catch {
                        pushUndoSnapshot(snapshot)
                        throw error
                    }
                }
            default:
                writeResponse(fd: fd, status: "400 Bad Request", contentType: "application/json; charset=utf-8", body: encodeError("unknown_action"))
                return
            }

            let entries = try store.load()
            let (rev, dtos) = try makeStateSnapshot(entries)
            let data = try JSONEncoder().encode(StateResponse(ok: true, changed: didChange, rev: rev, canUndo: hasUndoSnapshot(), entries: dtos))
            writeResponse(fd: fd, status: "200 OK", contentType: "application/json; charset=utf-8", body: data)
        } catch {
            writeResponse(fd: fd, status: "500 Internal Server Error", contentType: "application/json; charset=utf-8", body: encodeError("action_failed"))
        }
    }

    private func makeStateSnapshot(_ entries: [HistoryEntry]) throws -> (rev: String, dtos: [StateEntryDTO]) {
        let dtos = entries.map { entry in
            let resolvedModel: String? = {
                if let m = entry.ankiModel?.trimmingCharacters(in: .whitespacesAndNewlines), !m.isEmpty {
                    return m
                }
                return entry.ankiNoteID != nil ? "Anki" : nil
            }()
            return StateEntryDTO(
                id: entry.id,
                createdAt: entry.createdAt,
                htmlLang: entry.language.htmlLang,
                originalDraft: entry.originalDraft,
                acceptedText: entry.acceptedText,
                highlightedSentenceHTML: entry.highlightedSentenceHTML,
                draftReading: entry.draftReading,
                userIntent: entry.userIntent,
                intentDifference: entry.intentDifference,
                explanation: entry.explanation,
                note: entry.note,
                cardStatus: entry.cardStatus.rawValue,
                ankiModel: resolvedModel,
                ankiDeck: entry.ankiDeck,
                sourceKind: entry.sourceKind.rawValue,
                alternatives: entry.alternatives.map(\.text)
            )
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let canonical = try encoder.encode(dtos)
        let digest = SHA256.hash(data: canonical)
        let rev = digest.map { String(format: "%02x", $0) }.joined()
        return (rev, dtos)
    }

    private struct HTTPRequest {
        let method: String
        let path: String
        let queryItems: [String: String]
        let headers: [String: String]
        let body: Data
    }

    private func readHTTPRequest(from fd: Int32) -> HTTPRequest? {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        let separator = Data("\r\n\r\n".utf8)
        var headerEndRange: Range<Data.Index>?

        while headerEndRange == nil {
            let n = recv(fd, &chunk, chunk.count, 0)
            if n <= 0 {
                return nil
            }
            buffer.append(contentsOf: chunk[..<n])
            headerEndRange = buffer.range(of: separator)
            if buffer.count > Self.maxHeaderBytes && headerEndRange == nil {
                return nil
            }
        }

        guard let headerEnd = headerEndRange,
              let headerText = String(data: buffer[..<headerEnd.lowerBound], encoding: .utf8) else {
            return nil
        }

        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard parts.count >= 2 else { return nil }

        let method = String(parts[0]).uppercased()
        let rawTarget = String(parts[1])
        let components = URLComponents(string: rawTarget)
        let path = components?.path ?? rawTarget
        var queryItems: [String: String] = [:]
        for item in components?.queryItems ?? [] {
            queryItems[item.name] = item.value ?? ""
        }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }

        let contentLength = Int(headers["content-length"] ?? "0") ?? 0
        guard contentLength >= 0, contentLength <= Self.maxBodyBytes else { return nil }

        var body = Data(buffer[headerEnd.upperBound...])
        while body.count < contentLength {
            let remaining = contentLength - body.count
            let n = recv(fd, &chunk, min(chunk.count, remaining), 0)
            if n <= 0 {
                return nil
            }
            body.append(contentsOf: chunk[..<n])
        }
        if body.count > contentLength {
            body = body.prefix(contentLength)
        }

        return HTTPRequest(method: method, path: path, queryItems: queryItems, headers: headers, body: body)
    }

    private func parseCookie(_ cookieHeader: String?, name: String) -> String? {
        guard let cookieHeader else { return nil }
        for part in cookieHeader.split(separator: ";") {
            let pair = part.split(separator: "=", maxSplits: 1)
            guard pair.count == 2 else { continue }
            if pair[0].trimmingCharacters(in: .whitespaces) == name {
                return pair[1].trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    private func encodeError(_ code: String) -> Data {
        (try? JSONEncoder().encode(ErrorResponse(ok: false, error: code))) ?? Data("{\"ok\":false}".utf8)
    }

    private func writeResponse(
        fd: Int32,
        status: String,
        contentType: String,
        extraHeaders: [String] = [],
        body: Data
    ) {
        var headerLines = [
            "HTTP/1.1 \(status)",
            "Content-Type: \(contentType)",
            "Content-Length: \(body.count)",
            "Cache-Control: no-store",
            "Connection: close",
        ]
        headerLines.append(contentsOf: extraHeaders)
        var response = Data((headerLines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        response.append(body)

        response.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            var sent = 0
            while sent < rawBuffer.count {
                let n = send(fd, base.advanced(by: sent), rawBuffer.count - sent, 0)
                if n <= 0 {
                    break
                }
                sent += n
            }
        }
    }
}
#endif
