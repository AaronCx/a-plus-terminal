import CoreGraphics
import SwiftUI

/// iPhone Duo laptop mode for the Monitor, as geometry: the remote screen
/// above the fold (`screen`, the split's content), nothing on the band, and
/// the deck (trackpad or connection info) on the input side, inset from its
/// edges (`surface`). From the terminal's own split, setting and fold
/// reading (`DuoFold.laptopSplit`).
struct VNCMonitorLaptopLayout: Equatable {
    let split: DuoLaptopSplit

    /// Shorter than this below the fold, there is no usable trackpad: the
    /// Monitor keeps its normal layout.
    static let minimumInputHeight: CGFloat = 160
    /// Shorter than this above the fold, the remote screen is not worth
    /// showing there: the normal layout again.
    static let minimumScreenHeight: CGFloat = 120
    /// The surface's margin inside the input side.
    static let margin: CGFloat = 12
    /// Its bottom margin: off the home indicator, whose swipe is the system's.
    static let bottomMargin: CGFloat = 24

    /// nil: the normal layout (not the laptop pose, the setting off, or too
    /// little room on either side of the fold).
    init?(fold: DuoFold, enabled: Bool) {
        guard let split = fold.laptopSplit(enabled: enabled),
              split.input.height >= Self.minimumInputHeight,
              split.content.height >= Self.minimumScreenHeight else { return nil }
        self.split = split
    }

    /// Where the remote screen is drawn, aspect-fit and zoomable.
    var screen: CGRect { split.content }

    /// The Monitor's bottom inset: the band and the deck below it, from the
    /// band's top edge to the bottom of the window.
    var deckHeight: CGFloat { split.band.height + split.input.height }

    /// The trackpad, or the connection info, inside the input side.
    var surface: CGRect {
        let input = split.input
        return CGRect(x: input.minX + Self.margin, y: input.minY + Self.margin,
                      width: max(0, input.width - 2 * Self.margin),
                      height: max(0, input.height - Self.margin - Self.bottomMargin))
    }
}

/// What the Monitor shows below the fold in laptop mode: an empty band, then
/// the trackpad in Control mode, or the connection info and a button that
/// turns Control on in view-only mode (or while not connected).
struct VNCMonitorLaptopDeck: View {
    let session: VNCMonitorSession
    let layout: VNCMonitorLaptopLayout
    /// Raises the Monitor's keyboard, or puts it away: the same wish the
    /// pill's keyboard item toggles.
    var onKeyboard: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            // The fold. Nothing to read or touch sits on it.
            Color.clear
                .frame(height: layout.split.band.height)
                .accessibilityHidden(true)
            surface
                .padding(.horizontal, VNCMonitorLaptopLayout.margin)
                .padding(.top, VNCMonitorLaptopLayout.margin)
                .padding(.bottom, VNCMonitorLaptopLayout.bottomMargin)
                .frame(maxWidth: .infinity)
                .frame(height: layout.split.input.height)
                .background(Color(.secondarySystemBackground))
        }
        .frame(height: layout.deckHeight)
    }

    @ViewBuilder
    private var surface: some View {
        if session.state == .connected && session.controlEnabled {
            VNCMonitorTrackpad(session: session, onKeyboard: onKeyboard)
        } else {
            VNCMonitorConnectionInfo(session: session)
        }
    }
}

/// The trackpad surface with its keyboard button.
private struct VNCMonitorTrackpad: View {
    let session: VNCMonitorSession
    var onKeyboard: () -> Void

    var body: some View {
        VNCTrackpadSurface(session: session)
            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(alignment: .top) {
                Text("Tap to click · two fingers to right-click or scroll")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.top, 10)
                    .padding(.horizontal, 12)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .overlay(alignment: .bottomTrailing) {
                Button(action: onKeyboard) {
                    Image(systemName: "keyboard")
                        .font(.title3)
                        .frame(width: 32, height: 28)
                }
                .buttonStyle(.bordered)
                .padding(10)
                // Not "Show Keyboard" (the pill's): one label, one button.
                .accessibilityLabel("Open Keyboard")
                .accessibilityIdentifier("monitorTrackpad.keyboard")
            }
    }
}

/// View-only (or not connected): who this monitor is connected to, and the
/// way into Control.
private struct VNCMonitorConnectionInfo: View {
    let session: VNCMonitorSession

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(session.server.name)
                        .font(.headline)
                    row("Address", session.server.displayAddress)
                    if !session.server.username.isEmpty {
                        row("User", session.server.username)
                    }
                    let size = session.framebufferSize
                    if size.width > 0, size.height > 0 {
                        row("Resolution", "\(Int(size.width)) × \(Int(size.height))")
                    }
                    if let since = session.connectedAt {
                        row("Connected since", since.formatted(date: .omitted, time: .shortened))
                    } else {
                        row("Status", status)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if session.state == .connected {
                    // Its own label and identifier: the pill's "Enable
                    // Control" stays the only button by that name.
                    Button {
                        session.setControlEnabled(true)
                    } label: {
                        Label("Turn On Control", systemImage: "cursorarrow.motionlines")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .accessibilityIdentifier("monitorInfo.enableControl")
                    Text("View-only. Control turns this half into a trackpad for \(session.server.name).")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(16)
            .frame(maxWidth: 440)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var status: String {
        switch session.state {
        case .idle, .connecting: "Connecting…"
        case .authenticating: "Authenticating…"
        case .reconnecting: "Reconnecting…"
        case .suspended: "Paused"
        case .failed: "Not connected"
        case .closed: "Closed"
        case .connected: "Connected"
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        LabeledContent(label) {
            Text(value)
                .monospacedDigit()
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .font(.subheadline)
    }
}
