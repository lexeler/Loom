import Foundation
import LoomGeometry
import LoomCore

final class ChartPreviewLayer: LoomLayer {
    private let dataCache = ChartDataCache()
    weak var chartRenderer: Renderer?
    private var preview = ChartPreviewState()
    var data: ChartData { preview.data }
    var chartType: ChartType { preview.chartType }
    var options: ChartOptions { preview.options }
    private var theme: LoomTheme = .light
    private var palette = ChartPalette(theme: .light)
    var range: ClosedRange<Double> { preview.range }
    var isPieZoomed: Bool { preview.isPieZoomed }

    private let clipLayer = LoomActionlessDelegate.layer()
    private let miniPlotLayer = LoomActionlessDelegate.layer()
    private let leftTintLayer = LoomActionlessDelegate.layer()
    private let rightTintLayer = LoomActionlessDelegate.layer()
    private let frameLayer = LoomActionlessDelegate.layer()
    private let leftHandleLayer = LoomActionlessDelegate.layer()
    private let rightHandleLayer = LoomActionlessDelegate.layer()

    private var images = ChartPreviewImages<CGColorSpace>()
    var miniRedraws: Int { images.redraws }

    override func commonInit() {
        super.commonInit()
        delegate = LoomActionlessDelegate.shared
        clipLayer.masksToBounds = true
        clipLayer.cornerRadius = LoomChartPreviewLayerPlan.clipCornerRadius
        frameLayer.cornerRadius = LoomChartPreviewLayerPlan.clipCornerRadius
        frameLayer.borderWidth = LoomChartPreviewLayerPlan.frameBorderWidth
        addSublayer(clipLayer)
        clipLayer.addSublayer(miniPlotLayer)
        clipLayer.addSublayer(leftTintLayer)
        clipLayer.addSublayer(rightTintLayer)
        addSublayer(frameLayer)
        frameLayer.addSublayer(leftHandleLayer)
        frameLayer.addSublayer(rightHandleLayer)
    }

    func reset() {
        dataCache.clear()
        preview = ChartPreviewState()
        images = ChartPreviewImages()
        miniPlotLayer.contents = nil
        leftHandleLayer.contents = nil
        rightHandleLayer.contents = nil
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        let s = e.style
        self.theme = theme
        self.palette = ChartPalette(theme: theme)
        let nextData = chartRenderer?.resolveChartData(dataCache, x: s.axisX, series: s.series)
            ?? dataCache.resolve(x: s.axisX, series: s.series)
        if preview.configure(data: nextData, type: ChartType.parse(s.chartType), options: ChartOptions.parse(s.chartOptions),
                             range: s.chartRange, visible: s.chartVisible) {
            images.invalidatePlot()
        }
        autoreleasepool { renderNow() }
    }

    func updateRange(_ value: Value) {
        if preview.updateRange(value) { layoutSelectionChrome() }
    }

    func applyInteractiveVisible(_ ids: [String]) {
        preview.applyInteractiveVisible(ids)
        renderNow()
    }

    func beginPieZoom(data: ChartData, range: ClosedRange<Double>) {
        preview.beginPieZoom(data: data, range: range)
        images.invalidatePlot()
        renderNow()
    }

    func endPieZoom() {
        preview.endPieZoom()
        images.invalidatePlot()
        renderNow()
    }

    func setInteractiveRange(_ range: ClosedRange<Double>) {
        preview.setInteractiveRange(range)
        layoutSelectionChrome()
    }

    func take(_ step: ChartAccessibility.Step) -> ClosedRange<Double>? {
        guard let next = preview.take(step) else { return nil }
        layoutSelectionChrome()
        return next
    }

    override func layoutSublayers() {
        super.layoutSublayers()
        if LoomChartPreviewLayerPlan.canLayout(size: bounds.size) {
            renderNow()
        }
    }

    private func previewRect() -> CGRect {
        ChartPreviewLayout.previewRect(in: bounds)
    }

    private func renderNow() {
        guard LoomChartPreviewLayerPlan.canRender(size: bounds.size) else { return }
        LoomLayerTransaction.begin(animated: false)
        defer { LoomLayerTransaction.commit() }

        let pr = previewRect()
        clipLayer.frame = pr
        renderMiniPlot(rect: pr)
        updateChromeStyle()
        layoutSelectionChrome()
    }

    private func renderMiniPlot(rect pr: CGRect) {
        let space = rasterSpace
        images.updatePlot(preview, size: pr.size, scale: contentsScale, space: space, themeIdentity: theme.identity,
                          clear: { miniPlotLayer.contents = nil }) { input in
            let colors = input.data.series.enumerated().map { palette.seriesColor($0.element, index: $0.offset, theme: theme) }
            miniPlotLayer.frame = CGRect(origin: .zero, size: input.size)
            miniPlotLayer.contentsScale = input.scale
            let image = ChartPlotGeometry().preview(input, colors: colors, space: space)
            miniPlotLayer.contents = image
            return image != nil
        }
    }

    private func updateChromeStyle() {
        let chrome = LoomChartPreviewChromePlan(style: options.style)
        let tint = chrome.tint(palette.previewTint) { $0.copy(alpha: $1) }
        for layer in [leftTintLayer, rightTintLayer] { layer.backgroundColor = tint }
        for layer in [clipLayer, frameLayer, leftTintLayer, rightTintLayer] { layer.cornerRadius = chrome.cornerRadius }
        frameLayer.borderColor = palette.previewFrame
    }

    private func updateHandleImage(size: CGSize) {
        let space = rasterSpace
        guard let result = images.updateHandles(size: size, style: options.style, themeIdentity: theme.identity,
                                                isDark: palette.isDark, scale: contentsScale, space: space,
                                                draw: { drawHandle($0, space: space) }) else { return }
        for handle in [leftHandleLayer, rightHandleLayer] {
            handle.contents = result.image
            handle.contentsScale = result.scale
        }
    }

    private func drawHandle(_ plan: ChartPreviewHandlePlan, space: CGColorSpace) -> CGImage? {
        guard let bitmap = LoomBitmap(width: plan.pixelWidth, height: plan.pixelHeight, space: space) else { return nil }
        let context = bitmap.context
        context.translateBy(x: 0, y: CGFloat(plan.pixelHeight))
        context.scaleBy(x: plan.scale, y: -plan.scale)

        let appearance = plan.appearance
        let canvas = LoomActionlessDelegate.layer()
        canvas.frame = plan.canvasFrame
        let shape = LoomActionlessDelegate.layer()
        shape.frame = plan.shapeFrame
        shape.contentsScale = plan.scale
        shape.cornerRadius = appearance.cornerRadius
        shape.backgroundColor = plan.usesPaletteFill ? palette.previewHandle : LoomTheme.rgb(0xFFFFFF)
        shape.borderColor = appearance.usesLightBorder ? LoomTheme.rgb(0xFFFFFF, appearance.borderAlpha) : LoomTheme.rgb(0x000000, appearance.borderAlpha)
        shape.borderWidth = appearance.borderWidth
        shape.shadowColor = LoomTheme.rgb(0x000000)
        shape.shadowOffset = CGSize(width: 0, height: ChartPreviewChrome.shadowOffsetY)
        shape.shadowRadius = ChartPreviewChrome.shadowRadius
        shape.shadowOpacity = appearance.shadowOpacity
        canvas.addSublayer(shape)
        canvas.render(in: context)

        return bitmap.makeImage()
    }

    private func layoutSelectionChrome() {
        LoomLayerTransaction.begin(animated: false)
        defer { LoomLayerTransaction.commit() }

        let chrome = ChartPreviewLayout.selectionChrome(in: previewRect(), range: range, style: options.style)
        leftTintLayer.frame = chrome.leftTintFrame
        rightTintLayer.frame = chrome.rightTintFrame
        frameLayer.frame = chrome.frameRect
        updateHandleImage(size: chrome.handleSize)
        leftHandleLayer.frame = chrome.leftHandleFrame
        rightHandleLayer.frame = chrome.rightHandleFrame
    }

    func beginDrag(at point: CGPoint, clickCount: Int) -> ClosedRange<Double>? {
        guard let next = preview.beginDrag(at: point.x, in: previewRect(), clicks: clickCount) else { return nil }
        layoutSelectionChrome()
        return next
    }

    func continueDrag(to point: CGPoint) -> ClosedRange<Double>? {
        guard let next = preview.continueDrag(to: point.x, in: previewRect()) else { return nil }
        layoutSelectionChrome()
        return next
    }

    func endDrag() { preview.endDrag() }

    func cursor(at point: CGPoint) -> String? { preview.cursor(at: point, in: previewRect()) }
}
