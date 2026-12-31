# a+Terminal

**An SSH terminal and agent control surface for iPhone.** See which sessions need your attention, tap to return to one and answer in the terminal. Connect directly to your own machines without an a+Terminal account or relay.

[![Download on the App Store](https://developer.apple.com/assets/elements/badges/download-on-the-app-store.svg)](https://apps.apple.com/app/id6779393452)

[![CI on develop](https://github.com/AaronCx/a-plus-terminal/actions/workflows/ci.yml/badge.svg?branch=develop)](https://github.com/AaronCx/a-plus-terminal/actions/workflows/ci.yml)

Free and tip-supported. All features are available without a purchase.

> a+Terminal is independent of Anthropic, OpenAI, Google and Nous Research. Product names are trademarks of their respective owners.

## Screenshots

<p align="center">
  <img src=".github/assets/screenshot-agents.png" width="30%" alt="A live CLI AI coding-agent session over SSH and tmux, with the key bar and keyboard visible" />
  <img src=".github/assets/screenshot-sessions.png" width="30%" alt="Reattaching to a running multiplexer session on reconnect" />
  <img src=".github/assets/screenshot-privacy.png" width="30%" alt="The in-app privacy policy — nothing tracked, nothing collected" />
</p>

## Get started

You need an iPhone running iOS 26 or later and a computer you can reach over SSH.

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

## On `develop`

The 1.0.5 development line adds a live Monitor keyboard, trackpad and touch modes, and a floating controls menu. The terminal's key bar is now built like the Monitor's: Esc, Tab, Ctrl, the arrows, Dictate, Attach and the keyboard key are always there, and the keys you choose in Settings are on pages you swipe. A long press in the terminal selects a word, also in tmux, and the menu grows it to the sentence, the paragraph or the line. Builds with iPhone Duo laptop mode can put the keyboard below the fold. In TestFlight builds, a Mac's screen can also arrive as encrypted video, at up to 60 pictures a second on the same network. When the network delivers them unevenly, they are held back for up to about 0.12 seconds and shown at the pace at which the Mac took them. When a lot gets lost on the way, the app asks the Mac for a lower data rate, and a single loss holds up only the part of the picture it belongs to. With the video comes the Mac's sound: it is off until you tap the speaker in the controls menu, and it is only played, never recorded, stored or sent.

With agent notifications enabled, a terminal bell or a supported notification sequence can trigger a local alert while the app is running. Tap the alert to open the session. The 1.0.4 release shows agent status without posting these alerts.

### Claude Code usage for Build 81

**Shows real numbers from your own host.** Switch on **Claude Code usage** for a server and paste the short snippet from its set-up page into your Claude Code status line script. The snippet writes your usage limits, context, model name and cost to a private folder on that host. While the terminal is on screen, the app looks at it about every 30 seconds over the existing SSH connection. The figures of all running Claude Codes come back, up to 24, also those in other terminals. To find the Claude Code on screen, the same look goes through the host's running processes and tmux clients, and only process numbers and terminal names of them come back. It is off by default, and the app runs nothing for it until you switch it on.

The numbers are those of the Claude Code in the terminal on screen, or in the active tmux pane. One that has just started has no limits yet, and the app shows none until it has. When the app cannot tell which Claude Code is on screen, it shows at most the limits of the others, marked **Other session**.

- **In the terminal**, a reading adds a chip above the keyboard. It can show five-hour and weekly usage, context used, model and cost in USD. At 90% of either usage limit it warns you, and at 100% it marks the limit reached. Context use alone and the limits of another session never trigger a warning. The chip is always one line, so it does not resize your terminal when values change. Swipe horizontally through a long reading. VoiceOver reads the warning and the values together as one element.
- **Each connection has its own reading.** A new one replaces the previous one. The app keeps readings in memory only. It skips figures the host wrote more than 30 minutes ago, and a reading the app cannot renew disappears after five minutes. A limit disappears sooner if its reset time arrives first. Disconnecting clears the reading. Missing or invalid fields stay hidden.
- **Live Activity warnings are off by default.** When a session has a reading, **Settings → Usage warnings in Live Activity** offers an opt-in. Once enabled, the switch stays available so you can turn it off even after the reading expires.
- **The warning deadline is the only usage field shared with the Live Activity.** Its small view, such as the one in the Dynamic Island, can show a warning triangle for the first open session while it is connected. A waiting agent in the displayed sessions takes priority. Model, cost and percentages stay in the terminal. The Home Screen widget receives no usage data.

#### Set it up on your host

Add these lines to your status line script, directly under the first line, the one that starts with `#!`. The script must be a shell script (sh, bash, zsh or ksh). It keeps getting its input as before, and `jq` is not needed. Where the shell cannot store a temporary file, as on a full disk, the lines do nothing. The app's set-up page has the same text with a Copy button.

```sh
# a+Terminal usage chip. Writes only the fields named below to ~/.aplusterminal-usage.
# Does nothing when the shell cannot store a text for your script, as on a full disk.
if (: <<APLUS_END
x
APLUS_END
) 2>/dev/null; then
aplus_in=$(cat)
(
  umask 077; d=$HOME/.aplusterminal-usage; p=${CLAUDE_PID:-$PPID}; t=$d/.$p.$$
  [ -d "$d" ] || mkdir "$d"
  [ -f "$d/$p" ] || find "$d" -type f -mtime +1 -exec rm -f {} +
  printf '%s\n' "$aplus_in" | LC_ALL=C sed -n '
    s/"current_usage":{[^{}]*}//;h
    s/.*"five_hour":{[^{}]*"used_percentage":\([0-9.]*\)[,}].*/five_hour \1/p;g
    s/.*"five_hour":{[^{}]*"resets_at":\([0-9]*\)[,}].*/five_hour_resets \1/p;g
    s/.*"seven_day":{[^{}]*"used_percentage":\([0-9.]*\)[,}].*/seven_day \1/p;g
    s/.*"seven_day":{[^{}]*"resets_at":\([0-9]*\)[,}].*/seven_day_resets \1/p;g
    s/.*"context_window":{[^{}]*"used_percentage":\([0-9.]*\)[,}].*/context \1/p;g
    s/.*"cost":{[^{}]*"total_cost_usd":\([0-9.]*\)[,}].*/cost_usd \1/p;g
    s/.*"model":{[^{}]*"display_name":"\([A-Za-z0-9 ._()-]*\)"[,}].*/model \1/p
  ' >"$t" && mv -f "$t" "$d/$p" || rm -f "$t"
) >/dev/null 2>&1 || :
exec <<APLUS_END
$aplus_in
APLUS_END
fi
```

If you have no status line script, save the text as `~/.claude/statusline.sh` with `#!/bin/sh` as its first line, make it executable, and add this to `~/.claude/settings.json`:

```json
"statusLine": { "type": "command", "command": "~/.claude/statusline.sh" }
```

If your status line runs something else, such as a Python script or a single command, do the same and put your present command on the last line.

The lines write one small file for each running Claude Code to `~/.aplusterminal-usage`, which only your user can read. They write the seven fields named in them and nothing else: no folder, no session text, no account. The file of a Claude Code that has ended is deleted when another one starts, once it is two days old. To remove it all, switch it off in the app and delete the lines and that folder.

#### Limits of the reading

- The host needs `ps`, and `tmux` only if you use it. In zellij, screen or a second SSH session inside the terminal, the app cannot tell which Claude Code is on screen, so it shows no context, model or cost. The same goes for a session over meshyy.
- Limits belong to an account, and a reading does not say which one. So the limits and every warning come only from the session on screen. When the app cannot tell which one that is, it shows the limits of the sessions running on the host, marked **Other session** and without a warning, and only if both windows of all that wrote limits in the last 30 minutes end at the same times. One that has been idle for longer is not compared.
- After you switch tmux panes, the chip can take up to 30 seconds to follow, or up to two minutes when it has found no Claude Code for five minutes.
- When the host leaves two looks unanswered, the app stops asking until one of them ends. A look the host never let in stops counting after a minute, but after three of those only a reconnect starts the looks again.
- The numbers are as old as Claude Code's own status line.

`scripts/check-claude-usage.sh` runs the lines and the app's look at them in real shells and a real tmux. The [`ClaudeUsageUITests`](aPlusTerminalUITests/ClaudeUsageUITests.swift) cover the chip with synthetic readings, and the set-up page. Numbers from a real SSH host, VoiceOver speech, physical fold behavior and the Live Activity's expiry while the app is suspended still need device checks.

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

Edit [`project.yml`](project.yml) and rerun `make generate` to update the Xcode project. The Makefile chooses the first available iPhone simulator unless you set `SIM_NAME`. `make test` runs the source checks plus the app's unit and UI tests. The last command builds the App Store target, runs its UI tests and checks the binary for beta-only code.

The `aPlusTerminal` beta scheme includes meshyy and PlusARD, an optional Screen Sharing client for Macs that also shows their High Performance video. `aPlusTerminalAppStore` excludes both. PlusRFB, the VNC client behind every monitor, is in both. Agent notifications have a separate build setting. Real fold detection requires iOS 27.1 or later, a matching or newer SDK and `DUO_SDK_CONDITION=DUO_SDK` on the Xcode build. See [Duo testing](docs/qa/duo-laptop-mode.md) and [Contributing](CONTRIBUTING.md).

The Monitor's own clients come from [a-plus-vnc](https://github.com/AaronCx/a-plus-vnc), a separate package pinned to an exact version. Its tests run in that repository.

### Checking Settings in both builds

`make test` checks that the beta Settings screen includes the meshyy switch and Diagnostics. `make test-appstore` checks that the App Store candidate omits them. Both tests look for shared landmarks through **Third-Party Notices**.

The [Settings walker](aPlusTerminalAppStoreUITests/SettingsFormWalker.swift) checks that consecutive pages share a row. One missed drag can happen midway down the form, so the walker waits for two consecutive drags with unchanged row labels. A gap or an unconfirmed end after 40 drags fails the test. To check that behavior without launching the app, run [SettingsFormWalkerTests](aPlusTerminalAppStoreUITests/SettingsFormWalkerTests.swift) in Xcode with the `aPlusTerminalAppStore` scheme.

### Branches and releases

Open feature PRs against [`develop`](https://github.com/AaronCx/a-plus-terminal/tree/develop), the integration branch for test builds. `main` tracks the latest approved App Store source. See the [changelog](CHANGELOG.md) and [release process](RELEASING.md).

## License

[MIT](LICENSE)
