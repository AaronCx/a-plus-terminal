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
#endif
