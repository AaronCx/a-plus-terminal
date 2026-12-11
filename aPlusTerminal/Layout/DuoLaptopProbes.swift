import SwiftUI
import UIKit

/// What a screen needs to lay itself out for iPhone Duo laptop mode, read
/// without depending on the layout it drives:
/// - `fold`: the fold reading (`onDuoFoldChange`, a full-window probe);
/// - `keyboardTop`: the software keyboard's top edge in global (screen)
///   coordinates while it is up, from UIKit's keyboard notifications, so the
///   screen can tell whether the key bar would end up under the keyboard.
///
/// `laptop` is the screen's laptop mode. The screen then runs to the bottom
/// of the window and the keyboard comes up over it instead of pushing it up:
/// the screen's own bottom inset, computed from the fold reading alone
/// (`DuoFold.splitArea`), decides where its content ends, so that is never on
/// the fold. It is a value, never a branch, so the screen's view identity is
/// the same in every pose.
struct DuoLaptopProbes: ViewModifier {
    @Binding var fold: DuoFold
    @Binding var keyboardTop: CGFloat?
    var laptop: Bool

    func body(content: Content) -> some View {
        content
            // Exactly the space offered, even when the content asks for more
            // (a card taller than the room above the fold): content that
            // overflowed would be centered over its slot, the fold probe
            // below would move with it, and the reading it feeds would move
            // the content again. That loop pinned the main thread with the
            // seam in landscape. Overflow now only draws past the slot.
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .ignoresSafeArea([.container, .keyboard], edges: laptop ? .bottom : [])
            .onDuoFoldChange { fold = $0 }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
                let frame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue ?? .null
                keyboardTop = frame.isNull || frame.isEmpty ? nil : frame.minY
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                keyboardTop = nil
            }
    }
}
