#if MESHYY
import SwiftUI
import UIKit

/// A keyboard target with no text storage, selected text, marked preview
/// or standard editing menu. Its view and accessibility value have only a
/// count. In particular this is never the Monitor's remote key recorder.
struct PCInvitationField: UIViewRepresentable {
    let model: PCViewerModel

    func makeUIView(context: Context) -> PCInvitationControl {
        let control = PCInvitationControl()
        control.model = model
        return control
    }

    func updateUIView(_ control: PCInvitationControl, context: Context) {
        control.showCount(model.count)
    }

    static func dismantleUIView(_ control: PCInvitationControl, coordinator: ()) {
        control.resignFirstResponder()
        control.model = nil
    }
}

final class PCInvitationControl: UIControl, UIKeyInput {
    weak var model: PCViewerModel?
    private let label = UILabel()

    var isSecureTextEntry = true
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var autocorrectionType: UITextAutocorrectionType = .no
    var spellCheckingType: UITextSpellCheckingType = .no
    var inlinePredictionType: UITextInlinePredictionType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    var writingToolsBehavior: UIWritingToolsBehavior = .none
    var mathExpressionCompletionType: UITextMathExpressionCompletionType = .no
    var keyboardType: UIKeyboardType = .asciiCapable
    var returnKeyType: UIReturnKeyType = .done

    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityIdentifier = "pc.invitation"
        accessibilityLabel = "Private invitation"
        accessibilityHint = "Double-tap to type. The invitation stays hidden."
        isAccessibilityElement = true
        accessibilityTraits = .button
        label.isAccessibilityElement = false
        label.font = .preferredFont(forTextStyle: .body)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor),
            label.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8)
        ])
        inputAssistantItem.leadingBarButtonGroups = []
        inputAssistantItem.trailingBarButtonGroups = []
        addTarget(self, action: #selector(beginTyping), for: .touchUpInside)
        showCount(0)
    }

    required init?(coder: NSCoder) { nil }

    func showCount(_ count: Int) {
        let value = count == 0 ? "Empty" : "\(count) characters entered"
        accessibilityValue = value
        label.text = count == 0 ? "Type invitation" : "••••  \(value)"
        label.textColor = count == 0 ? tintColor : .label
    }

    override var canBecomeFirstResponder: Bool { model?.editing == true }
    var hasText: Bool { (model?.count ?? 0) > 0 }

    @objc private func beginTyping() { becomeFirstResponder() }

    override func accessibilityActivate() -> Bool { becomeFirstResponder() }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool { false }

    func insertText(_ text: String) {
        if text == "\n" || text == "\r" { resignFirstResponder() }
        else { model?.insert(text) }
    }

    func deleteBackward() { model?.backspace() }
}
#endif
