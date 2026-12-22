// Beta-only (`MESHYY`): see VNCFrameTelemetry.swift.
#if MESHYY
import SwiftUI

/// The Monitor screen's frame-statistics panel (Settings → Diagnostics →
/// Monitor telemetry overlay).
///
/// It polls the collector on its own half-second clock. Nothing in the frame
/// path publishes to SwiftUI for it: the collector is a plain lock-guarded
/// object, not an `@Observable`, so a 60 fps stream costs this view two body
/// passes a second, not sixty.
struct VNCTelemetryOverlay: View {
    let telemetry: VNCFrameTelemetry

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let report = telemetry.report()
            Text(report.lines.joined(separator: "\n"))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.white)
                .padding(6)
                .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
                // The numbers as one line of JSON, for UI tests.
                .accessibilityIdentifier("vnc.telemetry")
                .accessibilityLabel("Monitor telemetry")
                .accessibilityValue(report.json)
        }
        .padding(8)
        .allowsHitTesting(false)
    }
}

/// One number on the Monitor screen: how many new pictures were put on it in
/// the last second (Settings → Diagnostics → FPS counter). It reads the same
/// collector on the same clock as the panel above, which has the number too,
/// so the Monitor shows one of the two.
struct VNCFPSCounter: View {
    let telemetry: VNCFrameTelemetry

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let text = telemetry.report().fpsText
            Text(text)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.black.opacity(0.6), in: Capsule())
                .accessibilityIdentifier("monitor.vncFPSCounter")
                .accessibilityLabel("Frames per second")
                .accessibilityValue(text)
        }
        .padding(8)
        .allowsHitTesting(false)
    }
}
#endif
