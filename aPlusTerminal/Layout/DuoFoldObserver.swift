import SwiftUI

extension View {
    /// Reports how the iPhone Duo this window is on is folded (`DuoFold`,
    /// global coordinates), and again whenever that changes.
    ///
    /// The fold is read from the division reserved region in the LAYOUT PASS
    /// of a probe that spans the whole window, never from hinge updates:
    /// Apple says not to use those for layout, because reserved-region
    /// updates arrive during a layout pass (which may be animated) and hinge
    /// updates do not line up with it. The probe ignores every safe area so
    /// the band always overlaps it (a view only gets the regions that overlap
    /// it) and its extent never depends on the layout the reading drives.
    ///
    /// The iOS 27.1 call compiles only with `DUO_SDK` (duo.yml and
    /// duo-archive.yml; ci.yml's iOS 26 SDK has no such API). Without it this
    /// reports flat, except for the DEBUG seam `APLUSTERMINAL_TEST_DUO_FOLD`
    /// (TestSeed), which fabricates a fold on any simulator.
    func onDuoFoldChange(_ action: @escaping (DuoFold) -> Void) -> some View {
        background {
            Color.clear
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .onGeometryChange(for: DuoFold.self) { proxy in
                    DuoFoldObserver.read(proxy)
                } action: { fold in
                    action(fold)
                }
        }
    }
}

enum DuoFoldObserver {
    static func read(_ proxy: GeometryProxy) -> DuoFold {
        // Here `frame(in:)` is the probe's SAFE part (below the bars, above
        // the keyboard) and `safeAreaInsets` is how far the probe runs past
        // it, so the two together are the window. Measured on the iOS 27.2
        // simulator: frame y 116...573 plus insets 116 / 301 = 0...874.
        // The regions come in that safe part's coordinates: on the iPhone
        // Duo in the laptop pose, (0, 373.5, 669 x 40) under a frame
        // starting at y 82 is 455.5...495.5 of the 669 x 951 window (margins
        // 20 / 20, the fold line at its middle).
        let safe = proxy.frame(in: .global)
        let insets = proxy.safeAreaInsets
        let window = CGRect(
            x: safe.minX - insets.leading, y: safe.minY - insets.top,
            width: safe.width + insets.leading + insets.trailing,
            height: safe.height + insets.top + insets.bottom)
        #if DEBUG
        if let seeded = TestSeed.duoFold(in: window, contentTop: safe.minY) { return seeded }
        #endif
        #if DUO_SDK
        if #available(iOS 27.1, *) {
            // Active only while partly folded; inactive regions are not
            // returned without `.includeInactive`, and filtered here anyway.
            let regions = proxy.reservedRegions(kind: .division)
                .filter(\.isActive)
                .map(\.frame)
            return DuoFold.reading(regions: regions, localOrigin: safe.origin, window: window, contentTop: safe.minY)
        }
        #endif
        return DuoFold(posture: .flat, band: nil, window: window, contentTop: safe.minY)
    }
}
