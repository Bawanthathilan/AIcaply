import Foundation

// Pure data and rules: no UI, network or storage, so Tests/main.swift can cover it.
// The response shapes come from ClaudeUsageBar (MIT, see LICENSE).

enum Provider: String, CaseIterable, Identifiable {
    case claude = "Claude", chatgpt = "ChatGPT", gemini = "Gemini"
    var id: String { rawValue }

    /// Also the Keychain account name and the only host the cookie is sent to.
    var host: String {
        switch self {
        case .claude: return "claude.ai"
        case .chatgpt: return "chatgpt.com"
        case .gemini: return "gemini.google.com"
        }
    }
    /// What the limits are for: ChatGPT reports them for Codex, not for text chat.
    var product: String { self == .chatgpt ? "Codex" : rawValue }
    var alertKey: String { self == .claude ? "lastAlert" : "lastAlert.\(rawValue.lowercased())" }

    func normalize(_ raw: String) -> String? {
        switch self {
        case .claude: return Cookie.normalize(raw)
        case .chatgpt: return Cookie.normalizeChatGPT(raw)
        case .gemini: return Cookie.normalizeGemini(raw)
        }
    }
}

enum Failure: Error, Equatable {
    case expired, offline, server(Int), format, verify

    func message(_ provider: Provider) -> String {
        switch self {
        case .expired: return "\(provider.rawValue) didn't accept this cookie. Copy a fresh one and try again."
        case .offline: return "Couldn't reach \(provider.host). Check your connection."
        case .server(let code): return "\(provider.host) answered with an error (\(code)). Try again in a few minutes."
        case .format: return "\(provider.rawValue) changed its usage format, so the app needs an update."
        case .verify: return "Google wants to check it's you. Open gemini.google.com/usage in your browser, then refresh."
        }
    }
}

struct Limit: Equatable {
    var percent: Int
    var resetsAt: Date?
    var length: TimeInterval = Window.session

    /// ChatGPT can also report other lengths, such as a month on some plans.
    var noun: String { length <= 86400 ? "session" : length == Window.week ? "week" : length < 28 * 86400 ? "period" : "month" }
}

/// Uses left of a feature, such as images.
struct Feature: Equatable, Identifiable {
    var name: String
    var left: Int
    var id: String { name }
}

struct ModelLimit: Equatable, Identifiable {
    var name: String
    var percent: Int
    var id: String { name }
}

struct Usage: Equatable {
    /// The main limit that isn't weekly. nil when the plan has none.
    var session: Limit?
    var week: Limit?
    var models: [ModelLimit] = []
    var grants: ResetGrants?
    var plan: String?
    var features: [Feature] = []
}

struct ResetGrants: Equatable {
    var count: Int
    var expiresAt: Date
}

enum Window {
    static let session: TimeInterval = 5 * 3600
    static let week: TimeInterval = 7 * 24 * 3600

    /// How far into the window we are (0...1), or nil when that can't be known.
    static func elapsed(resetsAt: Date?, length: TimeInterval, now: Date) -> Double? {
        guard let resetsAt, now < resetsAt else { return nil }
        let gone = 1 - resetsAt.timeIntervalSince(now) / length
        return gone >= 0 ? gone : nil
    }
}

enum Parser {
    static func date(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        // Claude leaves out the fraction when it is zero, so accept both forms.
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }

    private static func percent(_ value: Any?) -> Int? {
        guard let number = (value as? NSNumber)?.doubleValue, number.isFinite else { return nil }
        return Int(min(max(number, 0), 999))
    }

    private static func limit(_ value: Any?, _ length: TimeInterval) -> Limit? {
        guard let object = value as? [String: Any], let used = percent(object["utilization"]) else { return nil }
        return Limit(percent: used, resetsAt: date(object["resets_at"]), length: length)
    }

    /// nil when the response has neither limit, which means its format changed.
    static func usage(_ data: Data) -> Usage? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var usage = Usage(session: limit(json["five_hour"], Window.session), week: limit(json["seven_day"], Window.week))
        guard usage.session != nil || usage.week != nil else { return nil }

        if let sonnet = limit(json["seven_day_sonnet"], Window.week) {
            usage.models.append(ModelLimit(name: "Sonnet", percent: sonnet.percent))
        }
        for entry in json["limits"] as? [[String: Any]] ?? [] {
            guard let model = (entry["scope"] as? [String: Any])?["model"] as? [String: Any],
                  let name = model["display_name"] as? String,
                  let used = percent(entry["percent"]),
                  !usage.models.contains(where: { $0.name == name }) else { continue }
            usage.models.append(ModelLimit(name: name, percent: used))
        }
        usage.models.removeAll { $0.percent == 0 }
        return usage
    }

    /// Limit resets that can still be used: not paused and inside their dates.
    static func grants(_ data: Data, now: Date) -> ResetGrants? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ember = json["cedar_ember"] as? [String: Any],
              ember["eligible"] as? Bool == true else { return nil }
        var count = 0
        var soonest = Date.distantFuture
        for grant in ember["grants"] as? [[String: Any]] ?? [] {
            guard let left = grant["resets_left"] as? Int, left > 0,
                  grant["paused"] as? Bool != true,
                  let end = date(grant["ends_at"]), end > now else { continue }
            if let start = date(grant["starts_at"]), start > now { continue }
            count += left
            soonest = min(soonest, end)
        }
        return count > 0 ? ResetGrants(count: count, expiresAt: soonest) : nil
    }
}

extension Parser {
    /// The reply Codex reads. Which window is which goes by length, since their order varies by plan.
    static func chatGPT(_ data: Data) -> Usage? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let plan = json["plan_type"] as? String else { return nil }
        var usage = Usage(plan: planName(plan))
        for limit in windows(json["rate_limit"]).sorted(by: { $0.length < $1.length }) {
            if limit.length == Window.week { usage.week = limit } else if usage.session == nil { usage.session = limit }
        }
        for extra in json["additional_rate_limits"] as? [[String: Any]] ?? [] {
            guard let name = extra["limit_name"] as? String,
                  let used = windows(extra["rate_limit"]).map(\.percent).max(), used > 0,
                  !usage.models.contains(where: { $0.name == name }) else { continue }
            usage.models.append(ModelLimit(name: name, percent: used))
        }
        return usage
    }

    private static func windows(_ value: Any?) -> [Limit] {
        let details = value as? [String: Any]
        return ["primary_window", "secondary_window"].compactMap { key in
            guard let window = details?[key] as? [String: Any], let used = percent(window["used_percent"]),
                  let length = (window["limit_window_seconds"] as? NSNumber)?.doubleValue, length > 0 else { return nil }
            let reset = (window["reset_at"] as? NSNumber)?.doubleValue ?? 0
            return Limit(percent: used, resetsAt: reset > 0 ? Date(timeIntervalSince1970: reset) : nil, length: length)
        }
    }

    private static func planName(_ raw: String) -> String {
        raw == "prolite" ? "Pro Lite" : raw.replacingOccurrences(of: "_", with: " ").capitalized
    }

    /// Undocumented, so anything unexpected is skipped.
    static func features(_ data: Data) -> [Feature] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        let names = ["image_gen": "Images", "file_upload": "File uploads", "deep_research": "Deep research"]
        var found: [Feature] = []
        for entry in json["limits_progress"] as? [[String: Any]] ?? [] {
            guard let key = entry["feature_name"] as? String, let left = entry["remaining"] as? Int, left >= 0 else { continue }
            let plain = key.replacingOccurrences(of: "_", with: " ")
            let name = names[key] ?? plain.prefix(1).uppercased() + plain.dropFirst()
            if !found.contains(where: { $0.name == name }) { found.append(Feature(name: name, left: left)) }
        }
        return Array(found.prefix(5))
    }
}

extension Parser {
    /// nil when Google refuses this account, which is also how it answers a signed-out cookie.
    static func gemini(_ data: Data) throws -> Usage? {
        // Google puts )]}' before its JSON.
        let text = String(decoding: data, as: UTF8.self)
        let body = text.hasPrefix(")]}'") ? String(text.dropFirst(4)) : text
        guard let chunks = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [[String: Any]] else { throw Failure.format }

        var refused = false
        for chunk in chunks {
            guard let fields = chunk["data"] as? [String: Any], let raw = fields["viewer"] else { continue }
            guard let viewer = raw as? [String: Any] else { refused = true; continue }
            let limits = viewer["if_can_see_usage_limits"]
            let rpcs = (limits as? [String: Any])?["rpcs"] ?? viewer["rpcs"]
            let info = (rpcs as? [String: Any])?["getUsageInfo"]
            if let info = info as? [String: Any] {
                guard let pools = info["pools"] as? [[String: Any]] else { throw Failure.format }
                func limit(_ type: String, _ length: TimeInterval) -> Limit? {
                    guard let pool = pools.first(where: { $0["poolType"] as? String == type }),
                          let used = (pool["percentageUsed"] as? NSNumber)?.doubleValue, used.isFinite, used >= 0 else { return nil }
                    // A fraction. Rounded down, so 99.6% isn't shown as used up.
                    return Limit(percent: min(100, Int(used * 100 + 0.000001)),
                                 resetsAt: date((pool["gxu"] as? [String: Any])?["windowRefreshesAt"]), length: length)
                }
                return Usage(session: limit("GXU_FIVE_HOURLY", Window.session), week: limit("GXU_WEEKLY", Window.week),
                             plan: info["subscriptionTier"] as? String == "TIER1" ? "Pro" : nil)
            }
            // Codes 7 and 16 mean "not allowed" and "not signed in".
            if limits is NSNull || info is NSNull {
                let codes = (chunk["errors"] as? [[String: Any]] ?? []).compactMap {
                    (($0["extensions"] as? [String: Any])?["status"] as? [String: Any])?["code"] as? Int
                }
                if codes.contains(where: { $0 == 7 || $0 == 16 }) { refused = true }
            }
        }
        if refused { return nil }
        throw Failure.format
    }
}

enum Cookie {
    static func normalizeGemini(_ raw: String) -> String? {
        let text = clean(raw)
        return value("__Secure-1PSID", in: text) == nil ? nil : text
    }

    private static func clean(_ raw: String) -> String {
        let text = raw.components(separatedBy: .newlines).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        return text.lowercased().hasPrefix("cookie:") ? String(text.dropFirst(7)).trimmingCharacters(in: .whitespaces) : text
    }

    /// Long ChatGPT session cookies are split into numbered parts: name.0, name.1.
    static func normalizeChatGPT(_ raw: String) -> String? {
        let text = clean(raw), name = "__Secure-next-auth.session-token"
        return value(name, in: text) ?? value(name + ".0", in: text) == nil ? nil : text
    }

    /// Accepts the whole header value, with or without "Cookie:", or a bare sessionKey.
    static func normalize(_ raw: String) -> String? {
        var text = clean(raw)
        if text.hasPrefix("sk-ant-") { text = "sessionKey=" + text }
        return value("sessionKey", in: text) == nil ? nil : text
    }

    static func value(_ name: String, in cookie: String) -> String? {
        for part in cookie.split(separator: ";") {
            let pair = part.trimmingCharacters(in: .whitespaces)
            if pair.hasPrefix(name + "=") {
                let value = String(pair.dropFirst(name.count + 1))
                return value.isEmpty ? nil : value
            }
        }
        return nil
    }

    /// The id goes into a URL path, so only a real UUID is accepted.
    static func organization(in cookie: String) -> String? {
        value("lastActiveOrg", in: cookie).flatMap { UUID(uuidString: $0) == nil ? nil : $0 }
    }
}

enum Format {
    static func countdown(to date: Date, now: Date) -> String {
        let minutes = Int(date.timeIntervalSince(now) / 60)
        if minutes < 1 { return "under 1m" }
        let (days, hours, rest) = (minutes / 1440, minutes / 60 % 24, minutes % 60)
        if days > 0 { return hours > 0 ? "\(days)d \(hours)h" : "\(days)d" }
        if hours > 0 { return rest > 0 ? "\(hours)h \(rest)m" : "\(hours)h" }
        return "\(rest)m"
    }

    static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    /// Adds the weekday once the time alone would be ambiguous.
    static func clock(_ date: Date, now: Date) -> String {
        let away = date.timeIntervalSince(now)
        if away < 20 * 3600 { return time(date) }
        return away < 6.5 * 86400 ? date.formatted(.dateTime.weekday(.abbreviated)) + " " + time(date) : day(date)
    }

    static func day(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day())
    }
}

struct Verdict: Equatable {
    enum Tone { case fine, hot }
    var title: String
    var detail: String
    var tone: Tone = .fine

    static func make(_ usage: Usage, for product: String = "Claude", now: Date) -> Verdict {
        guard usage.session != nil || usage.week != nil else {
            return Verdict(title: "No limits right now", detail: "\(product) isn't reporting a usage limit for this account.")
        }
        if let week = usage.week, week.percent >= 100 {
            return Verdict(title: "Weekly limit reached", detail: again(product, week.resetsAt, now), tone: .hot)
        }
        if let session = usage.session, session.percent >= 100 {
            return Verdict(title: "\(session.noun.capitalized) limit reached", detail: again(product, session.resetsAt, now), tone: .hot)
        }
        // A pace from the first few minutes swings wildly, so wait for some of the window to pass.
        if let session = usage.session, session.percent >= 10,
           let hit = limitHit(session, session.length, minimum: 0.05, now) {
            return Verdict(title: "Going fast", detail: "At this pace you'll hit the limit around \(Format.clock(hit.at, now: now)), \(hit.early) before it resets.", tone: .hot)
        }
        if let session = usage.session, session.percent >= 90 {
            return Verdict(title: "Almost out", detail: "\(100 - session.percent)% of this \(session.noun) is left.", tone: .hot)
        }
        if let week = usage.week, week.percent >= 10,
           let hit = limitHit(week, Window.week, minimum: 0.1, now) {
            return Verdict(title: "Week is going fast", detail: "At this pace you'll hit the weekly limit around \(Format.clock(hit.at, now: now)), \(hit.early) before it resets.", tone: .hot)
        }
        guard let session = usage.session else {
            return Verdict(title: "Plenty of room", detail: "\(usage.week?.percent ?? 0)% of this week's limit is used.")
        }
        guard let gone = Window.elapsed(resetsAt: session.resetsAt, length: session.length, now: now) else {
            return Verdict(title: "Ready when you are", detail: "Your next \(product == "Codex" ? "Codex task" : "message") starts a new \(session.noun).")
        }
        guard gone >= 0.05 else {
            return Verdict(title: "Just getting started", detail: "This \(session.noun) has only just begun.")
        }
        let projected = min(99, Int((Double(session.percent) / gone).rounded()))
        return Verdict(title: projected >= 80 ? "On track" : "Plenty of room",
                       detail: "At this pace you'll use about \(projected)% before the \(session.noun) resets.")
    }

    private static func again(_ product: String, _ date: Date?, _ now: Date) -> String {
        date.map { "You can use \(product) again at \(Format.clock($0, now: now))." } ?? "Waiting for it to reset."
    }

    private static func limitHit(_ limit: Limit, _ length: TimeInterval, minimum: Double, _ now: Date) -> (at: Date, early: String)? {
        guard let reset = limit.resetsAt,
              let gone = Window.elapsed(resetsAt: reset, length: length, now: now),
              gone >= minimum, Double(limit.percent) / gone > 100 else { return nil }
        let at = now.addingTimeInterval(gone * length * Double(100 - limit.percent) / Double(limit.percent))
        return (at, Format.countdown(to: reset, now: at).replacingOccurrences(of: " ", with: "\u{a0}"))
    }
}

enum Alerts {
    static let steps = [25, 50, 75, 90]

    /// Returns the step to announce, if any, and the step to remember for next time.
    static func next(percent: Int, last: Int) -> (announce: Int?, remember: Int) {
        let reached = steps.last { $0 <= percent } ?? 0
        return (reached > last ? reached : nil, reached)
    }
}
