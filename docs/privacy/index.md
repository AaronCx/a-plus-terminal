---
title: a+Terminal Privacy Policy
---

# a+Terminal Privacy Policy

**a+Terminal collects no data. None.**

- No analytics or telemetry
- No crash reporting services
- No accounts or sign-in
- No advertising or tracking SDKs
- No servers operated by us

The only traffic a+Terminal sends off your network is the connections **you** initiate to **your own** machines: SSH sessions, and (if you use Monitor mode) a VNC screen-sharing connection, which is view-only until you switch on Control. Both go directly from your iPhone to your machine — never through us, because there is no "us" in the middle. SSH traffic is end-to-end encrypted with standard SSH.

**Monitor (VNC)** connects only to the host you enter — typically your own computer's screen sharing. It opens view-only: nothing you do is sent to the host until you switch on Control mode in that monitor. Then only your own input is sent, directly to your host: pointer movements, taps and scrolling, keystrokes, and any text you dictate, which is transcribed on your iPhone first. Clipboard contents are never sent. Classic VNC's own transport encryption is weak, so we recommend reaching the host over Tailscale (or another VPN) or an SSH tunnel. The VNC password is stored in this device's Keychain.

**On your local network**, a few convenience features talk only to your own machines and never to any third party: server status indicators (and the optional Home-screen widget) check reachability by briefly opening a TCP connection to a saved server's host and port — no data is sent in that probe; "Discover on Network" browses for advertised SSH services when you open it; and "Wake Server" sends a Wake-on-LAN packet when you tap it. All of this stays on your network.

**Attaching an image or file** sends the selected item over that same existing SSH connection to your own server; it is sent nowhere else.

**The optional scroll trace** (TestFlight beta builds only; Settings → Diagnostics → Scroll trace) is a record of how the app handled your recent scroll gestures — which way it sent each swipe and the scroll bytes involved, never what you type. Each record also names the server and terminal session it happened in, and an exported trace includes your iPhone model and iOS version. It is stored only on your iPhone and leaves it only if you share it yourself, through the share sheet or by sending it to your own server's inbox over your SSH connection.

**Claude Code usage** (off until you switch it on for a server) reads small files on your own server. A snippet you add yourself writes one for each Claude Code you run there: its usage limits and their reset times, context use, model name and session cost. While a terminal of that server is on screen, the app reads them over your existing SSH connection about every 30 seconds. The answer holds the figures of every running Claude Code whose file is less than 30 minutes old, up to 24, also those in other terminals, not only of the one on screen. To find the Claude Code on screen, the same command goes through the running processes and tmux clients on your server; only process numbers and terminal names of them come back to the app. All of this is kept in memory only, is never saved or logged, and is sent nowhere. If you also switch on usage warnings in Live Activity, only the time a warning ends is shared with the Live Activity.

**Voice dictation** is transcribed entirely on your iPhone using Apple's on-device speech recognition. a+Terminal refuses to run dictation if on-device recognition is unavailable — it never falls back to cloud transcription.

**Your keys and servers** stay on your device: SSH private keys and saved passwords live in the iOS Keychain (this device only, excluded from backups; keys leave the Keychain only when you explicitly reveal, copy, or export them in Manage Keys), and your server list is a local file containing no secrets.

**Purchases** (tips) are handled by Apple through the App Store. We never see your payment details.

If you have questions, use the support link in the app's Settings tab (it opens the public GitHub issue tracker). Anything you post there is the only way information ever reaches us: when you choose to share it.

_This page mirrors the policy bundled inside the app. Last updated: December 2026_
