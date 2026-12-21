import Foundation
import CryptoKit

enum AAError: Error, LocalizedError {
    case invalidResponse, invalidTarget, authorization, storage, http(Int, String), invalidTask, alias
    case responseTooLarge, invalidHistory, invalidJSON

    var errorDescription: String? {
        switch self {
        case .responseTooLarge: return "FPS-Agent 响应过大，已停止读取。"
        case .invalidHistory: return "FPS-Agent 历史记录列表缺失或格式不正确。"
        case .invalidJSON: return "FPS-Agent 响应不是有效的 JSON 对象。"
        case .invalidResponse: return "FPS-Agent 返回的数据不完整，请刷新。"
        case .invalidTarget: return "绑定已失效或运行时不可用，请刷新并核对配置。"
        case .authorization, .http(401, _): return "FPS-Agent 授权失效或已取消，请重新登录。"
        case .storage: return "无法访问本机钥匙串，未保存修改。"
        case .http(409, _): return "会话忙碌或需要接管，请在电脑端核对。"
        case .http(let status, _): return "FPS-Agent 请求失败（HTTP \(status)）。"
        case .invalidTask: return "请发送 2 至 500 字的单行任务，避免包含密钥。"
        case .alias: return "别名须唯一，最多 32 字、8 个目标，请勿使用分隔符。"
        }
    }
}

extension Data {
    var aaBase64: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

struct AAOAuth {
    static let origin = "https://web.agents-anywhere.com"
    static let redirect = "agents-anywhere://oauth/callback"
    static let client = "agents-anywhere-mobile"
    let state = random(), verifier = random()
    let started = Date()
    private var consumed = false

    private static func random() -> String {
        Data((0..<32).map { _ in UInt8.random(in: .min ... .max) }).aaBase64
    }

    private static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
    }

    var url: URL {
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).aaBase64
        let query = "response_type=code&client_id=\(Self.client)&redirect_uri=\(Self.encode(Self.redirect))"
            + "&code_challenge=\(challenge)&code_challenge_method=S256&state=\(state)"
        return URL(string: Self.origin + "/#/mobile-oauth?" + query)!
    }

    mutating func consume(_ url: URL, now: Date = Date()) throws -> Data {
        guard !consumed, (0...300).contains(now.timeIntervalSince(started)), url.absoluteString.count <= 8192,
              url.absoluteString.hasPrefix(Self.redirect + "?"), url.fragment == nil,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              items.count == 2, items.first(where: { $0.name == "state" })?.value == state,
              let code = items.first(where: { $0.name == "code" })?.value, (1...2048).contains(code.count),
              code.rangeOfCharacter(from: .controlCharacters) == nil else { throw AAError.authorization }
        consumed = true
        let form = "grant_type=authorization_code&client_id=\(Self.client)&redirect_uri=\(Self.encode(Self.redirect))"
            + "&code=\(Self.encode(code))&code_verifier=\(verifier)"
        return Data(form.utf8)
    }
}

private final class AANoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct AAClient {
    var send: (URLRequest) async throws -> Object = AAClient.network

    private static func network(_ request: URLRequest) async throws -> Object {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 25
        let session = URLSession(configuration: config, delegate: AANoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (stream, response) = try await session.bytes(for: request)
        let limit = request.url?.path == "/api/v2/oauth/token" ? 65536 : 1048576
        guard let http = response as? HTTPURLResponse else { throw AAError.invalidResponse }
        let oversized: AAError = (200...202).contains(http.statusCode) ? .responseTooLarge : .http(http.statusCode, "")
        guard response.expectedContentLength <= limit else { throw oversized }
        var data = Data()
        for try await byte in stream {
            guard data.count < limit else { throw oversized }
            data.append(byte)
        }
        let json = try? jsonObject(data)
        guard (200...202).contains(http.statusCode) else {
            let detail = json?["detail"] as? Object
            let code = detail?["code"] ?? detail?["message"] ?? json?["code"] ?? json?["detail"]
            throw AAError.http(http.statusCode, code as? String ?? "")
        }
        guard let json else { throw AAError.invalidJSON }
        return json
    }

    func request(_ path: String, token: String, body: Object? = nil, form: Data? = nil) async throws -> Object {
        try Task.checkCancellation()
        guard let url = URL(string: AAOAuth.origin + "/api/v2/" + path),
              token.rangeOfCharacter(from: .controlCharacters) == nil else { throw AAError.authorization }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !token.isEmpty { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if body != nil || form != nil {
            request.httpMethod = "POST"
            request.httpBody = try form ?? JSONSerialization.data(withJSONObject: body ?? [:])
            request.setValue(form == nil ? "application/json" : "application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        }
        let result = try await send(request)
        return result["data"] as? Object ?? result
    }

    func authenticate(_ form: Data) async throws -> AAAccount {
        let response = try await request("oauth/token", token: "", form: form)
        guard response["token_type"] as? String == "Bearer", let token = response["access_token"] as? String,
              !token.isEmpty else { throw AAError.authorization }
        let me = try await request("auth/me", token: token)
        guard let user = me["userId"] as? String, !user.isEmpty else { throw AAError.authorization }
        return AAAccount(user: user, token: token)
    }
}
