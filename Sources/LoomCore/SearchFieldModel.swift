import Foundation

public enum LoomSearchFieldState: Equatable, Sendable {
    case none
    case focus
}

public struct LoomSearchFieldSnapshot: Equatable, Sendable {
    public var state: LoomSearchFieldState
    public var query: String
    public var responder: Bool

    public init(state: LoomSearchFieldState, query: String, responder: Bool) {
        self.state = state
        self.query = query
        self.responder = responder
    }

    public static func reported(state: LoomSearchFieldState, text: String, responder: Bool) -> LoomSearchFieldSnapshot {
        LoomSearchFieldSnapshot(state: state, query: state == .none ? "" : LoomSearchFieldText.query(text), responder: responder)
    }
}

public enum LoomSearchFieldText {
    public static func query(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func singleLine(_ text: String) -> String {
        text.trimmingCharacters(in: CharacterSet(charactersIn: "\n\r"))
    }
}

public struct LoomSearchFieldReplacement: Equatable {
    public let insertsAtStart: Bool
    public let isBlank: Bool
    public let isNewline: Bool
    public let fieldIsEmpty: Bool

    public init(_ replacement: String?, range: NSRange, fieldIsEmpty: Bool) {
        insertsAtStart = range.location == 0 && range.length == 0
        isBlank = replacement.map { LoomSearchFieldText.query($0).isEmpty } ?? false
        isNewline = replacement.flatMap(LoomSingleLine.joined)?.isEmpty == true
        self.fieldIsEmpty = fieldIsEmpty
    }

    public var isAccepted: Bool {
        !isNewline && !(isBlank && insertsAtStart && fieldIsEmpty)
    }
}

public struct LoomSearchFieldBinding: Equatable {
    public private(set) var text = ""

    public init() {}

    public mutating func edited(_ text: String) -> Bool {
        guard text != self.text else { return false }
        self.text = text
        return true
    }

    public mutating func received(_ text: String, fieldText: String, state: LoomSearchFieldState, isResponder: Bool) -> (replaces: Bool, closes: Bool) {
        guard edited(text) else { return (false, false) }
        return (LoomSearchFieldText.query(fieldText) != text, text.isEmpty && !isResponder && state == .focus)
    }
}

public struct LoomSearchFieldCaretMove: Equatable {
    public let selection: NSRange
    public let anchor: Int?
    public let head: Int

    package static func step(of command: String) -> (right: Bool, extending: Bool)? {
        switch command {
        case "moveLeft:": return (false, false)
        case "moveRight:": return (true, false)
        case "moveLeftAndModifySelection:": return (false, true)
        case "moveRightAndModifySelection:": return (true, true)
        default: return nil
        }
    }

    public init(from selection: NSRange, anchor: Int?, forward: Bool, extending: Bool, neighbor: (Int) -> Int?) {
        let start = selection.location, end = selection.location + selection.length
        let fixed = anchor ?? (forward ? start : end)
        let moving = fixed == start ? end : start
        if !extending, selection.length > 0 {
            head = forward ? end : start
        } else {
            head = neighbor(moving) ?? moving
        }
        self.anchor = extending ? fixed : nil
        self.selection = extending ? NSRange(location: min(fixed, head), length: abs(head - fixed)) : NSRange(location: head, length: 0)
    }
}

public struct LoomSearchFieldModel: Equatable, Sendable {
    public enum Cancellation: Equatable, Sendable {
        case clear
        case close
    }

    public enum Release: Equatable, Sendable {
        case ignore
        case cancel
        case focus
        case refocus
    }

    public var state: LoomSearchFieldState
    public var hasText: Bool
    public var hasTokens: Bool
    public var isLoading: Bool
    public var isClearHidden: Bool
    public var isBare: Bool

    public init(state: LoomSearchFieldState = .none, hasText: Bool = false, hasTokens: Bool = false, isLoading: Bool = false, isClearHidden: Bool = false, isBare: Bool = false) {
        self.state = state
        self.hasText = hasText
        self.hasTokens = hasTokens
        self.isLoading = isLoading
        self.isClearHidden = isClearHidden
        self.isBare = isBare
    }

    public var isEmpty: Bool { !hasText && !hasTokens }
    public var showsText: Bool { state == .focus || hasText }
    public var showsSpinner: Bool { isLoading && state == .focus && !isBare }
    public var showsClear: Bool { showsText && !showsSpinner && !isClearHidden }
    public var cancellation: Cancellation { hasText ? .clear : .close }

    public func pressesClear(at point: CGPoint, in layout: LoomSearchFieldLayout, scale: CGFloat) -> Bool {
        showsClear && layout.clearZone(scale: scale).contains(point)
    }

    public func release(at point: CGPoint, pressedClear: Bool, isResponder: Bool, in layout: LoomSearchFieldLayout, scale: CGFloat) -> Release {
        guard CGRect(origin: .zero, size: layout.size).contains(point) else { return .ignore }
        if showsSpinner, layout.spinnerFrame.contains(point) { return .cancel }
        if pressedClear, layout.clearZone(scale: scale).contains(point) { return .cancel }
        if state != .focus { return .focus }
        return isResponder ? .ignore : .refocus
    }
}

public struct LoomSearchFieldLayout: Equatable {
    public struct BareInsets: Equatable {
        public var left: CGFloat
        public var right: CGFloat

        public init(left: CGFloat, right: CGFloat) {
            self.left = left
            self.right = right
        }
    }

    public static let inset: CGFloat = 10
    public static let iconSize = CGSize(width: 20, height: 20)
    public static let spinnerSize = CGSize(width: 18, height: 18)

    public var size: CGSize
    public var placeholderSize: CGSize
    public var searchImageSize: CGSize
    public var clearSize: CGSize
    public var tokensWidth: CGFloat
    public var alignsLeft: Bool
    public var bareInsets: BareInsets?

    public init(size: CGSize, placeholderSize: CGSize, searchImageSize: CGSize, clearSize: CGSize, tokensWidth: CGFloat = 0, alignsLeft: Bool = false, bareInsets: BareInsets? = nil) {
        self.size = size
        self.placeholderSize = placeholderSize
        self.searchImageSize = searchImageSize
        self.clearSize = clearSize
        self.tokensWidth = tokensWidth
        self.alignsLeft = alignsLeft
        self.bareInsets = bareInsets
    }

    public var textInset: CGFloat { Self.iconSize.width + Self.inset / 2 + tokensWidth }

    public var holderFrame: CGRect {
        let width = placeholderSize.width + textInset, height = max(21, Self.iconSize.height)
        let x = alignsLeft ? Self.inset : ((size.width - width) / 2).rounded()
        return CGRect(x: x, y: ((size.height - height) / 2).rounded(), width: width, height: height)
    }

    public var iconFrame: CGRect {
        let slotY = ((holderFrame.height - Self.iconSize.height) / 2).rounded() - 1
        return CGRect(x: ((Self.iconSize.width - searchImageSize.width) / 2).rounded(),
                      y: slotY + ((Self.iconSize.height - searchImageSize.height) / 2).rounded(),
                      width: searchImageSize.width, height: searchImageSize.height)
    }

    public var placeholderFrame: CGRect {
        CGRect(x: textInset, y: ((holderFrame.height - placeholderSize.height) / 2).rounded() - 1, width: placeholderSize.width, height: placeholderSize.height)
    }

    public var inputFrame: CGRect {
        let holder = holderFrame
        if let bareInsets {
            return CGRect(x: bareInsets.left - 2, y: holder.minY + 2, width: max(0, size.width - bareInsets.left - bareInsets.right + 2), height: holder.height)
        }
        return CGRect(x: holder.minX + textInset - 2, y: holder.minY + 2, width: size.width - Self.inset * 3 - clearSize.width * 2 - 5, height: holder.height)
    }

    public var spinnerFrame: CGRect {
        CGRect(x: size.width - Self.inset - Self.spinnerSize.width + 2, y: ((size.height - Self.spinnerSize.height) / 2).rounded(), width: Self.spinnerSize.width, height: Self.spinnerSize.height)
    }

    public func clearFrame(scale: CGFloat) -> CGRect {
        CGRect(x: size.width - Self.inset - clearSize.width, y: ((size.height - clearSize.height) / 2 * scale).rounded() / scale, width: clearSize.width, height: clearSize.height)
    }

    public func clearZone(scale: CGFloat) -> CGRect {
        guard let bareInsets else { return clearFrame(scale: scale).insetBy(dx: -4, dy: -4) }
        return CGRect(x: size.width - bareInsets.right, y: 0, width: bareInsets.right, height: size.height)
    }
}
