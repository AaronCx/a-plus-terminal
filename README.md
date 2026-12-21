# a+Terminal

**An SSH terminal and agent control surface for iPhone.** See which sessions need your attention, tap to return to one and answer in the terminal. Connect directly to your own machines without an a+Terminal account or relay.

[![Download on the App Store](https://developer.apple.com/assets/elements/badges/download-on-the-app-store.svg)](https://apps.apple.com/app/id6779393452)

[![CI on develop](https://github.com/AaronCx/a-plus-terminal/actions/workflows/ci.yml/badge.svg?branch=develop)](https://github.com/AaronCx/a-plus-terminal/actions/workflows/ci.yml)

Free and tip-supported. All features are available without a purchase.

> a+Terminal is independent of Anthropic, OpenAI, Google and Nous Research. Product names are trademarks of their respective owners.

**Test branch only.** The first-party Monitor cutover and [a+VNC for Windows](#avnc-for-windows) below belong to `test/aplusvnc-first-party`. The App Store release and `develop` are separate. The CI badge above tracks `develop`.

## Screenshots

<p align="center">
  <img src=".github/assets/screenshot-agents.png" width="30%" alt="A live CLI AI coding-agent session over SSH and tmux, with the key bar and keyboard visible" />
  <img src=".github/assets/screenshot-sessions.png" width="30%" alt="Reattaching to a running multiplexer session on reconnect" />
  <img src=".github/assets/screenshot-privacy.png" width="30%" alt="The in-app privacy policy — nothing tracked, nothing collected" />
</p>

## Get started

For a terminal session you need an iPhone running iOS 26 or later and a computer you can reach over SSH. For screen viewing, see [Monitor and a+VNC](#monitor-and-avnc-on-the-test-branch).

1. In **Terminal**, tap **+ → Add Server**. Fill in **Name**, **Host (IP or hostname)**, **Port** and **Username**.
2. Choose **Password** and enter it, or choose **SSH Key** and select or import a key whose public key the server accepts. Tap **Save**. Key import supports unencrypted OpenSSH Ed25519 and ECDSA keys.
3. Tap the saved server to connect. The app pins the host key on first use. If the key changes, verify the new fingerprint before trusting it.
4. Run your usual shell or an agent such as Claude Code, Codex, aider, Gemini CLI or Hermes. Add other tools under **Settings → Agents**.
5. To keep work running between connections, use tmux, zellij or screen on the remote computer. Reattach to a running session when you reconnect. For swipe scrolling in tmux, enable mouse reporting as described in the [tmux guide](https://aaroncx.github.io/a-plus-terminal/tmux-setup.html).

## App Store release

[Version 1.0.4 (build 78)](https://github.com/AaronCx/a-plus-terminal/releases/tag/v1.0.4) includes the following features.

- **Agent status.** The session list, Live Activity and Dynamic Island show detected agents. Tap a session to return to it. The compact Island opens the first session. The Home Screen widget also offers shortcuts to saved servers.
- **Files and dictation.** Use **Attach image or file** to send a photo or file over the existing SSH connection. **Dictate** transcribes speech on the iPhone when on-device recognition is available. Text you insert goes to the remote terminal.
- **Localhost preview.** Tap a link such as `http://localhost:5173` printed by a development server on the SSH host. Preview forwards the port over SSH and restricts navigation to the forwarded loopback address. If the local port is busy, hot reload may require a manual refresh. **Settings → Preview → Capture console output** is off by default.
- **Monitor (VNC, beta).** Enable screen sharing on the computer, then choose **Terminal → + → Add Monitor (VNC)**. Save a name, host, port and the authentication details for that computer. Tap the saved monitor to open it view-only. Turn on **Control** to send input. Use a trusted network, VPN or SSH tunnel for VNC.
- **Picture in Picture.** On supported devices, enable **Settings → Pop-Out → Pop-Out Sessions (beta)** to keep a Monitor or Preview visible over another app. A quick app switch can keep the tunnel open. If the SSH session is suspended, reconnect and reopen Preview.

## Monitor and a+VNC on the test branch

Both iOS targets use [PlusRFB](Packages/PlusRemote/README.md), a+Terminal’s own VNC client, for saved Monitors. There is no backend picker or fallback client. The Windows invitation option is a separate, beta-only way to view a PC.

| | Saved Monitor | a+VNC for Windows |
|---|---|---|
| Where to start | **Terminal → + → Add Monitor (VNC)** | **Terminal → + → View Windows PC** |
| iOS targets | `aPlusTerminal` and `aPlusTerminalAppStore` | `aPlusTerminal` only |
| Computer | A compatible VNC or macOS Screen Sharing server | The first-party [a+VNC Windows host](Windows/APlusVNC/README.md) |
| Access | Saved server and its configured sign-in method | One invitation and approval at the PC |
| Input | Starts view-only. Enable **Control** to send input. | View-only throughout |

### Saved Monitors

Open an existing entry or save the host, port and sign-in details for a new one. Saved Monitors keep their settings and Keychain references. Use a trusted private network, VPN or SSH tunnel. The invitation flow’s pinned TLS connection applies only to a+VNC.

**Sharp** and **Balanced** use full color with different compression preferences. **Fast** requests 16-bit color. Changing quality reconnects an open Monitor. PlusRFB supports Raw, CopyRect, Hextile and ZRLE. It can show a server-provided cursor shape. It does not request Tight/JPEG or server pointer positions. For a Mac, **Cursor Bridge** can follow the physical pointer over a matching saved SSH connection. In the beta build, **Settings → Diagnostics → Monitor telemetry overlay** shows local frame statistics.

### a+VNC for Windows

This beta pairs two first-party components. It needs no third-party VNC software, SSH login or saved Monitor. Use it only with a PC you trust and a private IPv4 route between the devices, such as a local network or Tailscale.

1. On the PC, follow the [Windows host guide](Windows/APlusVNC/README.md) and reveal a one-use invitation. Treat the whole line as private.
2. On the iPhone, choose **Terminal → + → View Windows PC**. Type the complete line starting with `APV1`, including spaces, into **Private invitation**. The field shows a count. Never enter a Windows password. Choose **Use 16-bit color** to reduce data use or leave it off for 32-bit color.
3. Tap **Request access**. The viewer checks the PC’s certificate against the invitation before sending the token over TLS. The person at the PC must approve within two minutes. You can **Cancel** while waiting.
4. Pinch, pan or double-tap to change the view on the iPhone. VoiceOver’s adjustable action changes zoom. No keys, clicks or clipboard contents go to the PC. Tap **Disconnect** to finish.

The viewer does not save the invitation, create a server entry or reconnect automatically. Leaving the app or detecting an active screen recording ends the session. A still screenshot can include the displayed PC image. Get a fresh invitation for another attempt. The picture has a fixed size, up to 4,096 pixels per side and 9 million pixels total. Raw updates can use substantial bandwidth.

**Verification so far.** Synthetic tests exercised the Windows host and the Swift client, including paired loopback checks of certificate and token rejection, approval, a complete picture, an empty update and a one-pixel change. Physical iPhone-to-Windows viewing and behavior on a real network still need confirmation.

## On `develop`

The 1.0.5 development line adds a live Monitor keyboard, trackpad and touch modes, and a floating controls menu. Builds with iPhone Duo laptop mode can put the keyboard below the fold.

With agent notifications enabled, a terminal bell or a supported notification sequence can trigger a local alert while the app is running. Tap the alert to open the session. The 1.0.4 release shows agent status without posting these alerts.

### Claude Code usage for Build 81

**The app-side display is ready to try with synthetic data.** There is no live status-line input yet. Running Claude Code over SSH alone leaves the chip hidden. No account connection, shell setup or change to Claude Code settings is required for the tests.

- **In the terminal**, a fresh reading adds a chip above the keyboard. It can show five-hour and weekly usage, context used, model and cost in USD. At 90% of either usage limit it warns you, and at 100% it marks the limit reached. Context use alone never triggers a warning. Swipe horizontally through a long reading. The chip exposes the warning and values together as one accessibility element for VoiceOver.
- **Each connection has its own reading.** A new sample replaces the previous one. The app keeps readings in memory only and treats them as fresh for up to five minutes after receipt. A limit disappears sooner if its reset time arrives first. Disconnecting clears the reading. Missing or invalid fields stay hidden.
- **Live Activity warnings are off by default.** When a session has a reading, **Settings → Usage warnings in Live Activity** offers an opt-in. Once enabled, the switch stays available so you can turn it off even after the reading expires.
- **The warning deadline is the only usage field shared with the Live Activity.** The compact Dynamic Island can show a warning triangle for the first open session while it is connected. A waiting agent in the displayed sessions takes priority. Model, cost and percentages stay in the terminal. The Home Screen widget receives no usage data.

To try it, generate the project as described below. In Xcode, select the `aPlusTerminal` scheme and an iPhone simulator. Run [`ClaudeUsageUITests`](aPlusTerminalUITests/ClaudeUsageUITests.swift) from the Test navigator. The offline test screen shows the chip and the same switch used in Settings. The tests cover resets, larger text and compact layout without creating a real terminal or Live Activity. [Live Activity tests](aPlusTerminalTests/LiveActivityTests.swift) exercise warning delivery separately.

The next step is to connect a session-specific status-line source. VoiceOver speech, physical fold behavior and compact Island expiry while the app is suspended still need device checks.

## Privacy and support

**Zero data collection.** No analytics, tracking or crash-reporting SDKs. The app connects to machines you configure. Local network features include reachability checks, server discovery and Wake-on-LAN. Apple handles optional tips. CI checks the [network access rules](scripts/check-network-surface.sh) and the [App Store binary](scripts/check-no-meshyy.sh).

[Privacy policy](https://aaroncx.github.io/a-plus-terminal/privacy/) · [Project site](https://aaroncx.github.io/a-plus-terminal/) · [Questions and bug reports](https://github.com/AaronCx/a-plus-terminal/issues)

## Development

Use Xcode 26 or later with an iOS 26 or newer iPhone simulator runtime and [XcodeGen](https://github.com/yonaskolb/XcodeGen). With Homebrew, run `brew install xcodegen`.

```sh
make generate
make build
make test
make build-appstore test-appstore check-appstore
```

Edit [`project.yml`](project.yml) and rerun `make generate` to update the Xcode project. The Makefile chooses the first available iPhone simulator unless you set `SIM_NAME`. `make test` runs package checks and tests plus app unit and UI tests. The last command builds the App Store target, runs its UI tests and checks the binary for beta-only code.

On this test branch, both schemes link PlusRFB and RemoteCore. Only `aPlusTerminal` includes meshyy, the Windows invitation UI and Monitor telemetry. Agent notifications have a separate build setting. Real fold detection requires iOS 27.1 or later, a matching or newer SDK and `DUO_SDK_CONDITION=DUO_SDK` on the Xcode build. See [Duo testing](docs/qa/duo-laptop-mode.md) and [Contributing](CONTRIBUTING.md).

For offline viewer checks, run `make test-plusremote` on macOS. The [ordinary RFB tests](Packages/PlusRemote/Tests/PlusRFBTests/PlusRFBBackendTests.swift) and [invitation tests](Packages/PlusRemote/Tests/PlusRFBTests/PCViewerTests.swift) use separate synthetic peers. The [beta UI test](aPlusTerminalUITests/PCViewerUITests.swift) uses deliberately invalid input. The [App Store UI test](aPlusTerminalAppStoreUITests/PCViewerAvailabilityTests.swift) checks that only the saved Monitor option appears.

### Checking Settings in both builds

`make test` checks that the beta Settings screen includes the meshyy switch and Diagnostics. `make test-appstore` checks that the App Store candidate omits them. Both tests look for shared landmarks through **Third-Party Notices**.

The [Settings walker](aPlusTerminalAppStoreUITests/SettingsFormWalker.swift) checks that consecutive pages share a row. One missed drag can happen midway down the form, so the walker waits for two consecutive drags with unchanged row labels. A gap or an unconfirmed end after 40 drags fails the test. To check that behavior without launching the app, run [SettingsFormWalkerTests](aPlusTerminalAppStoreUITests/SettingsFormWalkerTests.swift) in Xcode with the `aPlusTerminalAppStore` scheme.

### Branches and releases

The a+VNC cutover is confined to the test branch. For ordinary changes, [`develop`](https://github.com/AaronCx/a-plus-terminal/tree/develop) is the integration branch. `main` tracks the latest approved App Store source. See the [changelog](CHANGELOG.md) and [release process](RELEASING.md).

## License

[MIT](LICENSE)
