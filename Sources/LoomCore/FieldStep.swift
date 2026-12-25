import Foundation

public enum LoomFieldStep: Equatable, Sendable {
    case pass
    case handled
    case newline
    case remove(Int32)
    case submitSecret
    case submit(Int32)

    public static func takesLines(_ field: Element) -> Bool {
        field.kind == .textField && field.style.lineLimit >= 2 && !field.style.secure
    }

    public init(_ command: LoomFieldCommand?, in field: Element, breaksLine: Bool = false, empty: @autoclosure () -> Bool) {
        if command == .deleteBackward, let action = field.style.onRemove, empty() {
            self = .remove(action)
        } else if command != .submit {
            self = .pass
        } else if breaksLine, Self.takesLines(field) {
            self = .newline
        } else if !field.style.secretField.isEmpty {
            self = .submitSecret
        } else {
            self = field.style.onTap.map(Self.submit) ?? .handled
        }
    }
}
