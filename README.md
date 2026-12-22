<div align="center">

<img src="docs/icon.png" width="112" alt="AIcaply icon">

# AIcaply

**Your Claude, ChatGPT and Gemini limits in the Mac menu bar, and whether they'll last until the reset.**

<img src="docs/claude.png" width="270" alt="Claude tab: 30% of the session used, plenty of room"> <img src="docs/going-fast.png" width="270" alt="Going fast: 72% used, with the time you'd hit the limit"> <img src="docs/chatgpt.png" width="270" alt="ChatGPT tab: Codex session and weekly limits on Pro">

<sub>Screenshots use sample data.</sub>

</div>

## What it does

- **Says how you're doing in plain words.** "Plenty of room", "Going fast" or "Session limit reached", with where your current pace will take you.
- **Compares usage with time.** The "Now" line shows how much of the session or week has passed. If the bar is past the line, you're using it faster than the clock.
- **Covers three accounts, one tab each.** Claude session, weekly and per-model limits. Your ChatGPT plan and Codex limits. Gemini session and weekly limits.
- **Warns you.** Notifications at 25, 50, 75 and 90% of a session, and when a Claude service you use has a problem.
- **Stays out of the way.** Show percent, time left or both in the menu bar. Press ⌘U to open it from any app. Light and dark mode.

<div align="center">
<img src="docs/gemini.png" width="270" alt="Gemini tab: session and weekly limits"> <img src="docs/light.png" width="270" alt="Claude tab in light mode"> <img src="docs/settings.png" width="270" alt="Settings: accounts, menu bar style, appearance and alerts">
</div>

## Install

You need macOS 13 or later and Apple's command line tools. Full Xcode isn't needed.

```bash
xcode-select --install   # skip if you already have them
git clone https://github.com/Bawanthathilan/AIcaply.git
cd AIcaply
./build.sh
open build/AIcaply.app
```

To keep it, move `build/AIcaply.app` to your Applications folder and turn on **Open at login** in its settings.

There is no ready-made download. The app is signed only for the Mac that builds it.

## Connect your accounts

AIcaply reads your usage with the cookie your browser already has.

**Claude**

1. On claude.ai, open **Settings**, then **Usage**.
2. Press ⌥⌘I, choose the **Network** tab and reload the page.
3. Click the **usage** request and find **Cookie** under Request Headers.
4. Copy the whole value, paste it into AIcaply and click **Connect**.

**ChatGPT**

1. Sign in at chatgpt.com, then open `https://chatgpt.com/api/auth/session`.
2. Press ⌥⌘I, choose the **Network** tab and reload the page.
3. Click the **session** request and find **Cookie** under Request Headers.
4. Copy the whole value, paste it into the ChatGPT tab and click **Connect**.

**Gemini**

1. Sign in to Gemini, then open `https://gemini.google.com/usage`.
2. Press ⌥⌘I, choose the **Network** tab and reload the page.
3. Click the first request, **usage**, and find **Cookie** under Request Headers.
4. Copy the whole value, paste it into the Gemini tab and click **Connect**.

When a cookie expires, the app tells you and asks for a new one.

> [!WARNING]
> Anyone who has one of these cookies can use your account. **The Gemini cookie opens your whole Google account**, including Gmail and Drive, so skip Gemini if you'd rather not store it. The ChatGPT session page also shows a private access token. Never share any of these, and don't paste them into a GitHub issue.

## Privacy

- Cookies are stored in your Mac's Keychain.
- Each cookie is sent only to its own site: claude.ai, chatgpt.com or gemini.google.com. Redirects are never followed.
- Cookies, tokens and replies are never logged.
- There is no analytics and no server of ours. The only other request goes to Claude's public status page.

## Good to know

- **Unofficial.** The app uses the private addresses behind claude.ai, chatgpt.com, Codex and gemini.google.com, and identifies itself as Chrome. They can change without notice and break the app until it's updated.
- **ChatGPT shows Codex limits.** ChatGPT doesn't report a percentage for normal chat. What's left for images or file uploads appears only if ChatGPT sends it.
- **Google may sign the Gemini cookie out sooner,** because it renews its cookies often. If you see "Your cookie expired", paste a new one.
- **The menu bar number is Claude's.**
- **Keychain prompts.** macOS may ask before a newly built copy can read the cookies you saved.

## Development

```bash
./build.sh            # build the app
./build.sh test       # run the tests
./build.sh snapshot   # draw every screen with sample data into build/screens
./build.sh icon       # redraw the app icon from Sources/Logo.swift
```

| File | What's in it |
| --- | --- |
| `Sources/Logic.swift` | Reading replies, pace and wording. No UI or network, covered by the tests |
| `Sources/Providers.swift` | Requests to claude.ai, chatgpt.com and gemini.google.com |
| `Sources/Keychain.swift` | Saving cookies |
| `Sources/UsageModel.swift` | Account state, settings and notifications |
| `Sources/StatusModel.swift` | Claude's service status |
| `Sources/Views.swift` | Every screen |
| `Sources/App.swift` | Menu bar item, popover and ⌘U |

## Credits and license

The Claude requests and reply formats come from [ClaudeUsageBar](https://github.com/Artzainnn/ClaudeUsageBar). The ChatGPT usage format comes from OpenAI's open-source [Codex](https://github.com/openai/codex), and the Gemini usage request from [CodexBar](https://github.com/steipete/CodexBar) (MIT).

[MIT](LICENSE). AIcaply isn't affiliated with Anthropic, OpenAI or Google.
