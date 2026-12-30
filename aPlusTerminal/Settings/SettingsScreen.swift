import SwiftUI

/// Settings tab (§4.6) — cards in spec order: Support (tips), Application,
/// Terminal, App Protection, Theme, Scrolling,
/// Support, Legal, version footer.
struct SettingsScreen: View {
    @Environment(ThemeStore.self) private var theme
    @Environment(AppSettings.self) private var settings
    @Environment(SessionManager.self) private var sessions
    @Environment(TipStore.self) private var tipStore
    @Environment(ProfileStore.self) private var profiles
    @Environment(BackgroundExitDiagnostics.self) private var exitDiagnostics
    @Environment(PiPCoordinator.self) private var pip

    private let supportURL = URL(string: "https://github.com/AaronCx/a-plus-terminal/issues")!
    // Trailing slash matches the GitHub Pages canonical URL (and SupportView).
    private let privacyPolicyURL = URL(string: "https://aaroncx.github.io/a-plus-terminal/privacy/")!

    var body: some View {
        @Bindable var theme = theme
        @Bindable var settings = settings
        NavigationStack {
            Form {
                SupportCardLink()

                Section("Application") {
                    LabeledSlider(
                        label: "App font size",
                        value: $theme.appFontSize,
                        range: 14...22,
                        onReset: { theme.resetAppFontSize() }
                    )
                }

                Section {
                    LabeledSlider(
                        label: "Terminal font size",
                        value: $theme.terminalFontSize,
                        range: 9...22,
                        onReset: { theme.resetTerminalFontSize() }
                    )
                    Text("a+terminal ~ % echo Example text")
                        .font(.system(size: theme.terminalFontSize, design: .monospaced))
                        .lineLimit(1)
                        .minimumScaleFactor(0.4)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Terminal font preview")
                } header: {
                    Text("Terminal")
                }


                Section("Theme") {
                    Picker("Appearance", selection: $theme.theme) {
                        ForEach(AppTheme.allCases) { option in
                            Text(option.label).tag(option)
                        }
                    }
                }

                Section {
                    Picker("Default agent", selection: $settings.defaultAgentProfileID) {
                        Text("Auto-detect").tag("auto")
                        ForEach(profiles.agents) { agent in
                            Text(agent.displayName).tag(agent.id)
                        }
                        Text("None").tag("none")
                    }
                    Picker("Default multiplexer", selection: $settings.defaultMultiplexerProfileID) {
                        ForEach(profiles.multiplexers) { mux in
                            Text(mux.displayName).tag(mux.id)
                        }
                    }
                    Toggle("Agent icons", isOn: $settings.agentMascotIcons)
                    NavigationLink("Agents") {
                        AgentsView()
                    }
                    .accessibilityIdentifier("settings.agents")
                } header: {
                    Text("Agent & Multiplexer")
                } footer: {
                    Text("a+Terminal is agent-agnostic. Auto-detect names whichever CLI agent it sees (Claude Code, Codex, aider, Gemini CLI, Hermes…). Set a default here or per server. Agents: add your own CLI tool with its own icon, or change a built-in agent's icon. Agent icons: sessions and the Live Activity show the detected agent's icon instead of the terminal glyph. Agent names, icons and mascots are trademarks or artwork of their respective owners; a+Terminal is independent and not affiliated with, sponsored by, or endorsed by any of them.")
                }

                ClaudeUsageActivitySection(hasUsage: sessions.sessions.contains { $0.claudeUsage.sample != nil })

                #if AGENT_NOTIFY
                NotificationSettingsSection()
                #endif

                Section {
                    Toggle("Send scroll as mouse wheel in full-screen apps", isOn: $settings.scrollWheelBridge)
                    Toggle("Auto-reattach multiplexer", isOn: $settings.autoReattachMultiplexer)
                    Toggle("Auto-send dictation after 1.5s silence", isOn: $settings.autoSendDictation)
                } header: {
                    Text("Scrolling & Behavior")
                } footer: {
                    Text("Auto-reattach multiplexer: when a connection resumes, return to your running session (tmux/zellij/screen) instead of a fresh shell — picking from your live sessions when more than one is open. Off = always a fresh shell. Swipes scroll natively when the app requests mouse reporting; dictation is processed entirely on this device.")
                }

                // Hidden entirely on hardware without PiP (brief §3.2).
                if PiPCoordinator.isSupported {
                    Section {
                        Toggle("Pop-Out Sessions (beta)", isOn: $settings.popOutSessions)
                        if settings.popOutSessions {
                            Toggle("Auto pop-out on app switch", isOn: $settings.autoPopOutOnAppSwitch)
                        }
                    } header: {
                        Text("Pop-Out")
                    } footer: {
                        Text("Watch a session in a small floating window while you use other apps — view-only, with a tap to jump back in. Auto pop-out opens it for the session you're viewing when you switch away.")
                    }
                    .onChange(of: settings.popOutSessions) { _, isOn in
                        if !isOn { pip.masterToggleTurnedOff() }
                    }
                }

                Section {
                    Toggle("Capture console output", isOn: $settings.previewConsoleCapture)
                } header: {
                    Text("Preview")
                } footer: {
                    Text("Shows the previewed page's console.log messages in a pane inside the preview, since a phone has no developer tools. This works by injecting a small script into your own page — it's the only part of Preview that does, which is why it's a choice. Off = nothing is injected and no messages are captured. Nothing leaves your device either way.")
                }

                #if MESHYY
                Section {
                    Toggle("Use meshyy when available (beta)", isOn: $settings.meshyyTransport)
                        .accessibilityIdentifier("settings.meshyyTransport")
                } header: {
                    Text("Connection")
                } footer: {
                    Text("Keeps your session alive on the server, so it survives the app being suspended or the network dropping, and replays what you missed. Needs meshyyd on the host; without it nothing changes. Turn this off to get the normal SSH behaviour back.")
                }
                #endif

                Section {
                    NavigationLink("Customize key bar") {
                        KeyBarSettingsView()
                    }
                } header: {
                    Text("Keyboard")
                } footer: {
                    Text("Add, remove, or reorder the keys on the pages of the bar above the keyboard (C-b, ^C, Paste, Home…). Esc, Tab, Ctrl, the arrows, Dictate, Attach and the keyboard key are always there.")
                }

                Section("SSH Keys") {
                    NavigationLink("Manage Keys") {
                        KeysView()
                    }
                }

                #if MESHYY
                // On-device diagnostics. Nothing here leaves the phone unless
                // the user shares it from inside the screen. Beta-only: the
                // scroll trace exists to debug meshyy.
                Section {
                    NavigationLink("Scroll trace") {
                        ScrollTraceView()
                    }
                    .accessibilityIdentifier("settings.scrollTrace")
                    Toggle("FPS counter", isOn: $settings.vncFPSCounter)
                        .accessibilityIdentifier("settings.vncFPSCounter")
                    Toggle("Monitor telemetry overlay", isOn: $settings.vncTelemetryOverlay)
                        .accessibilityIdentifier("settings.vncTelemetry")
                    Picker("Mac monitor backend", selection: $settings.vncMacBackend) {
                        ForEach(VNCMacBackendChoice.allCases) { choice in
                            Text(choice.label).tag(choice)
                        }
                    }
                    .accessibilityIdentifier("settings.vncMacBackend")
                } header: {
                    Text("Diagnostics")
                } footer: {
                    Text("The FPS counter shows how many new pictures a second the Monitor puts on this screen. The other computer sends a picture only when something changes, so a still screen shows 0. A Mac's video goes on when nothing changes, often with only about 40 a second. The overlay shows frame statistics on the Monitor screen: update rate, decode time, frames presented, data rate and encoding. They are measured on this phone and nothing leaves it. The Mac monitor backend applies the next time a Mac monitor connects. Encrypted (new) asks for Apple's own Screen Sharing sign-in and an encrypted session. A computer that has never proved who it is may not offer them: the Monitor may then go on with plain VNC, not encrypted, the password goes to that computer, and the Monitor says so. Edit Monitor can rule that out for each Mac. It is under test, and it never sends this phone's clipboard.")
                }
                #endif

                // Below every row a UI test swipes to (Agents, Pop-Out,
                // Manage Keys, Scroll trace), so no swipe budget moves.
                Section {
                    Toggle("Laptop layout when half-folded", isOn: $settings.laptopLayoutWhenHalfFolded)
                        .accessibilityIdentifier("settings.laptopLayout")
                } header: {
                    Text("Display")
                } footer: {
                    Text("Applies on iPhone Duo: half-folded like a laptop, the terminal sits above the fold and the keys below it.")
                }

                Section {
                    Link(destination: supportURL) {
                        Label("Report an Issue", systemImage: "questionmark.circle")
                    }
                    // Device-truth diagnostics row: how the previous process
                    // run ended (clean vs. suspected background kill).
                    // Deliberately visible in TestFlight/App Store builds so
                    // a background-kill report can be read straight off the
                    // phone after reproducing — no Xcode attach needed.
                    // Plain local text; nothing leaves the device.
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Last Exit")
                        Text(exitDiagnostics.previousExitSummary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                } header: {
                    Text("Support")
                }

                Section("Legal") {
                    NavigationLink("Privacy Policy") {
                        BundledDocumentView(resource: "PrivacyPolicy", title: "Privacy Policy")
                    }
                    NavigationLink("License Agreement") {
                        BundledDocumentView(resource: "LicenseAgreement", title: "License Agreement")
                    }
                    NavigationLink("Third-Party Notices") {
                        BundledDocumentView(resource: "ThirdPartyNotices", title: "Third-Party Notices")
                    }
                    Link(destination: privacyPolicyURL) {
                        Label("Privacy Policy (Web)", systemImage: "safari")
                    }
                }

                // Version footer — "which build am I on" must be answerable
                // in-app (TestFlight builds are otherwise indistinguishable).
                Section {
                } footer: {
                    Text(AppVersion.current)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)
                }
            }
            .navigationTitle("Settings")
            // Settings never hides the tab bar — asserting it explicitly
            // guards against any future writer latching the shared bar
            // hidden underneath this tab.
            .toolbar(.visible, for: .tabBar)
            .task {
                if tipStore.loadState != .loaded {
                    await tipStore.load()
                }
            }
        }
    }
}

struct ClaudeUsageActivitySection: View {
    @Environment(AppSettings.self) private var settings
    let hasUsage: Bool

    var body: some View {
        @Bindable var settings = settings
        // Offer opt-in only after a terminal has supplied usage. Revocation
        // stays available even after the last sample expires or disconnects.
        if hasUsage || settings.showClaudeUsageInLiveActivity {
            Section {
                Toggle("Usage warnings in Live Activity", isOn: $settings.showClaudeUsageInLiveActivity)
                    .accessibilityIdentifier("settings.claudeUsageLiveActivity")
            } footer: {
                Text("When the first open terminal nears a Claude Code usage limit, the Live Activity's small view, such as the one in the Dynamic Island, can show a warning icon. Usage details stay in the terminal.")
            }
        }
    }
}

struct LabeledSlider: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var onReset: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label)
                Spacer()
                Text("\(Int(value))pt")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Button("Reset", action: onReset)
                    .font(.caption)
                    .buttonStyle(.bordered)
            }
            Slider(value: $value, in: range, step: 1) {
                Text(label)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Edits the strip of the terminal's key bar: reorder, remove, add, reset.
struct KeyBarSettingsView: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        List {
            Section {
                ForEach(settings.keyBarItems) { item in
                    Text(item.label)
                }
                .onMove { settings.keyBarItems.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { settings.keyBarItems.remove(atOffsets: $0) }
            } header: {
                Text("In the upper row")
            } footer: {
                Text("Drag to reorder, swipe to remove. The bar shows as many of these keys as fit, ten on a phone held upright. Swipe the row for the next page. On a wide screen the row stands to the right of the other keys.\n\nTen keys below it are always there: Esc, Tab, Ctrl, the four arrows, Dictate, Attach and the keyboard key.")
            }

            let available = KeyBarItem.forTheStrip.filter { !settings.keyBarItems.contains($0) }
            if !available.isEmpty {
                Section("Add a key") {
                    ForEach(available) { item in
                        Button {
                            settings.keyBarItems.append(item)
                        } label: {
                            Label(item.label, systemImage: "plus.circle")
                        }
                    }
                }
            }

            Section {
                Button("Reset to default") {
                    settings.keyBarItems = KeyBarItem.defaultItems
                }
                .disabled(settings.keyBarItems == KeyBarItem.defaultItems)
            }
        }
        .navigationTitle("Key Bar")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
    }
}

/// Renders a markdown document bundled with the app — legal docs work fully
/// offline, no server involved.
struct BundledDocumentView: View {
    let resource: String
    let title: String

    var body: some View {
        ScrollView {
            if let text = loadDocument() {
                Text(text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            } else {
                ContentUnavailableView("Document Missing", systemImage: "doc.questionmark")
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func loadDocument() -> AttributedString? {
        guard let url = Bundle.main.url(forResource: resource, withExtension: "md"),
              let raw = try? String(contentsOf: url, encoding: .utf8) else {
            return nil
        }
        return try? AttributedString(
            markdown: raw,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace
            )
        )
    }
}
