import Foundation

enum Provider: String, CaseIterable, Identifiable {
    case claude = "Claude", chatgpt = "ChatGPT"
    var id: String { rawValue }

    /// Also the Keychain account name and the only host the cookie is sent to.
    var host: String { self == .claude ? "claude.ai" : "chatgpt.com" }
    /// What the limits are for: ChatGPT reports them for Codex, not for text chat.
    var product: String { self == .claude ? "Claude" : "Codex" }
    var alertKey: String { self == .claude ? "lastAlert" : "lastAlert.chatgpt" }

    func normalize(_ raw: String) -> String? {
        self == .claude ? Cookie.normalize(raw) : Cookie.normalizeChatGPT(raw)
    }

    func makeAPI() -> UsageAPI { self == .claude ? ClaudeAPI() : ChatGPTAPI() }
}

protocol UsageAPI: AnyObject {
    func usage(cookie: String) async throws -> Usage
}

enum Failure: Error, Equatable {
    case expired, offline, server(Int), format

    func message(_ provider: Provider) -> String {
        switch self {
        case .expired: return "\(provider.rawValue) didn't accept this cookie. Copy a fresh one and try again."
        case .offline: return "Couldn't reach \(provider.host). Check your connection."
        case .server(let code): return "\(provider.host) answered with an error (\(code)). Try again in a few minutes."
        case .format: return "\(provider.rawValue) changed its usage format, so the app needs an update."
        }
    }
}

/// Sends requests to one host only. Nothing here logs a cookie, token or response.
final class Web: NSObject, URLSessionTaskDelegate {
    private let host: String
    init(host: String) { self.host = host }

    private lazy var session: URLSession = {
        // Ephemeral and cookie-free: only the headers set below are ever sent, nothing is kept on disk.
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.timeoutIntervalForRequest = 20
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    /// Never follow a redirect, so the cookie can't leave the host.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func load(_ path: String, cookie: String, headers: [String: String] = [:], post body: [String: Any]? = nil) async throws -> Data {
        var request = URLRequest(url: URL(string: "https://\(host)\(path)")!)
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("https://\(host)/", forHTTPHeaderField: "Referer")
        // Same browser name ClaudeUsageBar sends.
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }

        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request) } catch { throw Failure.offline }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        // A web page instead of JSON is a block or an outage, not a bad cookie.
        let isJSON = response.mimeType?.contains("json") == true
        switch code {
        case 200 where isJSON: return data
        case 401, 300..<400: throw Failure.expired
        case 403 where isJSON: throw Failure.expired
        default: throw Failure.server(code)
        }
    }
}

/// The private addresses behind claude.ai's usage page. They can change without notice.
final class ClaudeAPI: UsageAPI {
    private let web = Web(host: Provider.claude.host)

    func usage(cookie: String) async throws -> Usage {
        let base = "/api/organizations/\(try await organization(cookie: cookie))/usage"
        guard var usage = Parser.usage(try await web.load(base, cookie: cookie)) else { throw Failure.format }
        // Limit resets are an extra: usage still shows if this one fails.
        let extra = try? await web.load(base + "?cedar_ember=1&skip_spend=1", cookie: cookie)
        usage.grants = extra.flatMap { Parser.grants($0, now: Date()) }
        return usage
    }

    private func organization(cookie: String) async throws -> String {
        if let id = Cookie.organization(in: cookie) { return id }
        let data = try await web.load("/api/bootstrap", cookie: cookie)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = (json["account"] as? [String: Any])?["lastActiveOrgId"] as? String,
              UUID(uuidString: id) != nil else { throw Failure.expired } // signed out: there is no account
        return id
    }
}

/// The private addresses chatgpt.com and Codex use for the same numbers. They can change without notice.
final class ChatGPTAPI: UsageAPI {
    private let web = Web(host: Provider.chatgpt.host)

    func usage(cookie: String) async throws -> Usage {
        // The cookie is swapped for a short-lived token, which stays in memory for this fetch only.
        let session = try await web.load("/api/auth/session", cookie: cookie)
        guard let json = try? JSONSerialization.jsonObject(with: session) as? [String: Any],
              let token = json["accessToken"] as? String else { throw Failure.expired } // signed out: an empty reply
        var headers = ["Authorization": "Bearer " + token]
        if let id = (json["account"] as? [String: Any])?["id"] as? String, UUID(uuidString: id) != nil {
            headers["ChatGPT-Account-Id"] = id
        }
        guard var usage = Parser.chatGPT(try await web.load("/backend-api/wham/usage", cookie: cookie, headers: headers)) else {
            throw Failure.format
        }
        // What chatgpt.com asks when it opens. It starts no chat, and usage still shows if it fails.
        let features = try? await web.load("/backend-api/conversation/init", cookie: cookie, headers: headers,
                                           post: ["timezone_offset_min": -TimeZone.current.secondsFromGMT() / 60])
        usage.features = features.map(Parser.features) ?? []
        return usage
    }
}
