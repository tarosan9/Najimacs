public struct KillRing {
    public enum Mode { case new, append, prepend }

    public private(set) var items: [String] = []
    private var yankIndex = 0
    private let limit = 60

    public init() {}

    public var current: String? { items.isEmpty ? nil : items[yankIndex] }

    public mutating func kill(_ text: String, mode: Mode = .new) {
        switch mode {
        case .append where !items.isEmpty: items[0] += text
        case .prepend where !items.isEmpty: items[0] = text + items[0]
        default: items.insert(text, at: 0)
        }
        if items.count > limit { items.removeLast() }
        yankIndex = 0
    }

    /// M-y: ひとつ古い項目へ移る。
    public mutating func rotate() -> String? {
        guard !items.isEmpty else { return nil }
        yankIndex = (yankIndex + 1) % items.count
        return items[yankIndex]
    }

    public mutating func resetYankPointer() { yankIndex = 0 }
}
