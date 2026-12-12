import Foundation
import GameController
import Observation

/// Whether a hardware keyboard is connected (Bluetooth, Smart Connector,
/// USB). UIKit has no public signal for it; GameController's coalesced
/// keyboard is the system's own: non-nil while any keyboard is attached, with
/// connect and disconnect notifications. Laptop mode uses it to show the
/// expanded key palette where the software keyboard would otherwise go.
@MainActor
@Observable
final class HardwareKeyboardMonitor {
    static let shared = HardwareKeyboardMonitor()

    private(set) var isConnected: Bool

    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    private init() {
        isConnected = GCKeyboard.coalesced != nil
        #if DEBUG
        // APLUSTERMINAL_TEST_HARDWARE_KEYBOARD=1: the palette, on a simulator
        // whose Mac keyboard GameController may not report.
        if TestSeed.forcesHardwareKeyboard {
            isConnected = true
            return
        }
        #endif
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: .GCKeyboardDidConnect, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isConnected = true }
            },
            // GameController exposes one coalesced keyboard for all of them,
            // so its disconnect means the last one went.
            center.addObserver(forName: .GCKeyboardDidDisconnect, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isConnected = false }
            },
        ]
    }
}
