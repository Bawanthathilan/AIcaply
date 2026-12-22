import AppKit
import ServiceManagement
import UserNotifications

enum Screen { case usage, settings, services, cookie }
enum BarStyle: String, CaseIterable { case percent = "Percent", time = "Time left", both = "Both" }
enum Look: String, CaseIterable { case system = "System", dark = "Dark", light = "Light" }

enum Notify {
    static func allow() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func send(_ title: String, _ body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}

@MainActor
final class Settings: ObservableObject {
    private let store: UserDefaults
    var onChange: () -> Void = {}

    @Published var bar: BarStyle { didSet { save(bar.rawValue, "bar") } }
    @Published var look: Look { didSet { save(look.rawValue, "look") } }
    @Published var pace: Bool { didSet { save(pace, "pace") } }
    @Published var countdown: Bool { didSet { save(countdown, "countdown") } }
    @Published var notify: Bool { didSet { save(notify, "notify"); if notify { Notify.allow() } } }
    @Published var shortcut: Bool { didSet { save(shortcut, "shortcut") } }
    @Published private(set) var login = SMAppService.mainApp.status == .enabled

    init(store: UserDefaults = .standard) {
        self.store = store
        store.register(defaults: ["pace": true, "countdown": true, "notify": true, "shortcut": true])
        bar = BarStyle(rawValue: store.string(forKey: "bar") ?? "") ?? .percent
        look = Look(rawValue: store.string(forKey: "look") ?? "") ?? .system
        pace = store.bool(forKey: "pace")
        countdown = store.bool(forKey: "countdown")
        notify = store.bool(forKey: "notify")
        shortcut = store.bool(forKey: "shortcut")
    }

    private func save(_ value: Any, _ key: String) {
        store.set(value, forKey: key)
        onChange()
    }

    func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("AIcaply: login item change failed: \(error.localizedDescription)")
        }
        // Show what macOS actually did, not what was asked.
        login = SMAppService.mainApp.status == .enabled
    }
}

/// What the popover is showing.
@MainActor
final class Navigation: ObservableObject {
    @Published var tab: Provider = .claude
    @Published var screen: Screen = .usage
}

/// One account: its cookie, latest usage and connection state.
@MainActor
final class UsageModel: ObservableObject {
    @Published var usage: Usage?
    @Published var updatedAt: Date?
    @Published var now = Date()
    @Published var expired = false
    @Published var error: String?
    @Published var loading = false
    @Published var connected = false
    @Published var draft = ""
    @Published var draftError: String?

    let provider: Provider
    let settings: Settings
    let nav: Navigation
    var onChange: () -> Void = {}
    private let api: UsageAPI
    private var cookie: String?
    private var lastTry = Date.distantPast

    init(_ provider: Provider, settings: Settings, nav: Navigation) {
        self.provider = provider
        self.settings = settings
        self.nav = nav
        api = provider.makeAPI()
    }

    /// What the menu bar follows: the session, or the week on plans without one.
    var main: Limit? { usage?.session ?? usage?.week }

    var verdict: Verdict {
        if !connected { return Verdict(title: "Connect \(provider.rawValue)", detail: "Add your \(provider.host) cookie to see your usage.") }
        if expired {
            return Verdict(title: "Your cookie expired", detail: usage == nil
                ? "\(provider.rawValue) signed this session out."
                : "\(provider.rawValue) signed this session out. These are the last numbers we got.")
        }
        if let usage { return Verdict.make(usage, for: provider.product, now: now) }
        return error == nil
            ? Verdict(title: "Checking your usage", detail: "This takes a moment.")
            : Verdict(title: "Can't get your usage", detail: error ?? "")
    }

    func start() {
        cookie = Keychain.read(provider.host)
        connected = cookie != nil
        refresh()
    }

    /// Runs every 30 seconds: moves the clock on and fetches when due.
    func tick() {
        now = Date()
        let reset = main?.resetsAt.map { $0 <= now } ?? false
        if now.timeIntervalSince(lastTry) >= (reset ? 60 : 300) { refresh() }
        onChange()
    }

    func refresh() {
        guard let cookie, !loading, !expired else { return onChange() }
        loading = true
        lastTry = Date()
        Task {
            let result = await fetch(cookie)
            loading = false
            // The cookie may have been replaced or removed while this was running.
            guard cookie == self.cookie else { return refresh() }
            switch result {
            case .success(let usage): apply(usage)
            case .failure(.expired): expired = true
            case .failure(let failure): error = failure.message(provider)
            }
            now = Date()
            onChange()
        }
    }

    func connect() {
        guard !loading else { return }
        guard let candidate = provider.normalize(draft) else {
            draftError = "That isn't a signed-in \(provider.host) cookie. Copy the whole Cookie value."
            return
        }
        loading = true
        draftError = nil
        Task {
            let result = await fetch(candidate)
            loading = false
            switch result {
            case .success(let usage):
                guard Keychain.save(candidate, provider.host) else {
                    draftError = "Couldn't save the cookie in your Keychain."
                    return
                }
                cookie = candidate
                connected = true
                expired = false
                draft = ""
                lastTry = Date()
                now = Date()
                apply(usage)
                nav.screen = .usage
                if settings.notify { Notify.allow() }
            case .failure(let failure):
                draftError = failure.message(provider)
            }
            onChange()
        }
    }

    func disconnect() {
        Keychain.delete(provider.host)
        cookie = nil
        connected = false
        expired = false
        usage = nil
        updatedAt = nil
        error = nil
        draft = ""
        draftError = nil
        UserDefaults.standard.removeObject(forKey: provider.alertKey)
        onChange()
    }

    private func fetch(_ cookie: String) async -> Result<Usage, Failure> {
        do { return .success(try await api.usage(cookie: cookie)) }
        catch { return .failure(error as? Failure ?? .offline) }
    }

    private func apply(_ usage: Usage) {
        self.usage = usage
        updatedAt = Date()
        error = nil
        guard let percent = main?.percent else { return }
        let next = Alerts.next(percent: percent, last: UserDefaults.standard.integer(forKey: provider.alertKey))
        UserDefaults.standard.set(next.remember, forKey: provider.alertKey)
        if next.announce != nil, settings.notify {
            let verdict = Verdict.make(usage, for: provider.product, now: Date())
            Notify.send("\(percent)% of your \(provider.product) \(usage.session?.noun ?? "week") used", verdict.detail)
        }
    }
}
