import AppKit

/// エコーエリアで文字列を1つ入力してもらう。Returnで確定、C-g か ESC で取り消し。
@MainActor
final class PromptController: EchoFieldHandler {
    private let editor: EmacsTextView
    private let field: IsearchField
    private let label: NSTextField
    private var completion: ((String) -> Void)?

    var isActive: Bool { completion != nil }

    init(editor: EmacsTextView, field: IsearchField, label: NSTextField) {
        self.editor = editor
        self.field = field
        self.label = label
    }

    /// initialは選択状態で入れておくので、Returnだけで前回と同じ文字列を使える。
    func begin(prompt: String, initial: String, completion: @escaping (String) -> Void) {
        self.completion = completion
        field.controller = self
        label.stringValue = prompt
        label.textColor = .labelColor
        field.isHidden = false
        field.string = initial
        field.window?.makeFirstResponder(field)
        field.selectAll(nil)
    }

    func handleKey(_ event: NSEvent) -> Bool {
        guard let stroke = KeyStroke(event: event) else { return false }
        switch stroke.name {
        case "RET", "C-m":
            let completion = self.completion
            let text = field.string
            close(message: "")
            completion?(text)
        case "C-g", "ESC":
            close(message: "Quit")
        default:
            return false
        }
        return true
    }

    func fieldDidChange(_ text: String) {}

    func cancelIfActive() {
        if isActive { close(message: "Quit") }
    }

    private func close(message: String) {
        completion = nil
        field.string = ""
        field.isHidden = true
        label.stringValue = message
        field.window?.makeFirstResponder(editor)
    }
}
