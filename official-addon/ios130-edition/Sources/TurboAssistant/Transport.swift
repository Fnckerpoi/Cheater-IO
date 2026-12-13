import Foundation
import CoreFoundation

public enum AssistantError: Error, Equatable {
    case invalidConfiguration, invalidResponse, responseTooLarge, timeout, missingTool(String), http(Int)
}

typealias Object = [String: Any]

struct Reply {
    var body: Object
    var session: String?
}

protocol Transport {
    func post(_ request: URLRequest, id: Int?, notification: Bool) async throws -> Reply
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

// The URL loading timeout only bounds inactivity. A stream can keep that timer
// alive indefinitely, so race each request against the remaining wall budget.
struct KBDeadline {
    private let end: TimeInterval
    init(_ seconds: TimeInterval) {
        end = ProcessInfo.processInfo.systemUptime + min(seconds, 86_400)
    }

    func remaining() throws -> TimeInterval {
        try Task.checkCancellation()
        let seconds = end - ProcessInfo.processInfo.systemUptime
        guard seconds.isFinite, seconds > 0 else { throw AssistantError.timeout }
        return seconds
    }

    func post(_ request: URLRequest, via transport: Transport, id: Int? = nil, notification: Bool = false) async throws -> Reply {
        let delay = try remaining()
        return try await withThrowingTaskGroup(of: Reply.self) { tasks in
            defer { tasks.cancelAll() }
            tasks.addTask {
                try Task.checkCancellation()
                return try await transport.post(request, id: id, notification: notification)
            }
            tasks.addTask {
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                throw AssistantError.timeout
            }
            do {
                guard let response = try await tasks.next() else { throw AssistantError.invalidResponse }
                _ = try remaining()
                return response
            } catch {
                try Task.checkCancellation()
                if (error as? URLError)?.code == .timedOut { throw AssistantError.timeout }
                throw error
            }
        }
    }
}

struct Network: Transport {
    let limit = 1_048_576
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    func post(_ request: URLRequest, id: Int?, notification: Bool) async throws -> Reply {
        let (stream, response) = try await Self.session.bytes(for: request)
        return try await withTaskCancellationHandler {
            defer { stream.task.cancel() }
            return try await read(stream, response, id: id, notification: notification)
        } onCancel: {
            stream.task.cancel()
        }
    }

    private func read(_ stream: URLSession.AsyncBytes, _ response: URLResponse, id: Int?, notification: Bool) async throws -> Reply {
        guard let http = response as? HTTPURLResponse else { throw AssistantError.invalidResponse }
        guard (notification ? [200, 202, 204] : [200]).contains(http.statusCode) else {
            throw AssistantError.http(http.statusCode)
        }
        let sessionID = http.value(forHTTPHeaderField: "Mcp-Session-Id")
        if notification { return Reply(body: [:], session: sessionID) }
        guard response.expectedContentLength <= limit else { throw AssistantError.responseTooLarge }
        var data = Data()
        var event = [String]()
        let streaming = response.mimeType?.lowercased() == "text/event-stream"
        var count = 0
        for try await byte in stream {
            count += 1
            guard count <= limit else { throw AssistantError.responseTooLarge }
            if !streaming || byte != 10 { data.append(byte); continue }
            if data.last == 13 { data.removeLast() }
            guard let line = String(data: data, encoding: .utf8) else { throw AssistantError.invalidResponse }
            data.removeAll(keepingCapacity: true)
            if line.hasPrefix("data:") {
                var value = line.dropFirst(5)
                if value.first == " " { value = value.dropFirst() }
                event.append(String(value))
            } else if line.isEmpty && !event.isEmpty {
                let object = try jsonObject(Data(event.joined(separator: "\n").utf8))
                if let id, matches(object["id"], id) { return Reply(body: object, session: sessionID) }
                event.removeAll(keepingCapacity: true)
            }
        }
        guard !streaming else { throw AssistantError.invalidResponse }
        return Reply(body: try jsonObject(data), session: sessionID)
    }
}

func matches(_ value: Any?, _ expected: Int) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
    return n.compare(NSNumber(value: expected)) == .orderedSame
}

func jsonObject(_ data: Data) throws -> Object {
    guard let object = try JSONSerialization.jsonObject(with: data) as? Object else { throw AssistantError.invalidResponse }
    return object
}

public struct ServiceEndpoint {
    public let url: URL
    let token: String

    public init(address: String, token: String, modelEndpoint: Bool) throws {
        let value = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: value), let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.fragment == nil,
              !value.contains("\\"), token.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw AssistantError.invalidConfiguration
        }
        let loopback = ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host.lowercased())
        guard parts.scheme?.lowercased() == "https" || (parts.scheme?.lowercased() == "http" && (modelEndpoint || loopback)) else {
            throw AssistantError.invalidConfiguration
        }
        if modelEndpoint {
            guard parts.query == nil else { throw AssistantError.invalidConfiguration }
            var path = parts.percentEncodedPath
            while path.hasSuffix("/") { path.removeLast() }
            if !path.hasSuffix("/chat/completions") { path += "/chat/completions" }
            parts.percentEncodedPath = path
        }
        guard let url = parts.url else { throw AssistantError.invalidConfiguration }
        self.url = url
        self.token = token
    }

    func request(_ body: Object, timeout: TimeInterval) throws -> URLRequest {
        guard timeout > 0 else { throw AssistantError.timeout }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !token.isEmpty { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        return request
    }
}
