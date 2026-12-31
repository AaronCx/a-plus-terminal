import RemoteCore
import SwiftUI
import UIKit

/// The corner of the Monitor its floating pill is parked in. One value for
/// every monitor (`AppSettings.monitorPillCorner`): it is a preference of
/// the hand. The raw values are what is stored.
enum VNCPillCorner: String, CaseIterable, Sendable {
    case topLeading, topTrailing, bottomLeading, bottomTrailing

    static let margin: CGFloat = 12

    /// Where the pill's frame goes for this corner, inside `area` (the safe
    /// area less the keyboard, and above the fold in the laptop pose).
    func frame(pill: CGSize, in area: CGRect) -> CGRect {
        let inner = area.insetBy(dx: Self.margin, dy: Self.margin)
        let leading = self == .topLeading || self == .bottomLeading
        let top = self == .topLeading || self == .topTrailing
        return CGRect(x: leading ? inner.minX : inner.maxX - pill.width,
                      y: top ? inner.minY : inner.maxY - pill.height,
                      width: pill.width, height: pill.height)
    }

    /// The corner a drag that ends with the pill's centre at `point` snaps to.
    static func nearest(to point: CGPoint, in area: CGRect) -> VNCPillCorner {
        let leading = point.x < area.midX
        let top = point.y < area.midY
        switch (top, leading) {
        case (true, true): return .topLeading
        case (true, false): return .topTrailing
        case (false, true): return .bottomLeading
        case (false, false): return .bottomTrailing
        }
    }

    /// What VoiceOver calls the action that parks the pill here.
    var moveActionName: String {
        switch self {
        case .topLeading: "Move to top left"
        case .topTrailing: "Move to top right"
        case .bottomLeading: "Move to bottom left"
        case .bottomTrailing: "Move to bottom right"
        }
    }
}

/// One item of the pill. The cases are in the order the pill lays them out.
enum VNCPillItem: String, CaseIterable, Sendable {
    /// The way out of the Monitor: a menu, so nothing disconnects on one tap.
    case close
    case keyboard
    /// The Control switch: "Enable Control" while view-only, a menu after.
    case pointer
    case quality
    #if MESHYY
    /// The host's displays, one or all: with a backend that can choose
    /// (PlusARD, beta builds) and a host with two or more.
    case displays
    /// The host's sound, on or off: with a backend that can bring it.
    case sound
    #endif
    case popOut
}

enum VNCPillItems {
    /// The items the pill shows, in order. An item whose action cannot work
    /// is not shown. Close always is: with no navigation bar, the pill is
    /// the only way out of the Monitor. No keyboard item in the laptop pose:
    /// the system keyboard never comes up there. `displayChoice` is the
    /// session's `canChooseDisplay` and `sound` its `hasSound`, which only a
    /// beta build has.
    static func visible(state: VNCMonitorSessionState, controlEnabled: Bool, pipAvailable: Bool,
                        laptopPose: Bool = false, displayChoice: Bool = false,
                        sound: Bool = false) -> [VNCPillItem] {
        let connected = state == .connected
        var items: [VNCPillItem] = [.close]
        if controlEnabled, !laptopPose, connected || state == .reconnecting {
            items.append(.keyboard)
        }
        if connected {
            items.append(.pointer)
            items.append(.quality)
            #if MESHYY
            if displayChoice {
                items.append(.displays)
            }
            if sound {
                items.append(.sound)
            }
            #endif
            if pipAvailable {
                items.append(.popOut)
            }
        }
        return items
    }
}

/// How wide the pill's items are: 44 points, as wide as they are high, and
/// less only where that many do not fit. With every item the pill takes 355
/// points. That fits the 366 and more that an iPhone 390 points wide or
/// wider leaves between the margins. It is 4 too many for one of 375 points
/// (iPhone SE), and 59 for one of 320 (Display Zoom): there the pill would
/// lie over the edge, and what it lost would be the grip and Close.
enum VNCPillWidth {
    static let widestItem: CGFloat = 44
    /// Narrower than this the symbols would touch.
    static let narrowestItem: CGFloat = 32
    static let grip: CGFloat = 32
    /// The divider after Close, with the room around it.
    static let divider: CGFloat = 9
    /// After the last item.
    static let end: CGFloat = 6

    /// The width of each of `count` items in an area `width` wide.
    static func item(count: Int, in width: CGFloat) -> CGFloat {
        let room = width - 2 * VNCPillCorner.margin - pill(count: count, item: 0)
        return min(widestItem, max(narrowestItem, (room / CGFloat(count)).rounded(.down)))
    }

    /// The whole pill.
    static func pill(count: Int, item: CGFloat) -> CGFloat {
        grip + CGFloat(count) * item + (count > 1 ? divider : 0) + end
    }
}

/// When the pill rests: three seconds after the last thing that woke it, it
/// fades to a ghost that stays where it is and still acts on the first tap.
/// Every touch on the canvas belongs to the host, so no gesture is left that
/// could bring back a control nobody can see: it never disappears.
struct VNCPillRest: Equatable {
    /// How long the pill stays fully visible after the last thing that woke it.
    static let delay: TimeInterval = 3
    static let fadeToRest: TimeInterval = 0.35
    static let wake: TimeInterval = 0.15

    /// False: the way out stays plain beside a status card.
    var connected: Bool
    /// VoiceOver or Switch Control is on.
    var assistiveTechnology = false
    /// One of the pill's menus is open.
    var menuOpen = false
    var dragging = false

    var keptAwake: Bool {
        !connected || assistiveTechnology || menuOpen || dragging
    }

    /// Whether the pill rests `idle` seconds after the last thing that woke it.
    func isResting(idleFor idle: TimeInterval) -> Bool {
        !keptAwake && idle >= Self.delay
    }
}

/// How the pill is drawn, awake and at rest.
///
/// At rest it is a ghost, but one that can be read over anything: it is the
/// only way out of the Monitor, and a remote desktop is mostly white pages.
/// So its symbols fade and what is under them does not fade with them. Awake
/// that is the system's material; at rest it is plain black at a strength
/// that keeps the symbols apart from it over white and over black alike (at
/// least three to one, the least a control may have). A faint material
/// cannot: over a white page the symbols and the pill both turn light grey.
struct VNCPillLook: Equatable {
    /// The symbols, the grip and the edge: white, at this opacity.
    var symbols: Double
    /// The system's dark material under them.
    var material: Double
    /// Black under them.
    var shade: Double

    static let awake = VNCPillLook(symbols: 1, material: 1, shade: 0)

    static func of(resting: Bool, increasedContrast: Bool) -> VNCPillLook {
        guard resting else { return awake }
        return increasedContrast
            ? VNCPillLook(symbols: 0.9, material: 0, shade: 0.8)
            : VNCPillLook(symbols: 0.65, material: 0, shade: 0.65)
    }
}

/// What choosing an entry of one of the pill's menus does.
enum VNCPillChoice: Equatable, Sendable {
    /// Leaves the Monitor and keeps the monitor connected in the list.
    case backToSessions
    /// Ends the monitor and leaves.
    case disconnect
    /// Control off.
    case viewOnly
    /// Trackpad or Touch, saved for this monitor.
    case pointerMode(VNCPointerMode)
    #if MESHYY
    /// One display of the host, or all of them (nil).
    case display(UInt32?)
    #endif
    case quality(VNCQuality)
}

/// One of the pill's menus as a value: a first line that cannot be chosen,
/// and the entries under it.
struct VNCPillMenu: Equatable {
    struct Entry: Equatable {
        var title: String
        var symbol: String?
        /// Ticked: the one that is in effect.
        var isOn = false
        var isDestructive = false
        /// A divider sets this entry, and the ones after it, apart from the
        /// ones before.
        var afterDivider = false
        var choice: VNCPillChoice
    }

    var title: String
    var entries: [Entry]

    /// Close: titled with the monitor's name, which no navigation bar shows
    /// any more. Nothing here disconnects on the tap that opens it.
    static func close(name: String, state: VNCMonitorSessionState) -> VNCPillMenu {
        VNCPillMenu(title: name, entries: [
            Entry(title: "Back to Sessions", symbol: "rectangle.stack", choice: .backToSessions),
            // Failed or paused, there is nothing left to disconnect.
            Entry(title: state.isActiveConnection ? "Disconnect" : "Close", symbol: "xmark.circle",
                  isDestructive: true, choice: .disconnect),
        ])
    }

    /// The pointer item with Control on: the two pointer modes, the one in
    /// effect ticked, and under a divider the way back to view-only.
    static func pointer(mode: VNCPointerMode) -> VNCPillMenu {
        VNCPillMenu(title: "Pointer Mode", entries: [
            Entry(title: pointerTitle(.trackpad), symbol: pointerSymbol(.trackpad), isOn: mode == .trackpad,
                  choice: .pointerMode(.trackpad)),
            Entry(title: pointerTitle(.touch), symbol: pointerSymbol(.touch), isOn: mode == .touch,
                  choice: .pointerMode(.touch)),
            Entry(title: "View Only", symbol: "cursorarrow.slash", afterDivider: true, choice: .viewOnly),
        ])
    }

    /// What a pointer mode is called, here and as the pointer item's value.
    static func pointerTitle(_ mode: VNCPointerMode) -> String {
        switch mode {
        case .trackpad: "Trackpad"
        case .touch: "Touch"
        }
    }

    /// The pointer item's symbol with Control on.
    static func pointerSymbol(_ mode: VNCPointerMode) -> String {
        switch mode {
        case .trackpad: "rectangle.and.hand.point.up.left"
        case .touch: "hand.tap"
        }
    }

    /// Quality: the first line is the kind of session and the remote
    /// screen's size, and the preset in effect is ticked.
    static func quality(current: VNCQuality, framebufferSize size: CGSize, session: String = "VNC") -> VNCPillMenu {
        let title = size.width > 0 && size.height > 0
            ? "\(session) · \(Int(size.width)) × \(Int(size.height))"
            : session
        return VNCPillMenu(title: title, entries: VNCQuality.allCases.map { quality in
            Entry(title: quality.title, isOn: quality == current, choice: .quality(quality))
        })
    }
}

#if MESHYY
// Beta only until 6f, like PlusARD: no other backend runs more than one kind
// of session, encrypts one, or can choose a display, so in the App Store
// build none of this could ever show.
extension VNCPillMenu {
    /// Quality with the mode the backend reported: its name, encrypted or
    /// not, and the notice of what was given up under it.
    ///
    /// Plain VNC that gave nothing up reads as it does with no report at all:
    /// "VNC". Our VNC client names its session only after it had to try a
    /// host again, and that session is no other than the one before.
    static func quality(current: VNCQuality, framebufferSize size: CGSize, mode: RemoteSessionMode?) -> VNCPillMenu {
        guard let mode, mode.isEncrypted || mode.notice != nil else {
            return quality(current: current, framebufferSize: size, session: mode?.name ?? "VNC")
        }
        var menu = quality(current: current, framebufferSize: size,
                           session: "\(mode.name), \(mode.isEncrypted ? "encrypted" : "not encrypted")")
        if let notice = mode.notice {
            menu.title += "\n\(notice)"
        }
        return menu
    }

    /// The host's displays: all of them together first, then each by its
    /// place in the host's list, the main one marked, with its size. The one
    /// shown is ticked.
    static func displays(_ displays: [RemoteDisplay], current: UInt32?) -> VNCPillMenu {
        var entries = [Entry(title: "All Displays", symbol: "rectangle.on.rectangle", isOn: current == nil,
                             choice: .display(nil))]
        for (index, display) in displays.enumerated() {
            let main = display.isMain ? " (main)" : ""
            entries.append(Entry(title: "Display \(index + 1)\(main) · \(display.pixelSize.width) × \(display.pixelSize.height)",
                                 isOn: current == display.id, afterDivider: index == 0,
                                 choice: .display(display.id)))
        }
        return VNCPillMenu(title: "Displays", entries: entries)
    }
}
#endif

/// The Monitor's floating toolbar: the way out, the keyboard, the Control
/// switch, Quality and the pop-out (in beta builds also the displays and the
/// sound of a Mac that has them), in a capsule that rests after three
/// seconds and can be dragged to any corner.
struct VNCMonitorPill: View {
    let session: VNCMonitorSession
    /// The space the pill may use, in the coordinates of the view it is
    /// placed in: the safe area less the keyboard, and above the fold in the
    /// laptop pose.
    var area: CGRect
    var keyboardUp: Bool
    /// iPhone Duo laptop pose: the keyboard is drawn below the fold.
    var laptopPose = false
    /// The pill's state, for whoever shows it elsewhere.
    @Binding var resting: Bool
    var onKeyboard: () -> Void
    /// One of the pill's menus opened (true) or closed.
    var onMenu: (Bool) -> Void = { _ in }
    /// Leaves the Monitor. The session stays as it is.
    var onLeave: () -> Void

    @Environment(VNCMonitorManager.self) private var vncManager
    @Environment(ServerStore.self) private var servers
    @Environment(PiPCoordinator.self) private var pip
    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControl
    @Environment(\.colorSchemeContrast) private var contrast

    /// Measured; the first guess is three items.
    @State private var size = CGSize(width: 179, height: VNCMonitorPill.height)
    /// The finger's travel while it drags the pill. Goes back to nil by
    /// itself however the drag ends, a cancelled one included.
    @GestureState(resetTransaction: Transaction(animation: .snappy(duration: 0.3)))
    private var dragTranslation: CGSize?
    /// Reduce Motion: where the pill was let go, while it fades out there.
    @State private var letGoAt: CGSize?
    @State private var fadedForMove = false
    /// The three seconds are up.
    @State private var idle = false
    /// Counts what wakes the pill and is no state of the session.
    @State private var activity = 0
    @State private var openMenus: Set<VNCPillItem> = []

    static let height: CGFloat = 44

    /// What wakes the pill when it changes.
    private struct Wake: Equatable {
        var activity: Int
        var state: VNCMonitorSessionState
        var controlEnabled: Bool
        var keyboardUp: Bool
    }

    #if DEBUG
    /// Hands a unit test the pill each time the screen has made it anew: what
    /// it says and what a press on it does. A test cannot find an item that
    /// is SwiftUI's own button, because without an assistive technology or
    /// XCUITest running there are no accessibility elements.
    static var made: ((VNCMonitorPill) -> Void)?
    #endif

    var body: some View {
        #if DEBUG
        let _ = Self.made?(self)
        #endif
        let items = VNCPillItems.visible(state: session.state, controlEnabled: session.controlEnabled,
                                         pipAvailable: pip.isAvailable, laptopPose: laptopPose,
                                         displayChoice: displayChoice, sound: hasSound)
        let itemWidth = VNCPillWidth.item(count: items.count, in: area.width)
        let rest = VNCPillRest(connected: session.state == .connected,
                               assistiveTechnology: voiceOver || switchControl,
                               // Of an item that is still there.
                               menuOpen: !openMenus.isDisjoint(with: items),
                               dragging: dragTranslation != nil)
        let isResting = rest.isResting(idleFor: idle ? VNCPillRest.delay : 0)
        let home = settings.monitorPillCorner.frame(pill: size, in: area)
        let offset = dragTranslation ?? letGoAt ?? .zero
        // The ghost is drawn by its styles, not by the view's opacity: a
        // view at 35 percent opacity takes no touches (seen on iOS 26.5: at
        // 60 percent it still does), and a resting pill acts on the first tap.
        let look = VNCPillLook.of(resting: isResting, increasedContrast: contrast == .increased)
        HStack(spacing: 0) {
            grip
                .gesture(drag(from: home))
            ForEach(items, id: \.self) { item in
                itemView(item, home: home)
                    .frame(width: itemWidth, height: Self.height)
                if item == .close, items.count > 1 {
                    // Keeps the way out apart from the rest.
                    Color(.separator).opacity(look.symbols)
                        .frame(width: 1, height: 20)
                        .frame(width: VNCPillWidth.divider, height: Self.height)
                        .contentShape(Rectangle())
                        .gesture(drag(from: home))
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(.trailing, VNCPillWidth.end)
        .frame(height: Self.height)
        .foregroundStyle(.primary.opacity(look.symbols))
        .background(.regularMaterial.opacity(look.material), in: Capsule())
        .background(.black.opacity(look.shade), in: Capsule())
        // Without it the capsule's edge is lost over a dark remote desktop.
        .overlay(Capsule().strokeBorder(.white.opacity((contrast == .increased ? 0.35 : 0.14) * look.symbols),
                                        lineWidth: 0.5))
        .contentShape(Capsule())
        // The Monitor is black whatever the app's theme.
        .environment(\.colorScheme, .dark)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .simultaneousGesture(TapGesture().onEnded { activity += 1 })
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("monitor.pill")
        .accessibilityLabel("Monitor Controls")
        .accessibilityValue(isResting ? "resting" : "visible")
        // What a drag does, for whoever cannot drag.
        .accessibilityActions {
            ForEach(VNCPillCorner.allCases, id: \.self) { corner in
                Button(corner.moveActionName) { park(at: corner, letGoAt: .zero) }
            }
        }
        .scaleEffect(dragTranslation == nil ? 1 : 1.04)
        .opacity(fadedForMove ? 0 : 1)
        .animation(.easeOut(duration: isResting ? VNCPillRest.fadeToRest : VNCPillRest.wake), value: isResting)
        .position(x: home.midX + offset.width, y: home.midY + offset.height)
        .task(id: Wake(activity: activity, state: session.state, controlEnabled: session.controlEnabled,
                       keyboardUp: keyboardUp)) {
            idle = false
            try? await Task.sleep(for: .seconds(VNCPillRest.delay))
            guard !Task.isCancelled else { return }
            idle = true
        }
        .onChange(of: isResting, initial: true) { _, now in
            resting = now
        }
        .onChange(of: items) { _, now in
            // The connection dropped while a menu was open, and its item
            // went away. UIKit closes such a menu and says so (seen on iOS
            // 26.5 and 27.2). Should it ever not, the pill would stay awake
            // and the owner would leave the keys to nobody: both are put
            // right here, from what is still there.
            let wasOpen = !openMenus.isEmpty
            openMenus.formIntersection(now)
            if wasOpen, openMenus.isEmpty { onMenu(false) }
        }
    }

    // MARK: - Moving

    /// What the pill is meant to be held by to drag it: its leading end. The
    /// divider and the items that act on a tap can be dragged too. An item
    /// that opens a menu cannot: it opens the menu the moment it is touched
    /// (seen on iOS 26.5: the pill stayed where it was and the menu came up).
    private var grip: some View {
        Capsule()
            .fill(.foreground)
            .frame(width: 4, height: 18)
            .frame(width: VNCPillWidth.grip, height: Self.height)
            .contentShape(Rectangle())
            .accessibilityHidden(true)
    }

    private func drag(from home: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .updating($dragTranslation) { value, translation, _ in
                translation = value.translation
            }
            .onEnded { value in
                // Where a flick would carry the pill's centre.
                let end = CGPoint(x: home.midX + value.predictedEndTranslation.width,
                                  y: home.midY + value.predictedEndTranslation.height)
                park(at: VNCPillCorner.nearest(to: end, in: area), letGoAt: value.translation)
            }
    }

    /// Parks the pill at `corner` and saves it. `letGoAt` is how far from
    /// its corner the finger left it.
    private func park(at corner: VNCPillCorner, letGoAt translation: CGSize) {
        guard reduceMotion else {
            withAnimation(.snappy(duration: 0.3)) {
                settings.monitorPillCorner = corner
            }
            activity += 1
            return
        }
        // Reduce Motion: the pill does not travel. It fades out where it is
        // and in at the new corner.
        letGoAt = translation
        withAnimation(.easeOut(duration: 0.15)) { fadedForMove = true }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.15))
            settings.monitorPillCorner = corner
            letGoAt = nil
            withAnimation(.easeOut(duration: 0.15)) { fadedForMove = false }
            activity += 1
        }
    }

    // MARK: - Items

    private var displayChoice: Bool {
        #if MESHYY
        session.canChooseDisplay
        #else
        false
        #endif
    }

    private var hasSound: Bool {
        #if MESHYY
        session.hasSound
        #else
        false
        #endif
    }

    @ViewBuilder
    private func itemView(_ item: VNCPillItem, home: CGRect) -> some View {
        switch item {
        case .close:
            menuItem(.close, menu: .close(name: session.server.name, state: session.state),
                     symbol: "xmark", label: "Close")
        case .keyboard:
            let name = keyboardUp ? "keyboard.chevron.compact.down" : "keyboard"
            buttonItem(.keyboard, symbol: name, label: keyboardUp ? "Hide Keyboard" : "Show Keyboard",
                       action: onKeyboard)
                .highPriorityGesture(drag(from: home))
        case .pointer:
            // The Control switch. A monitor opens view-only, and the first
            // tap here is the user's explicit choice to send input to the
            // host.
            if session.controlEnabled {
                // The monitor is in its saved pointer mode, and the menu
                // changes it for this monitor from now on.
                let mode = session.server.effectiveVNCPointerMode
                menuItem(.pointer, menu: .pointer(mode: mode), symbol: VNCPillMenu.pointerSymbol(mode),
                         label: "Pointer Mode", value: VNCPillMenu.pointerTitle(mode))
            } else {
                buttonItem(.pointer, symbol: "cursorarrow.slash", label: "Enable Control") {
                    session.setControlEnabled(true)
                }
                .highPriorityGesture(drag(from: home))
            }
        case .quality:
            let current = session.server.effectiveVNCQuality
            #if MESHYY
            let encrypted = session.mode?.isEncrypted == true
            menuItem(.quality, menu: .quality(current: current, framebufferSize: session.framebufferSize,
                                              mode: session.mode),
                     symbol: "dial.medium", label: "Quality and Mode",
                     value: encrypted ? "\(current.title), encrypted" : current.title)
                // The lock: the session is encrypted.
                .overlay(alignment: .topTrailing) {
                    if encrypted {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 8, weight: .bold))
                            .padding(4)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
            #else
            menuItem(.quality, menu: .quality(current: current, framebufferSize: session.framebufferSize),
                     symbol: "dial.medium", label: "Quality and Mode", value: current.title)
            #endif
        #if MESHYY
        case .displays:
            menuItem(.displays, menu: .displays(session.displays, current: session.currentDisplay),
                     symbol: "display.2", label: "Displays",
                     value: session.currentDisplay == nil ? "All Displays" : "One Display")
        case .sound:
            buttonItem(.sound, symbol: session.soundOn ? "speaker.wave.2" : "speaker.slash",
                       label: "Sound from the Mac") {
                session.setSoundOn(!session.soundOn)
            }
            .accessibilityValue(session.soundOn ? "On" : "Off")
            .highPriorityGesture(drag(from: home))
        #endif
        case .popOut:
            buttonItem(.popOut, symbol: "pip.enter", label: "Pop Out Monitor") {
                pip.popOut(vnc: session)
            }
            .highPriorityGesture(drag(from: home))
        }
    }

    /// Fills its item, so that all of it takes the tap.
    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 17, weight: .medium))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
    }

    /// An item that acts on a tap.
    private func buttonItem(_ item: VNCPillItem, symbol name: String, label: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            symbol(name)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier("monitor.pill.\(item.rawValue)")
        .accessibilityShowsLargeContentViewer { Label(label, systemImage: name) }
    }

    /// An item that opens a menu: the symbol, over the button that owns the
    /// menu. An open menu keeps the pill awake, and closing it wakes it.
    private func menuItem(_ item: VNCPillItem, menu: VNCPillMenu, symbol name: String, label: String,
                          value: String? = nil) -> some View {
        VNCPillMenuButton(menu: menu, symbol: name, label: label, value: value,
                          identifier: "monitor.pill.\(item.rawValue)",
                          onChoose: perform,
                          onOpenChange: { open in
                              if open {
                                  openMenus.insert(item)
                              } else {
                                  openMenus.remove(item)
                                  activity += 1
                              }
                              onMenu(open)
                          })
            .overlay {
                symbol(name)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }

    private func perform(_ choice: VNCPillChoice) {
        switch choice {
        case .backToSessions:
            onLeave()
        case .disconnect:
            vncManager.disconnect(session)
            onLeave()
        case .viewOnly:
            session.setControlEnabled(false)
        case .pointerMode(let mode):
            // The one that is in effect already: nothing to let go of.
            guard mode != session.server.effectiveVNCPointerMode else { return }
            vncManager.setPointerMode(mode, for: session, in: servers)
        #if MESHYY
        case .display(let id):
            guard id != session.currentDisplay else { return }
            session.chooseDisplay(id)
        #endif
        case .quality(let quality):
            // The one that is in effect already: nothing to reconnect for.
            guard quality != session.server.effectiveVNCQuality else { return }
            vncManager.setQuality(quality, for: session, in: servers)
        }
    }
}

/// The button behind a pill item that opens a menu. It draws nothing: the
/// pill draws the symbol over it.
///
/// UIKit's button and not SwiftUI's `Menu`, because the pill has to know for
/// how long a menu is open (it does not rest meanwhile). `Menu` only tells
/// when one opens: its content's `onDisappear` arrives long after the menu
/// has closed (seen on iOS 26.5).
private struct VNCPillMenuButton: UIViewRepresentable {
    var menu: VNCPillMenu
    /// For the large content viewer.
    var symbol: String
    var label: String
    var value: String?
    var identifier: String
    var onChoose: (VNCPillChoice) -> Void
    var onOpenChange: (Bool) -> Void

    func makeUIView(context: Context) -> MenuButton {
        let button = MenuButton(frame: .zero)
        button.showsMenuAsPrimaryAction = true
        button.showsLargeContentViewer = true
        button.addInteraction(UILargeContentViewerInteraction())
        return button
    }

    func updateUIView(_ button: MenuButton, context: Context) {
        button.onChoose = onChoose
        button.onOpenChange = onOpenChange
        button.accessibilityLabel = label
        button.accessibilityValue = value
        button.accessibilityIdentifier = identifier
        button.largeContentTitle = label
        button.largeContentImage = UIImage(systemName: symbol)
        // Only when it changed: a menu that is open is not replaced under
        // the finger by an update that changes nothing in it.
        guard button.shown != menu else { return }
        button.shown = menu
        // Each run of entries between two dividers is a group of its own;
        // a menu with no divider is one flat list.
        var groups: [[UIAction]] = []
        for entry in menu.entries {
            let action = UIAction(title: entry.title,
                                  image: entry.symbol.flatMap { UIImage(systemName: $0) },
                                  attributes: entry.isDestructive ? .destructive : [],
                                  state: entry.isOn ? .on : .off) { [weak button] _ in
                button?.onChoose?(entry.choice)
            }
            if entry.afterDivider || groups.isEmpty {
                groups.append([action])
            } else {
                groups[groups.count - 1].append(action)
            }
        }
        let children: [UIMenuElement] = groups.count == 1
            ? groups[0]
            : groups.map { UIMenu(title: "", options: .displayInline, children: $0) }
        button.menu = UIMenu(title: menu.title, children: children)
    }

    final class MenuButton: UIButton {
        var shown: VNCPillMenu?
        var onChoose: ((VNCPillChoice) -> Void)?
        var onOpenChange: ((Bool) -> Void)?

        /// The button's own place. On iOS 27.2 the first button of the pill
        /// said it was as large as the pill, which is the accessibility
        /// container around it; VoiceOver activates the middle of what an
        /// element says, and that was another item.
        override var accessibilityFrame: CGRect {
            get { UIAccessibility.convertToScreenCoordinates(bounds, in: self) }
            set {}
        }

        override var accessibilityActivationPoint: CGPoint {
            get { CGPoint(x: accessibilityFrame.midX, y: accessibilityFrame.midY) }
            set {}
        }

        override func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                             willDisplayMenuFor configuration: UIContextMenuConfiguration,
                                             animator: (any UIContextMenuInteractionAnimating)?) {
            super.contextMenuInteraction(interaction, willDisplayMenuFor: configuration, animator: animator)
            onOpenChange?(true)
        }

        override func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                             willEndFor configuration: UIContextMenuConfiguration,
                                             animator: (any UIContextMenuInteractionAnimating)?) {
            super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
            onOpenChange?(false)
        }
    }
}
