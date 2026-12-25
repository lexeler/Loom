import Foundation
import LoomCore
import LoomGeometry

public typealias LoomTextCopier = (String) -> Bool
public typealias LoomAttributedTextCopier = (NSAttributedString) -> Bool
public typealias LoomNativeControlMeasure = (_ element: Element, _ maxWidth: CGFloat) -> CGSize?

public struct LoomUIContext {
    #if DEBUG
    public struct LiveAppearance {
        let theme: (LoomTheme) -> LoomTheme
        let observe: (@escaping () -> Void) -> LoomLiveRevisions.Subscription

        public init(theme: @escaping (LoomTheme) -> LoomTheme,
                    observe: @escaping (@escaping () -> Void) -> LoomLiveRevisions.Subscription) {
            self.theme = theme
            self.observe = observe
        }
    }

    public var liveAppearance: LiveAppearance?
    #endif
    public var theme: LoomTheme
    public var localize: (String) -> String
    public var locale: Locale?
    public var timeZone: TimeZone?
    public var nativeControls: Set<NodeKind>
    public var measureNativeControl: LoomNativeControlMeasure?
    public var platform = LoomPlatformContext()
    public var usesFrameTimers = false
    public var maximumElements = LoomRuntimeLimits.elements
    public var virtualizesLists = true
    public var libraries: LoomLibraries = .standard
    public var format: ((String, [Value]) -> String?)?
    public var profiler: LoomProfiler?
    public var copyText: LoomTextCopier?
    public var copyAttributedText: LoomAttributedTextCopier?

    public func makeEnvironment() -> LoomEnvironment {
        ContextEnvironment(self)
    }

    public init(theme: LoomTheme, localize: @escaping (String) -> String, nativeControls: Set<NodeKind> = [], measureNativeControl: LoomNativeControlMeasure? = nil) {
        self.theme = theme
        self.localize = localize
        self.nativeControls = nativeControls
        self.measureNativeControl = measureNativeControl
    }
}

public extension LoomUIContext {
    var makeNativeControl: LoomNativeControlFactory? {
        get { platform.makeNativeControl }
        set { platform.makeNativeControl = newValue }
    }

    init(theme: LoomTheme, localize: @escaping (String) -> String, nativeControls: Set<NodeKind> = [], makeNativeControl: LoomNativeControlFactory?, measureNativeControl: LoomNativeControlMeasure? = nil) {
        self.init(theme: theme, localize: localize, nativeControls: nativeControls, measureNativeControl: measureNativeControl)
        self.makeNativeControl = makeNativeControl
    }
}

protocol LoomContextTextSystem: AnyObject {
    var theme: LoomTheme { get set }
    func spanSize(_ spans: Value, style: Style, maxWidth: CGFloat, lineLimit: Int?) -> (size: CGSize, lines: Int)?
    func drawnWidth(_ spans: Value, style: Style) -> CGFloat?
}

extension TextSystem: LoomContextTextSystem {}

extension LoomPlatformContext {
    static func textSystem(theme: LoomTheme) -> LoomContextTextSystem? { TextSystem(theme: theme, hostTextRegistry: nil) }
}

final class ContextEnvironment: LoomEnvironment, LoomTextFontProvider, LoomSpanTextLayout, LoomSeedObserver {
    var onSeed: ((Int) -> Void)?
    func seed(_ value: Int) { onSeed?(value) }
    var theme: LoomTheme {
        didSet {
            if detachedTextSystem?.theme.sameFonts(theme) == false { detachedTextSystem = nil }
            detachedTextSystem?.theme = theme
        }
    }
    weak var textSystem: LoomContextTextSystem?
    private var detachedTextSystem: LoomContextTextSystem?
    private var localize: (String) -> String = { $0 }
    private var locale: Locale?
    private var timeZone: TimeZone?
    var loomLocale: Locale { locale ?? LoomEnvironmentDefaults.locale }
    var loomTimeZone: TimeZone { timeZone ?? LoomEnvironmentDefaults.timeZone }
    private var format: ((String, [Value]) -> String?)?
    init(_ context: LoomUIContext) {
        self.theme = context.theme
        refresh(context)
    }
    func refresh(_ context: LoomUIContext) {
        self.theme = context.theme
        self.localize = context.localize
        self.locale = context.locale
        self.timeZone = context.timeZone
        self.format = context.format
    }
    func localized(_ key: String) -> String { localize(key) }
    func formatted(_ key: String, _ args: [Value]) -> String? { format?(key, args) }
    func loomTextFont(style: String, weight: String?, size: CGFloat?) -> LoomFont? {
        theme.font(FontSpec(style: style, size: size, weight: weight))
    }
    func loomSpanTextSize(_ spans: Value, style: Style, maxWidth: CGFloat, lineLimit: Int?) -> (size: CGSize, lines: Int)? {
        measuringTextSystem()?.spanSize(spans, style: style, maxWidth: maxWidth, lineLimit: lineLimit)
    }
    func loomDrawnWidth(_ spans: Value, style: Style) -> CGFloat? { measuringTextSystem()?.drawnWidth(spans, style: style) }
    private func measuringTextSystem() -> LoomContextTextSystem? {
        if let textSystem {
            detachedTextSystem = nil
            return textSystem
        }
        if detachedTextSystem == nil { detachedTextSystem = LoomPlatformContext.textSystem(theme: theme) }
        return detachedTextSystem
    }
}
