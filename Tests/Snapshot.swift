import SwiftUI

// Draws every screen with sample data to PNG files. No network, cookie or Keychain.
@main
enum Snapshot {
    @MainActor static func main() {
        _ = NSApplication.shared
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        let store = UserDefaults(suiteName: "claudesub.snapshot")!
        store.removePersistentDomain(forName: "claudesub.snapshot")
        let left = 2 * 3600 + 40 * 60.0

        func shot(_ name: String, _ screen: Screen = .usage, dark: Bool = true, session: Int? = 30, week: Int = 5,
                  models: [ModelLimit] = [], expired: Bool = false, down: Bool = false,
                  tab: Provider = .claude, chatgpt other: Usage? = nil) {
            let settings = Settings(store: store)
            let nav = Navigation()
            nav.tab = tab
            nav.screen = screen
            let model = UsageModel(.claude, settings: settings, nav: nav)
            let chatgpt = UsageModel(tab == .gemini ? .gemini : .chatgpt, settings: settings, nav: nav)
            let accounts = [model, chatgpt] + (tab == .gemini ? [] : [UsageModel(.gemini, settings: settings, nav: nav)])
            let now = Date()
            model.connected = true
            model.expired = expired
            model.now = now
            model.updatedAt = now
            model.usage = Usage(session: session.map { Limit(percent: $0, resetsAt: now.addingTimeInterval(left)) },
                                week: Limit(percent: week, resetsAt: now.addingTimeInterval(145 * 3600)), models: models)
            chatgpt.now = now
            chatgpt.updatedAt = now
            chatgpt.usage = other
            chatgpt.connected = other != nil
            model.usage?.grants = ResetGrants(count: 1, expiresAt: now.addingTimeInterval(62 * 3600))
            let status = StatusModel()
            status.services = ["claude.ai", "Claude Console (platform.claude.com)", "Claude API (api.anthropic.com)", "Claude Code", "Claude Cowork", "Claude for Government"]
                .map { Service(id: $0, name: $0, status: down && $0 == "Claude Code" ? "partial_outage" : "operational") }
            status.tracked = Set(status.services.map(\.id).dropLast())

            let view = NSHostingView(rootView: RootView(nav: nav, accounts: accounts, settings: settings, status: status))
            view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = view
            window.setContentSize(view.fittingSize)
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: image)
            try! image.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png"))
        }
        shot("1-calm")
        shot("2-fast", session: 72, week: 11, models: [.init(name: "Sonnet", percent: 8), .init(name: "Fable", percent: 21)], down: true)
        shot("3-light", dark: false)
        shot("4-settings", .settings)
        shot("5-cookie", .cookie)
        shot("6-expired", expired: true)
        shot("7-services", .services, dark: false)
        shot("8-week-only", dark: false, session: nil, week: 40)
        let now = Date()
        func limit(_ percent: Int, _ hours: Double, _ length: TimeInterval) -> Limit { Limit(percent: percent, resetsAt: now.addingTimeInterval(hours * 3600), length: length) }
        shot("9-chatgpt-pro", tab: .chatgpt, chatgpt: Usage(session: limit(18, 3.2, Window.session), week: limit(41, 60, Window.week), plan: "Pro"))
        shot("a-chatgpt-free", dark: false, tab: .chatgpt, chatgpt: Usage(session: limit(35, 400, 30 * 86400), plan: "Free", features: [.init(name: "Images", left: 3), .init(name: "File uploads", left: 2)]))
        shot("b-chatgpt-connect", tab: .chatgpt)
        shot("c-chatgpt-cookie", .cookie, tab: .chatgpt)
        shot("d-gemini", tab: .gemini, chatgpt: Usage(session: limit(24, 2.5, Window.session), week: limit(38, 72, Window.week), plan: "Pro"))
        shot("e-gemini-cookie", .cookie, tab: .gemini)
    }
}
