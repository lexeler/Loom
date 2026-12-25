import LoomCore
import LoomUI

public struct LoomGalleryPage {
    public let id: String
    public var section: String
    public let title: String
    public let summary: String
    public let source: String
    public let modules: [String: String]
    public var images: [String: LoomPixelImage]
    public var path: String?

    public var isMessageFinder: Bool { id == "game-message-finder" || source.contains("\nimport finder\n") }

    public init(id: String, section: String = "", title: String, summary: String, source: String, modules: [String: String] = [:], images: [String: LoomPixelImage] = [:], path: String? = nil) {
        self.id = id
        self.section = section
        self.title = title
        self.summary = summary
        self.source = source
        self.modules = modules
        self.images = images
        self.path = path
    }
}
