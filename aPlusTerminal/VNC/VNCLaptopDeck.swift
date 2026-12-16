import SwiftUI
import UIKit

/// What the Monitor shows below the remote screen in the iPhone Duo's laptop
/// pose: the empty band, then the drawn keyboard and its trackpad. It is the
/// Monitor's bottom inset, as tall as the band and the pane under it.
///
/// The keyboard is there in every state of the session, so the shape under
/// the hands never changes. While nothing can be sent (view-only, or not
/// connected) its keys are dimmed and do nothing, and the trackpad's place
/// says why and has the way into Control: a monitor opens view-only.
struct VNCLaptopDeck: View {
    let session: VNCMonitorSession
    let pose: VNCLaptopPose
    @Binding var topRow: RemoteDeckTopRow
    /// A touch began on the keys.
    var onTouch: () -> Void
    var onDictate: () -> Void

    var body: some View {
        let live = session.state == .connected && session.controlEnabled
        let trackpad = pose.deck.trackpad
        VStack(spacing: 0) {
            // The fold. Nothing to read or touch sits on it.
            Color.clear
                .frame(height: pose.split.band.height)
                .accessibilityHidden(true)
            ZStack(alignment: .topLeading) {
                // Outside the `if`: the same view in every state.
                RemoteDeck(
                    session: session,
                    model: RemoteDeckInput.Model(
                        layout: pose.deck, pc: session.server.effectiveVNCCommandSendsControl, live: live,
                        topRow: topRow, modifierStates: session.modifierStates, capsLockOn: session.capsLockOn,
                        releases: session.drawnKeyReleases),
                    onTouch: onTouch, onDictate: onDictate,
                    onSwitchRow: { topRow = topRow == .shortcuts ? .function : .shortcuts })
                if !live {
                    VNCLaptopDeckNotice(session: session)
                        .frame(width: trackpad.width, height: trackpad.height)
                        .offset(x: trackpad.minX, y: trackpad.minY)
                }
            }
            .frame(width: pose.split.input.width, height: pose.split.input.height)
        }
        // A keyboard is not mirrored, and the layout's x counts from the left.
        .environment(\.layoutDirection, .leftToRight)
        // The pane's frames count from the window's side; the layout has
        // taken the side insets off already.
        .ignoresSafeArea(.container, edges: .horizontal)
    }
}

/// `RemoteDeckView` in SwiftUI: values in, calls on the session out. The view
/// itself lets go of what a finger holds when it leaves its window.
private struct RemoteDeck: UIViewRepresentable {
    let session: VNCMonitorSession
    var model: RemoteDeckInput.Model
    var onTouch: () -> Void
    var onDictate: () -> Void
    var onSwitchRow: () -> Void

    func makeUIView(context: Context) -> RemoteDeckView {
        RemoteDeckView()
    }

    func updateUIView(_ view: RemoteDeckView, context: Context) {
        view.attach(to: session)
        view.onTouch = onTouch
        view.input.onDictate = onDictate
        view.input.onSwitchRow = onSwitchRow
        view.show(model, framebufferSize: session.framebufferSize)
    }
}

/// In the trackpad's place while nothing can be sent.
private struct VNCLaptopDeckNotice: View {
    let session: VNCMonitorSession

    var body: some View {
        VStack(spacing: 6) {
            Text(session.server.name)
                .font(.headline)
                .lineLimit(1)
            Text(detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
            if session.state == .connected {
                // Its own label: the pill's "Enable Control" stays the only
                // button by that name.
                Button {
                    session.setControlEnabled(true)
                } label: {
                    Label("Turn On Control", systemImage: "cursorarrow.motionlines")
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("monitor.deck.enableControl")
            }
        }
        .minimumScaleFactor(0.7)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .environment(\.colorScheme, .dark)
    }

    private var detail: String {
        let address = session.server.displayAddress
        switch session.state {
        case .connected:
            let size = session.framebufferSize
            let pixels = size.width > 0 && size.height > 0 ? " · \(Int(size.width)) × \(Int(size.height))" : ""
            return "View only · \(address)\(pixels)"
        case .idle, .connecting: return "Connecting to \(address)…"
        case .authenticating: return "Authenticating…"
        case .reconnecting: return "Reconnecting…"
        case .suspended: return "Paused"
        case .failed: return "Not connected"
        case .closed: return "Closed"
        }
    }
}

/// The window's own safe-area insets, which the laptop pose is decided with.
/// From UIKit's window and not from SwiftUI's safe area, which has the system
/// keyboard in it (`DuoFoldObserver.read`): a phone that is folded with the
/// keyboard up would find the lower pane taken, keep the Standard layout, and
/// so keep the keyboard up. Always in the Monitor's tree, so that the answer
/// never depends on the layout it drives.
struct MonitorWindowInsets: UIViewRepresentable {
    var onChange: (RemoteDeckInsets) -> Void

    final class Probe: UIView {
        var onChange: (RemoteDeckInsets) -> Void = { _ in }
        private var last: RemoteDeckInsets?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            report()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            report()
        }

        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            report()
        }

        private func report() {
            guard let insets = window?.safeAreaInsets else { return }
            let next = RemoteDeckInsets(bottom: insets.bottom, left: insets.left, right: insets.right)
            guard next != last else { return }
            last = next
            // On the next turn: this can be the middle of a view update.
            Task { @MainActor [weak self] in self?.onChange(next) }
        }
    }

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.isUserInteractionEnabled = false
        probe.backgroundColor = .clear
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) {
        probe.onChange = onChange
    }
}
