import AppKit
import Carbon
import SwiftUI
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let settings = Settings()
    private let status = StatusModel()
    private let nav = Navigation()
    /// The menu bar number follows Claude.
    private lazy var model = UsageModel(.claude, settings: settings, nav: nav)
    private lazy var chatgpt = UsageModel(.chatgpt, settings: settings, nav: nav)
    private var item: NSStatusItem!
    private let popover = NSPopover()
    private let backdrop = NSView()
    private var hotKey: EventHotKeyRef?
    private var closedAt = Date.distantPast
    private var statusTry = Date.distantPast

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = editMenu()
        UNUserNotificationCenter.current().delegate = self

        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        item.button?.imagePosition = .imageLeading

        let host = NSHostingController(rootView: RootView(nav: nav, claude: model, chatgpt: chatgpt, settings: settings, status: status))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.behavior = .transient
        popover.delegate = self

        model.onChange = { [weak self] in self?.updateItem() }
        settings.onChange = { [weak self] in self?.applySettings() }
        installHotKeyHandler()
        applySettings()
        model.start()
        chatgpt.start()
        checkStatus()
        // First run: show where to add the cookie. The item needs a moment to get its place.
        if !model.connected, !chatgpt.connected { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.toggle() } }

        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.model.tick()
                self?.chatgpt.tick()
                self?.checkStatus()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        // Timers stop during sleep, so catch up straight away.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.model.tick()
                self?.chatgpt.tick()
            }
        }
    }

    private func checkStatus() {
        guard Date().timeIntervalSince(statusTry) >= 300 else { return }
        statusTry = Date()
        status.refresh()
    }

    /// Without a menu, ⌘V and friends do nothing in the cookie field.
    private func editMenu() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let main = NSMenu()
        main.addItem(NSMenuItem())
        let holder = NSMenuItem()
        holder.submenu = edit
        main.addItem(holder)
        return main
    }

    // MARK: Menu bar item

    private func applySettings() {
        switch settings.look {
        case .system: popover.appearance = nil
        case .dark: popover.appearance = NSAppearance(named: .darkAqua)
        case .light: popover.appearance = NSAppearance(named: .aqua)
        }
        setHotKey(settings.shortcut)
        updateItem()
        // Appearance only reaches the backdrop after AppKit has applied it.
        DispatchQueue.main.async { self.paintBackdrop() }
    }

    private func updateItem() {
        guard let button = item?.button else { return }
        let percent = model.main?.percent
        let hot = model.usage.map { Verdict.make($0, now: model.now).tone == .hot } ?? false
        button.image = MenuIcon.image(percent: percent ?? 0, hot: hot, stale: model.expired)
        button.setAccessibilityLabel("Claude usage")

        var text = "–"
        if !model.connected { text = "Connect" } else if model.expired { text = "Reconnect" } else if let percent {
            let left = model.main?.resetsAt.flatMap { $0 > model.now ? Format.countdown(to: $0, now: model.now) : nil }
            switch settings.bar {
            case .percent: text = "\(percent)%"
            case .time: text = left ?? "\(percent)%"
            case .both: text = "\(percent)%" + (left.map { ", " + $0 } ?? "")
            }
        }
        button.attributedTitle = NSAttributedString(string: " " + text, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)])
    }

    @objc private func clicked() {
        guard NSApp.currentEvent?.type == .rightMouseUp else { return toggle() }
        let menu = NSMenu()
        menu.addItem(withTitle: "Refresh", action: #selector(refreshNow), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit AIcaply", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    @objc private func refreshNow() {
        model.refresh()
        chatgpt.refresh()
    }

    // MARK: Popover

    fileprivate func toggle() {
        if popover.isShown { return popover.performClose(nil) }
        // A click on the item first closes the open popover; don't let the same click reopen it.
        guard Date().timeIntervalSince(closedAt) > 0.2, let button = item.button else { return }
        model.now = Date()
        chatgpt.now = Date()
        // Always open on Claude, except when the user left to copy a cookie and is coming back to paste it.
        if nav.screen != .cookie {
            nav.tab = .claude
            nav.screen = model.connected || chatgpt.connected ? .usage : .cookie
        }
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        paintBackdrop()
    }

    /// Paints the popover's frame, arrow included, in the same colour as the content.
    private func paintBackdrop() {
        guard let frame = popover.contentViewController?.view.superview else { return }
        if backdrop.superview !== frame {
            backdrop.frame = frame.bounds
            backdrop.autoresizingMask = [.width, .height]
            backdrop.wantsLayer = true
            frame.addSubview(backdrop, positioned: .below, relativeTo: popover.contentViewController?.view)
        }
        let dark = frame.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        backdrop.layer?.backgroundColor = NSColor(dark ? Theme.dark.bg : Theme.light.bg).cgColor
    }

    func popoverDidClose(_ notification: Notification) {
        closedAt = Date()
        // Don't leave a pasted cookie sitting in the field.
        for account in [model, chatgpt] where !account.loading { account.draft = "" }
    }

    // MARK: ⌘U

    private func installHotKeyHandler() {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, pointer in
            guard let pointer else { return noErr }
            let app = Unmanaged<AppDelegate>.fromOpaque(pointer).takeUnretainedValue()
            DispatchQueue.main.async { app.toggle() }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    private func setHotKey(_ on: Bool) {
        if on, hotKey == nil {
            let id = EventHotKeyID(signature: 0x436C5375, id: 1)
            RegisterEventHotKey(UInt32(kVK_ANSI_U), UInt32(cmdKey), id, GetApplicationEventTarget(), 0, &hotKey)
        } else if !on, let key = hotKey {
            UnregisterEventHotKey(key)
            hotKey = nil
        }
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .sound])
    }
}

enum MenuIcon {
    /// A small tank that fills with usage.
    static func image(percent: Int, hot: Bool, stale: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 15, height: 14), flipped: false) { box in
            let tank = NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3)
            NSColor.labelColor.withAlphaComponent(0.28).setFill()
            tank.fill()
            tank.addClip()
            let color: NSColor = stale ? .secondaryLabelColor : hot ? .systemOrange : .systemGreen
            color.setFill()
            NSRect(x: 0, y: 0, width: box.width, height: box.height * CGFloat(min(percent, 100)) / 100).fill()
            return true
        }
        image.isTemplate = false
        return image
    }
}

#if !SNAPSHOT
@main
enum Main {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
#endif
