import Foundation
import LoomCore

public final class LoomChildDocument {
    public let document: Document
    public var trust: LoomTrust
    public var context: LoomUIContext?
    public var images: LoomImageSource?
    public var media: LoomNativeControlFactory?
    public var layers: LoomHostedLayerFactory?
    public var initialState: [String: Value]
    public var configure: ((LoomView) -> Void)?
    public var followsAncestorOpacity = false
    public var followsAncestorMotion = false
    public var followsAncestorTransforms = false
    public var drawsOutsideFrame = false
    public var hitPolicy: LoomNativeHitPolicy = .view

    public init(document: Document, trust: LoomTrust = .user, context: LoomUIContext? = nil, images: LoomImageSource? = nil,
                media: LoomNativeControlFactory? = nil, layers: LoomHostedLayerFactory? = nil, initialState: [String: Value] = [:],
                configure: ((LoomView) -> Void)? = nil) {
        self.document = document
        self.trust = trust
        self.context = context
        self.images = images
        self.media = media
        self.layers = layers
        self.initialState = initialState
        self.configure = configure
    }

    func makeView(parentTrust: LoomTrust, theme: LoomTheme, state: Value) -> LoomView {
        let trust = LoomChildDocumentPolicy.trust(self.trust, parent: parentTrust)
        let initial = LoomChildDocumentPolicy.initialState(initialState, state: state)
        let view: LoomView
        if var context {
            context.theme = theme
            view = LoomView(document: document, context: context, initialState: initial, images: images, media: media, layers: layers, trust: trust)
        } else {
            view = LoomView(document: document, theme: theme, initialState: initial, images: images, media: media, layers: layers, trust: trust)
        }
        configure?(view)
        return view
    }
}
