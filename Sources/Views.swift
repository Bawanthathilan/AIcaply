import SwiftUI

struct Theme {
    let bg, ink, muted, line, edge, off, well, button, selected, fine, good, hot, knob: Color

    static let dark = Theme(bg: .init(hex: 0x1B1E22), ink: .init(hex: 0xF2F4F6), muted: .init(hex: 0xA5AEB8), line: .init(hex: 0x30353B),
                            edge: .init(hex: 0x6B7580), off: .init(hex: 0x3A4048), well: .init(hex: 0x121417), button: .init(hex: 0x30353B),
                            selected: .init(hex: 0x3A4048), fine: .init(hex: 0x7CC4FF), good: .init(hex: 0x5FD08A), hot: .init(hex: 0xFFB454), knob: .init(hex: 0x10151A))
    static let light = Theme(bg: .init(hex: 0xFBFCFD), ink: .init(hex: 0x15191E), muted: .init(hex: 0x56616D), line: .init(hex: 0xDFE4E9),
                             edge: .init(hex: 0x8A95A1), off: .init(hex: 0xD3DAE1), well: .init(hex: 0xE8ECF0), button: .init(hex: 0xE8ECF0),
                             selected: .white, fine: .init(hex: 0x0B6BCB), good: .init(hex: 0x1A7F45), hot: .init(hex: 0xB95000), knob: .white)
}

struct RootView: View {
    @ObservedObject var nav: Navigation
    let accounts: [UsageModel]
    @ObservedObject var settings: Settings
    @ObservedObject var status: StatusModel
    @Environment(\.colorScheme) var scheme

    var theme: Theme { scheme == .dark ? .dark : .light }

    var body: some View {
        let model = accounts.first { $0.provider == nav.tab } ?? accounts[0]
        Group {
            switch nav.screen {
            case .usage:
                VStack(spacing: 20) {
                    TopBar(nav: nav, theme: theme)
                    UsageScreen(nav: nav, model: model, settings: settings, status: status, theme: theme)
                }
            case .settings: SettingsScreen(nav: nav, accounts: accounts, settings: settings, status: status, theme: theme)
            case .services: ServicesScreen(nav: nav, status: status, theme: theme)
            case .cookie: CookieScreen(nav: nav, model: model, theme: theme)
            }
        }
        .padding(20)
        .frame(width: 360, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .font(.system(size: 13))
        .foregroundColor(theme.ink)
        .background(theme.bg)
    }
}

// MARK: - Shared pieces

struct FilledButton: ButtonStyle {
    let theme: Theme
    var primary = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: primary ? .semibold : .medium))
            .foregroundColor(primary ? theme.bg : theme.ink)
            .padding(.vertical, primary ? 10 : 7)
            .padding(.horizontal, 12)
            .frame(maxWidth: primary ? .infinity : nil)
            .background(RoundedRectangle(cornerRadius: primary ? 9 : 8).fill(primary ? theme.ink : theme.button))
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct IconButton: View {
    let symbol: String, label: String, theme: Theme
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(theme.muted)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }
}

struct Header: View {
    let title: String, theme: Theme
    let back: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            IconButton(symbol: "chevron.left", label: "Back", theme: theme, action: back)
            Text(title).font(.system(size: 17, weight: .semibold))
        }
        .padding(.leading, -8)
    }
}

struct Rule: View {
    let theme: Theme
    var body: some View { Rectangle().fill(theme.line).frame(height: 1) }
}

/// The thin "now" line, with a gap in the background colour so it reads over the fill.
struct NowLine: View {
    let at: Double, theme: Theme
    var overhang: CGFloat = 4

    var body: some View {
        GeometryReader { box in
            RoundedRectangle(cornerRadius: 1).fill(theme.ink)
                .frame(width: 2)
                .padding(.horizontal, 2)
                .background(theme.bg)
                .frame(height: box.size.height + overhang * 2)
                .offset(x: box.size.width * at - 3, y: -overhang)
        }
        .allowsHitTesting(false)
    }
}

/// Logo, one tab per account, settings.
struct TopBar: View {
    @ObservedObject var nav: Navigation
    let theme: Theme

    var body: some View {
        HStack(spacing: 12) {
            LogoMark(size: 26)
            Segments(options: Provider.allCases, current: nav.tab, theme: theme) { nav.tab = $0 }
            IconButton(symbol: "slider.horizontal.3", label: "Settings", theme: theme) { nav.screen = .settings }
                .padding(.trailing, -8)
        }
    }
}

struct Segments<Option: RawRepresentable & Hashable>: View where Option.RawValue == String {
    let options: [Option], current: Option, theme: Theme
    let pick: (Option) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                Button { pick(option) } label: {
                    Text(option.rawValue).font(.system(size: 12, weight: .medium))
                        .foregroundColor(option == current ? theme.ink : theme.muted)
                        .frame(maxWidth: .infinity).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 7).fill(option == current ? theme.selected : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(option == current ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 9).fill(theme.well))
    }
}

// MARK: - Usage

struct UsageScreen: View {
    let nav: Navigation
    @ObservedObject var model: UsageModel
    @ObservedObject var settings: Settings
    @ObservedObject var status: StatusModel
    let theme: Theme

    var body: some View {
        let verdict = model.verdict
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verdict.title).font(.system(size: 21, weight: .semibold)).tracking(-0.2)
                Text(verdict.detail).foregroundColor(theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if model.expired || !model.connected {
                Button(model.expired ? "Paste a new cookie" : "Add your cookie") { nav.screen = .cookie }
                    .buttonStyle(FilledButton(theme: theme, primary: true))
            }
            if let usage = model.usage {
                Group {
                    if let session = usage.session { sessionSection(session, hot: verdict.tone == .hot) }
                    if let week = usage.week { weekSection(week, usage.models) }
                }
                .opacity(model.expired ? 0.55 : 1)
            }
            footer
        }
    }

    private var chatGPT: Bool { model.provider == .chatgpt }

    private func edge(_ date: Date, _ limit: Limit) -> String {
        limit.length <= 86400 ? Format.time(date) : Format.day(date)
    }

    private func reset(_ date: Date) -> String {
        settings.countdown ? Format.countdown(to: date, now: model.now) : Format.clock(date, now: model.now)
    }

    private func sessionSection(_ limit: Limit, hot: Bool) -> some View {
        let gone = Window.elapsed(resetsAt: limit.resetsAt, length: limit.length, now: model.now)
        let showNow = settings.pace && !model.expired && gone != nil
        let filled = limit.percent == 0 ? 0 : max(1, Int((Double(min(limit.percent, 100)) * 0.4).rounded()))
        let fill = model.expired ? theme.muted : hot ? theme.hot : theme.good
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(chatGPT ? "Codex \(limit.noun)" : "Session").fontWeight(.medium)
                    Text("\(limit.percent)%").font(.system(size: 46, weight: .semibold)).tracking(-1.6).monospacedDigit()
                        .frame(height: 48)
                }
                Spacer()
                if let date = limit.resetsAt, date > model.now {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(settings.countdown ? "Resets in" : "Resets at").foregroundColor(theme.muted)
                        Text(reset(date)).font(.system(size: 17, weight: .semibold)).monospacedDigit()
                    }
                    .padding(.bottom, 4)
                }
            }
            HStack(spacing: 3) {
                ForEach(0..<40, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 2).fill(index < filled ? fill : theme.off)
                }
            }
            .frame(height: 30)
            .overlay { if showNow { NowLine(at: gone ?? 0, theme: theme) } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(limit.percent)% of the \(limit.noun) limit used"
                + (gone.map { ", \(Int($0 * 100))% of the time gone" } ?? ""))
            if let date = limit.resetsAt, date > model.now {
                HStack {
                    // The marker's label would cover these at either end.
                    Text(edge(date.addingTimeInterval(-limit.length), limit)).opacity(showNow && (gone ?? 1) < 0.24 ? 0 : 1)
                    Spacer()
                    Text(edge(date, limit)).opacity(showNow && (gone ?? 0) > 0.76 ? 0 : 1)
                }
                .foregroundColor(theme.muted)
                .overlay {
                    if showNow {
                        GeometryReader { box in
                            Text("Now").fontWeight(.medium).foregroundColor(theme.ink).fixedSize()
                                .position(x: min(max(box.size.width * (gone ?? 0), 13), box.size.width - 13), y: box.size.height / 2)
                        }
                    }
                }
                .font(.system(size: 12)).monospacedDigit()
            }
        }
    }

    private func weekSection(_ limit: Limit, _ models: [ModelLimit]) -> some View {
        let gone = Window.elapsed(resetsAt: limit.resetsAt, length: Window.week, now: model.now)
        let fill = model.expired ? theme.muted : limit.percent >= 90 ? theme.hot : theme.good
        let today = gone.map { Int($0 * 7) }
        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(chatGPT ? "Codex this week" : "This week").fontWeight(.medium)
                Text("\(limit.percent)%").font(.system(size: 17, weight: .semibold)).monospacedDigit()
                Spacer()
                if let date = limit.resetsAt, date > model.now {
                    Text("Resets \(settings.countdown ? "in " : "")\(reset(date))").foregroundColor(theme.muted).monospacedDigit()
                }
            }
            VStack(spacing: 5) {
                HStack(spacing: 3) {
                    ForEach(0..<7, id: \.self) { day in
                        GeometryReader { box in
                            Rectangle().fill(fill)
                                .frame(width: box.size.width * min(max(Double(limit.percent) * 0.07 - Double(day), 0), 1))
                        }
                        .background(theme.off)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                    }
                }
                .frame(height: 10)
                .overlay { if settings.pace, !model.expired, let gone { NowLine(at: gone, theme: theme, overhang: 3) } }
                if let date = limit.resetsAt {
                    HStack(spacing: 3) {
                        ForEach(0..<7, id: \.self) { day in
                            // Each block is 24 hours from the reset time, so name it by its middle.
                            Text(date.addingTimeInterval((Double(day) + 0.5 - 7) * 86400).formatted(.dateTime.weekday(.abbreviated)))
                                .font(.system(size: 12, weight: day == today ? .semibold : .regular))
                                .foregroundColor(day == today ? theme.ink : theme.muted)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(limit.percent)% of the weekly limit used"
                + (gone.map { ", \(Int($0 * 100))% of the week gone" } ?? ""))
            if !models.isEmpty {
                VStack(spacing: 6) {
                    ForEach(models) { item in
                        HStack(spacing: 8) {
                            Text(item.name).lineLimit(1).frame(width: chatGPT ? 110 : 56, alignment: .leading)
                            GeometryReader { box in
                                RoundedRectangle(cornerRadius: 3).fill(fill)
                                    .frame(width: box.size.width * Double(min(item.percent, 100)) / 100)
                            }
                            .background(theme.off)
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                            .frame(height: 6)
                            Text("\(item.percent)%").fontWeight(.semibold).monospacedDigit().frame(width: 40, alignment: .trailing)
                        }
                    }
                }
                .padding(.top, 4)
            }
        }
    }

    private var footer: some View {
        VStack(spacing: 10) {
            Rule(theme: theme).padding(.bottom, 6)
            if let grants = model.usage?.grants, grants.expiresAt > model.now {
                HStack {
                    Text(grants.count == 1 ? "1 limit reset available" : "\(grants.count) limit resets available")
                    Spacer()
                    Text("Expires in \(Format.countdown(to: grants.expiresAt, now: model.now))").foregroundColor(theme.muted)
                }
            }
            if let usage = model.usage {
                ForEach(usage.features) { feature in fact(feature.name, "\(feature.left) left") }
                if let plan = usage.plan { fact("\(model.provider.rawValue) plan", plan) }
            }
            if model.provider == .claude { services }
            HStack {
                Text(updated).foregroundColor(theme.muted).monospacedDigit().lineLimit(2)
                Spacer()
                Button(model.loading ? "Refreshing" : "Refresh") {
                    model.refresh()
                    status.refresh()
                }
                .buttonStyle(FilledButton(theme: theme))
                .disabled(model.loading || model.expired || !model.connected)
            }
            .padding(.top, 4)
        }
    }

    private func fact(_ name: String, _ value: String) -> some View {
        HStack {
            Text(name)
            Spacer()
            Text(value).foregroundColor(theme.muted).monospacedDigit()
        }
    }

    private var services: some View {
            Button { NSWorkspace.shared.open(URL(string: "https://status.claude.com")!) } label: {
                HStack(spacing: 6) {
                    Text("Claude services")
                    Spacer()
                    let bad = !status.problems.isEmpty
                    if bad {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundColor(theme.hot)
                    } else if status.summary == "All working" {
                        Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundColor(theme.good)
                    }
                    Text(status.summary).foregroundColor(bad ? theme.ink : theme.muted).lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open Claude's status page")
    }

    private var updated: String {
        guard let date = model.updatedAt else { return "Not updated yet" }
        return (model.error == nil || model.expired ? "Updated " : "Couldn't refresh. Last: ") + Format.time(date)
    }
}

// MARK: - Settings

struct SettingRow<Trailing: View>: View {
    let title: String, note: String, theme: Theme, trailing: Trailing

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).fontWeight(.medium)
                Text(note).font(.system(size: 12)).foregroundColor(theme.muted)
            }
            Spacer(minLength: 0)
            trailing
        }
    }
}

struct AccountRow: View {
    let nav: Navigation
    @ObservedObject var model: UsageModel
    let theme: Theme

    var body: some View {
        SettingRow(title: "\(model.provider.rawValue) cookie",
                   note: model.expired ? "Expired" : model.connected ? "Connected" : "Not added", theme: theme,
                   trailing: Button(model.connected ? "Replace" : "Add") {
                       nav.tab = model.provider
                       nav.screen = .cookie
                   }
                   .buttonStyle(FilledButton(theme: theme)))
    }
}

struct SettingsScreen: View {
    let nav: Navigation
    let accounts: [UsageModel]
    @ObservedObject var settings: Settings
    @ObservedObject var status: StatusModel
    let theme: Theme

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Header(title: "Settings", theme: theme) { nav.screen = .usage }
            VStack(spacing: 12) {
                ForEach(accounts, id: \.provider) { AccountRow(nav: nav, model: $0, theme: theme) }
            }
            choice("Menu bar shows", BarStyle.allCases, settings.bar) { settings.bar = $0 }
            choice("Appearance", Look.allCases, settings.look) { settings.look = $0 }
            Rule(theme: theme)
            VStack(spacing: 14) {
                toggle("Pace marker", "Compare usage with time passed", settings.pace) { settings.pace = $0 }
                toggle("Count down to resets", "Turn off to see the clock time", settings.countdown) { settings.countdown = $0 }
                toggle("Usage notifications", "At 25, 50, 75 and 90% of a session", settings.notify) { settings.notify = $0 }
                toggle("Open with ⌘U", "Works from any app", settings.shortcut) { settings.shortcut = $0 }
                toggle("Open at login", "Start with your Mac", settings.login) { settings.setLogin($0) }
            }
            Rule(theme: theme)
            row("Service alerts", status.services.isEmpty ? "Checking Claude's services" : "Tracking \(status.trackedCount) of \(status.services.count) services") {
                Button("Choose") { nav.screen = .services }.buttonStyle(FilledButton(theme: theme)).disabled(status.services.isEmpty)
            }
            Button("Quit AIcaply") { NSApp.terminate(nil) }.buttonStyle(.plain).foregroundColor(theme.muted)
        }
    }

    private func row<Trailing: View>(_ title: String, _ note: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        SettingRow(title: title, note: note, theme: theme, trailing: trailing())
    }

    private func toggle(_ title: String, _ note: String, _ on: Bool, _ set: @escaping (Bool) -> Void) -> some View {
        row(title, note) {
            Button { set(!on) } label: {
                Capsule().fill(on ? theme.fine : theme.edge)
                    .frame(width: 38, height: 22)
                    .overlay(alignment: on ? .trailing : .leading) {
                        Circle().fill(on ? theme.knob : .white).padding(2)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityValue(on ? "On" : "Off")
        }
    }

    private func choice<Option: RawRepresentable & Hashable>(_ title: String, _ options: [Option], _ current: Option,
                                                             _ pick: @escaping (Option) -> Void) -> some View where Option.RawValue == String {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).fontWeight(.medium)
            Segments(options: options, current: current, theme: theme, pick: pick)
        }
    }
}

struct ServicesScreen: View {
    let nav: Navigation
    @ObservedObject var status: StatusModel
    let theme: Theme

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Header(title: "Service alerts", theme: theme) { nav.screen = .settings }
            Text("Pick the services you use. You won't see problems with the others.")
                .foregroundColor(theme.muted).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(status.services) { service in
                    let on = status.tracked.contains(service.id)
                    Button { status.toggle(service.id) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: on ? "checkmark.square.fill" : "square")
                                .font(.system(size: 16)).foregroundColor(on ? theme.fine : theme.edge)
                            Text(service.shortName).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(on ? "Tracked" : "Not tracked")
                }
            }
        }
    }
}

struct CookieScreen: View {
    let nav: Navigation
    @ObservedObject var model: UsageModel
    let theme: Theme

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Header(title: "Connect \(model.provider.rawValue)", theme: theme) {
                model.draft = ""
                model.draftError = nil
                nav.screen = .usage
            }
            VStack(alignment: .leading, spacing: 10) {
                switch model.provider {
                case .claude:
                    step(1, "On claude.ai, open **Settings**, then **Usage**.")
                    step(2, "Press ⌥⌘I, choose the **Network** tab and reload the page.")
                    step(3, "Click the **usage** request and find **Cookie** under Request Headers.")
                case .chatgpt:
                    step(1, "Sign in at chatgpt.com, then open its **session page** with the button below.")
                    step(2, "Press ⌥⌘I, choose the **Network** tab and reload the page.")
                    step(3, "Click the **session** request and find **Cookie** under Request Headers.")
                case .gemini:
                    step(1, "Sign in to Gemini, then open its **usage page** with the button below.")
                    step(2, "Press ⌥⌘I, choose the **Network** tab and reload the page.")
                    step(3, "Click the first request, **usage**, and find **Cookie** under Request Headers.")
                }
                step(4, "Copy the whole value and paste it here.")
            }
            Button(page.label) { NSWorkspace.shared.open(URL(string: page.url)!) }
                .buttonStyle(FilledButton(theme: theme))
            VStack(alignment: .leading, spacing: 6) {
                Text("Session cookie").fontWeight(.medium)
                SecureField("", text: $model.draft)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 9).fill(theme.well))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(theme.edge, lineWidth: 1))
                    .accessibilityLabel("Session cookie")
                    .onSubmit { model.connect() }
                if let error = model.draftError {
                    Text(error).foregroundColor(theme.hot).fixedSize(horizontal: false, vertical: true)
                }
            }
            Button(model.loading ? "Checking" : "Connect") { model.connect() }
                .buttonStyle(FilledButton(theme: theme, primary: true))
                .disabled(model.loading)
            Rule(theme: theme)
            Text("Saved in your Mac's Keychain and sent only to \(model.provider.host). "
                + (model.provider == .gemini
                    ? "This cookie opens your whole Google account, including Gmail and Drive, so never share it."
                    : "Anyone with this cookie can use your account, so never share it."))
                .foregroundColor(theme.muted).fixedSize(horizontal: false, vertical: true)
            if model.connected {
                Button("Remove cookie from this Mac") { model.disconnect() }.buttonStyle(FilledButton(theme: theme))
            }
        }
    }

    private var page: (label: String, url: String) {
        switch model.provider {
        case .claude: return ("Open claude.ai", "https://claude.ai/new#settings/usage")
        case .chatgpt: return ("Open session page", "https://chatgpt.com/api/auth/session")
        case .gemini: return ("Open usage page", "https://gemini.google.com/usage")
        }
    }

    private func step(_ number: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(number).").monospacedDigit().foregroundColor(theme.muted)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}
