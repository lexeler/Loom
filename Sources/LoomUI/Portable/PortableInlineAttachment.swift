#if LOOM_PORTABLE
import Foundation
import LoomCore

public final class LoomTextInlineAttachment: LoomAttributeValue {
    public let identifier: String
    public let size: CGSize
    public let baselineOffset: CGFloat
    public let text: String
    public let payload: Any?
    public let picture: LoomPixelImage?
    private let bounds: (([NSAttributedString.Key: Any]) -> CGRect)?

    public init(identifier: String, size: CGSize, baselineOffset: CGFloat = 0, text: String, payload: Any? = nil) {
        self.identifier = identifier
        self.size = size
        self.baselineOffset = baselineOffset
        self.text = text
        self.payload = payload
        (picture, bounds) = (nil, nil)
        super.init()
    }

    public init(payload: Any, picture: LoomPixelImage?, bounds: @escaping ([NSAttributedString.Key: Any]) -> CGRect) {
        (identifier, size, baselineOffset, text) = ("", .zero, 0, "\u{FFFC}")
        (self.payload, self.picture, self.bounds) = (payload, picture, bounds)
        super.init()
    }

    var box: InlineAttachmentBox { InlineAttachmentBox(size: size, baselineOffset: baselineOffset) }

    func box(in fields: [NSAttributedString.Key: Any]) -> InlineAttachmentBox {
        bounds.map { $0(fields) }.map { InlineAttachmentBox(size: $0.size, baselineOffset: -$0.minY) } ?? box
    }
}
#endif
