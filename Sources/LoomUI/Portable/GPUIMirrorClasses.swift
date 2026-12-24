enum GPUIMirrorClassNames {
    static let backdrop = "CABackdropLayer"
    static let natives = [
        "CAMetalLayer", "NSText", "AVPlayerLayer", "AVSampleBufferDisplayLayer", "AVCaptureVideoPreviewLayer",
        "CAOpenGLLayer", "CALayerHost", "WKWebView", "NSTextInsertionIndicator",
    ]
    static let materials = ["NSVisualEffectView", "NSGlassEffectView"]
    static let drawn: [(name: String, kind: GPUIMirrorKind)] = [
        ("CAShapeLayer", .shape), ("CAGradientLayer", .gradient), ("CAReplicatorLayer", .replicator),
        ("CAEmitterLayer", .emitter), ("CATransformLayer", .transform),
    ]
    static let glassContainer = "NSGlassEffectContainerView"
}

struct GPUIMirrorClasses<Class> {
    var natives: [Class]
    private let backdrop: Class?
    private let materials: [Class]
    private let drawn: [(type: Class, kind: GPUIMirrorKind)]
    private let glassContainer: Class?

    init(ownMaterials: [Class], find: (String) -> Class?) {
        natives = GPUIMirrorClassNames.natives.compactMap(find)
        backdrop = find(GPUIMirrorClassNames.backdrop)
        materials = ownMaterials + GPUIMirrorClassNames.materials.compactMap(find)
        drawn = GPUIMirrorClassNames.drawn.compactMap { entry in find(entry.name).map { ($0, entry.kind) } }
        glassContainer = find(GPUIMirrorClassNames.glassContainer)
    }

    func kind(inherits: (Class) -> Bool) -> GPUIMirrorKind {
        if let backdrop, inherits(backdrop) { return .backdrop }
        if natives.contains(where: inherits) { return .native }
        if materials.contains(where: inherits) { return .material }
        return drawn.first { inherits($0.type) }?.kind ?? .plain
    }

    func isGlassContainer(inherits: (Class) -> Bool) -> Bool {
        glassContainer.map(inherits) ?? false
    }
}
