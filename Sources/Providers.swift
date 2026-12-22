import Foundation

extension Provider {
    func makeAPI() -> UsageAPI {
        switch self {
        case .claude: return ClaudeAPI()
        case .chatgpt: return ChatGPTAPI()
        case .gemini: return GeminiAPI()
        }
    }
}

protocol UsageAPI: AnyObject {
    func usage(cookie: String) async throws -> Usage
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
        let location = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Location") ?? ""
        if location.contains("google.com/sorry") { throw Failure.verify }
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

/// The private address behind gemini.google.com/usage. It can change without notice.
final class GeminiAPI: UsageAPI {
    private let web = Web(host: Provider.gemini.host)
    /// Names the page's own saved query, "UsagePageQuery".
    private static let signature = "2/5lDNmBrHIZkSoin7wYb4bP/STTnKMgWgTsrorauoKeg="
    private static let variables = #"{"g1Request":{"entrypoints":["GEMINI_USAGE_SETTINGS_UPGRADE_BANNER"]},"workspaceRequest":{"recommendationsForSurfaceRequests":[]},"includeUsageLimits":true}"#

    func usage(cookie: String) async throws -> Usage {
        let safe = CharacterSet.alphanumerics
        let query = "?query_signature=" + Self.signature.addingPercentEncoding(withAllowedCharacters: safe)!
            + "&variables=" + Self.variables.addingPercentEncoding(withAllowedCharacters: safe)!
        // A browser can be signed in to several Google accounts, and the first may not have Gemini.
        for account in ["", "/u/1", "/u/2", "/u/3"] {
            let data: Data
            do {
                data = try await web.load(account + "/_/BardChatUi/graphql/schemas/GEMINI_WEB_GRAPHQL/executeQuery" + query,
                                          cookie: cookie, headers: ["Referer": "https://gemini.google.com/usage"])
            } catch Failure.server(200) { throw Failure.expired } // the sign-in page
            if let usage = try Parser.gemini(data) { return usage }
        }
        throw Failure.expired
    }
}
