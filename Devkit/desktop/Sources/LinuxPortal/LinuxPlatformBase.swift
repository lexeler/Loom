import Foundation
import PlatformServices

extension LinuxPlatform {
    public var audio: PlatformAudio { base.audio }
    public var speech: PlatformSpeech { base.speech }
    public var mediaFiles: PlatformMediaFiles { base.mediaFiles }
    public var captureProtection: PlatformCaptureProtection { base.captureProtection }
    public var textStyles: PlatformTextStyles { base.textStyles }
    public var pictures: PlatformPictures { base.pictures }
    public var languageRecognition: PlatformLanguageRecognition { base.languageRecognition }
    public var qrCodes: PlatformQRCodeReading { base.qrCodes }
    public var codeSigning: PlatformCodeSigning { base.codeSigning }
    public var videoMedia: PlatformVideoMedia? { base.videoMedia }
    public var videoMessageMovies: PlatformVideoMessageMovies? { base.videoMessageMovies }
    public var mediaEditing: PlatformMediaEditing? { base.mediaEditing }
    public var sampleBuffers: (any PlatformSampleBuffers)? { base.sampleBuffers }
    public var store: PlatformStore? { base.store }
    public var modelPreview: PlatformModelPreview? { base.modelPreview }

    public func sampleVideoLayer(_ nativeLayer: AnyObject) -> PlatformSampleVideoLayer? { base.sampleVideoLayer(nativeLayer) }
    public func makeMapView(accessibilityLabel: String) -> PlatformMapView? { base.makeMapView(accessibilityLabel: accessibilityLabel) }
    public func makeWidgetStage(content: AnyObject, origin: CGPoint, canvasSize: CGSize, scale: CGFloat) -> PlatformWidgetStage? {
        base.makeWidgetStage(content: content, origin: origin, canvasSize: canvasSize, scale: scale)
    }
    public func makeRemoteWidgetHost(width: CGFloat, windowThreshold: @escaping () -> Double) -> PlatformRemoteWidgetHost? {
        base.makeRemoteWidgetHost(width: width, windowThreshold: windowThreshold)
    }
    public func makePreviewMap(showsPitchControl: Bool) -> PlatformPreviewMap? { base.makePreviewMap(showsPitchControl: showsPitchControl) }
    public func makeExternalVideoPlayer() -> PlatformExternalVideoPlayer? { base.makeExternalVideoPlayer() }
    public func makeAACEncoder(_ configuration: PlatformAACEncoderConfiguration) -> PlatformAACEncoder? { base.makeAACEncoder(configuration) }
    public func makeH264Encoder(_ configuration: PlatformH264EncoderConfiguration) -> PlatformH264Encoder? { base.makeH264Encoder(configuration) }
    public func makeVideoEncoder(_ configuration: PlatformVideoEncoderConfiguration) -> PlatformVideoEncoder? { base.makeVideoEncoder(configuration) }
    public func makeVideoFileExport(_ request: PlatformVideoFileExportRequest) -> PlatformVideoFileExport? { base.makeVideoFileExport(request) }
    public func makeVideoEditSession(url: URL) -> PlatformVideoEditSession? { base.makeVideoEditSession(url: url) }
    public func cameraVideoRecorder(queue: DispatchQueue) -> PlatformCameraVideoRecorder? { base.cameraVideoRecorder(queue: queue) }
    public func makeStoryCamera() -> PlatformStoryCamera? { base.makeStoryCamera() }
    public func makeMediaPlayer() -> PlatformMediaPlayer? { base.makeMediaPlayer() }
    public func makeLoopingVideoPlayer(url: URL, range: PlatformMediaRange?) -> PlatformLoopingVideoPlayer? { base.makeLoopingVideoPlayer(url: url, range: range) }
    public func displayClock(display: UInt32?, frame: @escaping (Double) -> Void) -> PlatformDisplayClock? { base.displayClock(display: display, frame: frame) }
    public func shaderLibraryContains(_ functionName: String, in bundle: Bundle) -> Bool { base.shaderLibraryContains(functionName, in: bundle) }
    public func tiffData(_ nativeImage: AnyObject) -> Data? { base.tiffData(nativeImage) }
    public func image(_ nativeImage: AnyObject) -> PlatformImage? { base.image(nativeImage) }
    public func jpegData(_ nativeImage: AnyObject, quality: Float) -> Data? { base.jpegData(nativeImage, quality: quality) }
    public func jpegData(_ nativeImage: AnyObject, quality: Float, preservingColorProfile: Bool) -> Data? {
        base.jpegData(nativeImage, quality: quality, preservingColorProfile: preservingColorProfile)
    }
    public func jpegData(_ nativeImage: AnyObject, quality: Double, maximumPixelSize: Int) -> Data? {
        base.jpegData(nativeImage, quality: quality, maximumPixelSize: maximumPixelSize)
    }
    public func pngData(_ nativeImage: AnyObject) -> Data? { base.pngData(nativeImage) }
    public func imageData(_ nativeImage: AnyObject, typeIdentifier: String) -> Data? { base.imageData(nativeImage, typeIdentifier: typeIdentifier) }
    public func nativeImage(_ image: PlatformImage) -> AnyObject? { base.nativeImage(image) }
    public func webHost(_ embed: PlatformWebEmbed) -> PlatformHost? { base.webHost(embed) }
    public func multiplyColors(of nativeBitmap: AnyObject, by matrix: PlatformColorMatrix) -> Bool { base.multiplyColors(of: nativeBitmap, by: matrix) }
    public func makeVideoTransfer() -> PlatformVideoTransfer? { base.makeVideoTransfer() }
    public func makeVideoFramePool() -> PlatformVideoFramePool? { base.makeVideoFramePool() }
    public func makeVideoFrameDisplay<Sample>(for display: AnyObject, sample: Sample.Type) -> PlatformVideoFrameDisplay<Sample>? {
        base.makeVideoFrameDisplay(for: display, sample: sample)
    }
    public func makeSampleSynchronizer(videoDisplay: AnyObject?) -> (any PlatformSampleSynchronizer)? { base.makeSampleSynchronizer(videoDisplay: videoDisplay) }
    public func mapChroma8(from source: AnyObject, to target: AnyObject, table: [UInt8]) -> Bool { base.mapChroma8(from: source, to: target, table: table) }
    public func averageColor(of nativeImage: AnyObject, in space: PlatformColorSpace) -> PlatformColor? { base.averageColor(of: nativeImage, in: space) }
    @discardableResult
    public func drawGradient(_ colors: [PlatformColor], from start: CGPoint, to end: CGPoint, in nativeContext: AnyObject) -> Bool {
        base.drawGradient(colors, from: start, to: end, in: nativeContext)
    }
    public func pdf(of text: NSAttributedString, layout: PlatformPDFLayout) -> Data? { base.pdf(of: text, layout: layout) }
}
