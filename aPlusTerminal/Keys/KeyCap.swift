import SwiftUI

/// What is drawn on a key.
enum KeyFace: Equatable {
    case text(String)
    /// The name of a system symbol.
    case symbol(String)
}

/// One key of a key bar: what it looks like and what it is called. What it
/// does is the bar's.
protocol BarKey: Identifiable {
    /// Also the key's accessibility identifier.
    var id: String { get }
    var face: KeyFace { get }
    /// What VoiceOver says, and what the large content viewer shows.
    var label: String { get }
}

/// A key as it is drawn, on the keyboard's grid. The key fills its grid cell
/// less three points on each side; the whole cell takes the touch. The
/// colours are those of the environment's colour scheme.
struct KeyCap: ButtonStyle {
    var highlighted = false
    var locked = false
    var dot = false
    /// Told whether a finger is on the key, when one landed or left.
    var onPressChange: ((Bool) -> Void)?

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(highlighted ? Color.white : Color.primary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                RoundedRectangle(cornerRadius: 6)
                    .fill(highlighted
                        ? Color.accentColor
                        : Color(configuration.isPressed ? .secondarySystemFill : .tertiarySystemFill))
            }
            .overlay(alignment: .bottom) {
                // Locked is told by shape, not by a second colour.
                if locked {
                    Capsule()
                        .fill(Color.white)
                        .frame(width: 14, height: 2)
                        .padding(.bottom, 4)
                }
            }
            .overlay(alignment: .topTrailing) {
                // Caps Lock is on, on the hardware keyboard.
                if dot {
                    Circle()
                        .fill(highlighted ? Color.white : Color.accentColor)
                        .frame(width: 4, height: 4)
                        .padding(4)
                }
            }
            .padding(3)
            .contentShape(Rectangle())
            .modifier(PressWatch(isPressed: configuration.isPressed, onChange: onPressChange))
    }
}

/// Tells whether a finger is on a button, each time that has changed.
///
/// When the main thread was busy, several changes come in one drawing. SwiftUI
/// draws all of them first and then calls for them one after the other, two
/// calls at most and the last one not always for the last change. So what
/// counts is how the button was drawn last, not the change of the call: a
/// finger that has left would be taken for one that stays.
private struct PressWatch: ViewModifier {
    let isPressed: Bool
    let onChange: ((Bool) -> Void)?

    /// How the button was drawn last. No observed state: nothing is drawn
    /// from it.
    private final class Drawn {
        var isPressed = false
    }
    @State private var drawn = Drawn()

    func body(content: Content) -> some View {
        drawn.isPressed = isPressed
        return content.onChange(of: isPressed) { onChange?(drawn.isPressed) }
    }
}

extension View {
    /// What every key of a bar says of itself: its name, its identifier, and
    /// what the large content viewer shows for it.
    func named(after key: some BarKey) -> some View {
        accessibilityLabel(key.label)
            .accessibilityIdentifier(key.id)
            .accessibilityShowsLargeContentViewer { KeyLargeContent(key: key) }
    }
}

/// A key that acts when the finger lifts inside it. On release, because a
/// swipe across the paged strip must not type the key it started on.
struct KeyButton<Key: BarKey>: View {
    let key: Key
    /// Another face than the key's own (Secure Typing, when it is on).
    var face: KeyFace?
    var highlighted = false
    var locked = false
    var dot = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            KeyFaceView(face: face ?? key.face)
        }
        .buttonStyle(KeyCap(highlighted: highlighted, locked: locked, dot: dot))
        .named(after: key)
    }
}

/// A key that is down for as long as a finger is on it: an arrow, which
/// repeats while it is held.
struct HoldKeyButton<Key: BarKey>: View {
    let key: Key
    /// The finger landed.
    var onDown: () -> Void
    /// It lifted, slid off, or the touch was cancelled. Also when the key
    /// goes away.
    var onUp: () -> Void

    /// `onDown` was called, and `onUp` has to follow.
    @State private var isDown = false

    var body: some View {
        Button {
            if isDown {
                release()
            } else {
                // The button has not said that a finger is on it. Either
                // none was (VoiceOver activated the key), or it came and went
                // while the main thread was busy: the button acts when the
                // touch ends, but says that it is pressed only when it is
                // drawn. One tap of the key.
                onDown()
                onUp()
            }
        } label: {
            KeyFaceView(face: key.face)
        }
        .buttonStyle(KeyCap(onPressChange: { isPressed in
            if !isPressed {
                release()
            } else if !isDown {
                isDown = true
                onDown()
            }
        }))
        .named(after: key)
        // The key went away under the finger (a rotation redraws the bar).
        .onDisappear(perform: release)
    }

    private func release() {
        guard isDown else { return }
        isDown = false
        onUp()
    }
}

struct KeyFaceView: View {
    let face: KeyFace

    var body: some View {
        switch face {
        case .text(let text):
            // The bar's metrics do not follow Dynamic Type, like the
            // keyboard's own key caps; the large content viewer does.
            if text.count >= 4 {
                Text(text)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            } else {
                Text(text)
                    .font(.system(size: 14, weight: .medium, design: .monospaced))
                    .lineLimit(1)
            }
        case .symbol(let name):
            Image(systemName: name)
                .font(.system(size: 15, weight: .medium))
        }
    }
}

private struct KeyLargeContent<Key: BarKey>: View {
    let key: Key

    var body: some View {
        switch key.face {
        case .text:
            Text(key.label)
        case .symbol(let name):
            Label(key.label, systemImage: name)
        }
    }
}
