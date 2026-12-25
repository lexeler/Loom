import LoomCore

extension LoomView {
    public func plugin<T: LoomViewPlugin>(_ type: T.Type) -> T? {
        for p in plugins { if let t = p as? T { return t } }
        return nil
    }

    public func element(withId id: String) -> Element? {
        var found: Element?
        runtime.root.forEachDescendant { e in
            if found == nil, e.style.id == id { found = e }
        }
        return found
    }

    public var contentLayer: LoomPluginLayer { content }

    public func interactiveElement(at p: CGPoint) -> Element? {
        hit(runtime.root, p) { self.isInteractive($0) }?.0
    }

    func attachPlugins() {
        if !plugins.isEmpty {
            LoomPluginCalls.tells(plugins) { $0.detach(self) }
            plugins = []
            composer?.stop()
            composer = nil
            renderer.composer = nil
            renderer.pluginsMoveGlass = false
            hitTransforms = false
        }
        let document = runtime.document
        guard !LoomPlugins.factories.isEmpty || document.hasRowPins else { return }
        if document.hasRowPins { plugins.append(LoomRowPins(view: self)) }
        for f in LoomPlugins.factories {
            if let p = f(self, document) { plugins.append(p) }
        }
        plugins = LoomPluginHostPlan.orderedByRenderOrder(plugins) { $0.renderOrder }
        let transformers = plugins.filter { $0.needs.contains(.transforms) }.sorted { $0.transformOrder < $1.transformOrder }
        let hitters = plugins.filter { $0.needs.contains(.hitMapping) }.sorted { $0.transformOrder < $1.transformOrder }
        guard !transformers.isEmpty || !hitters.isEmpty else { return }
        let c = LoomTransformComposer(host: self, transformers: transformers.map { LoomTransformSource($0) }, hitters: hitters.map { LoomTransformSource($0) })
        composer = c
        renderer.composer = transformers.isEmpty ? nil : c
        renderer.pluginsMoveGlass = transformers.contains { !($0 is LoomRowPins) }
        hitTransforms = !hitters.isEmpty
    }

    public func composedTransform(_ e: Element, from plugin: LoomViewPlugin, _ t: LoomPluginTransform) -> LoomPluginTransform {
        composer.map { LoomPluginTransform($0.compose(e, from: plugin, ownsPose: plugin.ownsPose, LoomTransform3D(t))) } ?? t
    }

    public func pluginMovedLayers() {
        syncNativesAfterPluginMove()
    }

    public func pluginHasHostedViews(in root: Element) -> Bool {
        let belongs: (Element) -> Bool = { LoomPluginHostPlan.belongs($0, to: root) { $0.parent } }
        return renderer.controls.values.contains(where: belongs)
            || renderer.sprites.values.contains(where: belongs)
            || renderer.scrolls.values.contains(where: belongs)
    }

    public func takeTouchedPanels3D() -> [Element] {
        guard !renderer.touchedPanels.isEmpty else { return [] }
        defer { renderer.touchedPanels.removeAll() }
        return renderer.touchedPanels
    }

    public var composesExtras: Bool {
        guard let c = composer else { return false }
        return c.tweenCount > 0 || c.transformers.count > 1
    }

    public func hasLocalTransform(_ e: Element) -> Bool {
        Renderer.localTransform(e, e.style, pose: false) != nil
    }

    public func localTransform(_ e: Element) -> LoomPluginTransform {
        Renderer.localTransform(e, e.style, pose: true) ?? LoomPluginLayerPose.identity
    }

    public func refreshTransform(_ e: Element) {
        let t = composer?.transform(e, e.style, curve: nil).map { LoomPluginTransform($0) } ?? localTransform(e)
        LoomView.notePose(e, !LoomPluginLayerPose.isIdentity(t))
        LoomPluginLayerPose.apply(t, to: e.renderObject)
    }
}

extension LoomTransformSource {
    init(_ plugin: LoomViewPlugin) {
        self.init(plugin: plugin, ownsPose: { plugin.ownsPose },
                  transform: { plugin.transform(for: $0).map { LoomTransform3D($0) } },
                  hitTransform: { plugin.hitTransform(for: $0).map { LoomTransform3D($0) } },
                  contentTransform: { plugin.contentTransform(for: $0) })
    }
}

extension LoomView: LoomTransformHost {
    static func localTransform(_ e: Element, _ s: ElementStyle, pose: Bool) -> LoomTransform3D? {
        Renderer.localTransform(e, s, pose: pose).map { LoomTransform3D($0) }
    }

    func setTransform(_ transform: LoomTransform3D, of e: Element) {
        LoomPluginLayerPose.apply(LoomPluginTransform(transform), to: e.renderObject)
    }
}

extension LoomView: LoomHitPoseHost {
    static func localPose(_ e: Element) -> LoomTransform3D? {
        Renderer.localTransform(e, e.style, pose: true).map(LoomTransform3D.init)
    }

    func pluginPose(_ e: Element) -> LoomTransform3D? {
        hitTransforms ? composer?.hitTransform(e) : nil
    }
}

public extension LoomLetters {
    func setTransform(_ i: Int, _ t: LoomPluginTransform) {
        layers[i].transform = t
    }

    func setTransform(_ i: Int, _ t: LoomTransform3D) {
        setTransform(i, LoomPluginTransform(t))
    }
}
