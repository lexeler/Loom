import LoomGeometry

extension Insets {
    public init(borderSides: Value) {
        guard case let .record(sides) = borderSides else {
            self.init()
            return
        }
        func side(_ name: String) -> CGFloat { max(0, sides[name]?.asCoordinate ?? 0) }
        self.init(top: side("top"), leading: side("leading"), bottom: side("bottom"), trailing: side("trailing"))
    }

    public func fittedBorderSides(in size: CGSize) -> Insets {
        let width = max(0, size.width), height = max(0, size.height)
        let top = min(height, self.top), leading = min(width, self.leading)
        return Insets(top: top, leading: leading, bottom: min(height - top, self.bottom), trailing: min(width - leading, self.trailing))
    }

    public func fittedBorderRects(in size: CGSize) -> [CGRect] { fittedBorderSides(in: size).borderRects(in: size) }

    public func borderRects(in size: CGSize) -> [CGRect] {
        let middle = max(0, size.height - top - bottom)
        var rects: [CGRect] = []
        if top > 0 { rects.append(CGRect(x: 0, y: 0, width: size.width, height: top)) }
        if bottom > 0 { rects.append(CGRect(x: 0, y: size.height - bottom, width: size.width, height: bottom)) }
        if leading > 0 { rects.append(CGRect(x: 0, y: top, width: leading, height: middle)) }
        if trailing > 0 { rects.append(CGRect(x: size.width - trailing, y: top, width: trailing, height: middle)) }
        return rects
    }
}
