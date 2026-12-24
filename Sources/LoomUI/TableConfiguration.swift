import Foundation
import LoomCore

extension LoomView {
    func adoptHostOptions(_ meta: LoomRecord) {
        if let delay = meta["imageReleaseDelay"]?.asFiniteDouble { imageReleaseDelay = delay }
        if let value = meta["nativesFollowAncestorScale"] { nativesFollowAncestorScale = value.isTruthy }
        if let value = meta["updateNativesOnScroll"] { updatesNativeContentOnScroll = value.isTruthy }
    }
}

public extension LoomView {
    func configureTable(from document: Document, margin: CGFloat? = nil, keep: CGFloat? = nil) {
        guard case let .record(options)? = document.meta["table"] else { return }
        if let duration = document.meta["structuralAnimation"]?.asFiniteDouble { structuralAnimation = duration }
        if let background = document.meta["background"]?.asString { backgroundToken = background }
        if let focus = document.meta["acceptsFocus"] { acceptsFocus = focus.isTruthy }
        if let value = options["suppressRowMotion"] { suppressesRowMotion = value.isTruthy }
        if let value = options["followScroll"] { hostedViewsFollowScroll = value.isTruthy }
        if let value = options["aboveNatives"] { aboveNativesInScrolls = value.isTruthy }
        if let value = options["updateOnScroll"] { updatesNativeContentOnScroll = value.isTruthy }
        if let value = options["prewarmText"] { prewarmsListText = value.isTruthy }
        if let value = margin ?? (options["margin"]?.asFiniteDouble.map { CGFloat($0) }) { lazyMargin = value }
        if let pad = options["padViewport"] { lazyViewportPadding = pad.isTruthy ? lazyMargin : 0 }
        if let value = keep ?? (options["keep"]?.asFiniteDouble.map { CGFloat($0) }) { lazyKeep = value }
        if let value = options["liftContent"] { liftsContentOverMedia = value.isTruthy }
    }
}
