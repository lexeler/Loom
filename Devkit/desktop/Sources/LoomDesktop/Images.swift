import CLoomHost
import Foundation
@_spi(LoomDesktop) import LoomCompiler
import LoomCore

final class PathShape {
    let content: VectorContent
    let node: VectorNode
    let box: CGRect

    init?(_ vector: LoomVector) {
        content = vector.content
        guard let node = content.nodes.first(where: { !$0.group && $0.verbCount > 0 }), let box = content.box(node) else { return nil }
        self.node = node
        self.box = box
    }
}

struct HostPicture {
    let id: UInt32
    var next: Double?
    var scale = 1.0

    var size: CGSize { CGSize(width: Double(loom_image_width(id)) / scale, height: Double(loom_image_height(id)) / scale) }
}

final class Images {
    enum Art {
        case vector(LoomVector, Icon)
        case bitmap(UInt32, scale: Double)
    }

    struct Plate {
        let shape: String
        let color: ColorRef
        let inset: Double
        let side: Double

        init?(_ text: String) {
            let parts = text.split(separator: ":").map(String.init)
            guard parts.count == 4, let color = ColorRef(string: parts[1]), let inset = Double(parts[2]), let side = Double(parts[3]), side > 0 else { return nil }
            (shape, self.color, self.inset, self.side) = (parts[0], color, inset, side)
        }
    }

    struct Icon: Decodable {
        private enum Keys: CodingKey { case file, tint, plate, flip, mirror, zoom }

        let file: String
        let tint: ColorRef?
        let base: Plate?
        let flip: Bool?
        let mirror: Bool?
        let zoom: Double?

        init(file: String, tint: String? = nil) {
            (self.file, self.tint) = (file, tint.flatMap { ColorRef(string: $0) })
            (base, flip, mirror, zoom) = (nil, nil, nil, nil)
        }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Keys.self)
            file = try fields.decode(String.self, forKey: .file)
            tint = try fields.decodeIfPresent(String.self, forKey: .tint).flatMap { ColorRef(string: $0) }
            base = try fields.decodeIfPresent(String.self, forKey: .plate).flatMap(Plate.init)
            flip = try fields.decodeIfPresent(Bool.self, forKey: .flip)
            mirror = try fields.decodeIfPresent(Bool.self, forKey: .mirror)
            zoom = try fields.decodeIfPresent(Double.self, forKey: .zoom)
        }
    }

    private let folder: URL?
    private let icons: [String: Icon]
    private let mediaFolder: URL?
    private let media: [String: String]
    private var arts: [String: Art?] = [:]
    private(set) var handles: [String: UInt32] = [:]
    private var paths: [String: PathShape?] = [:]
    var symbols: [SystemSymbol.Look: SystemSymbol?] = [:]
    private var registeredImages: [String: (revision: Int, image: LoomLottieImage)] = [:]
    private var registryObserver: NSObjectProtocol?
    typealias ThemePicture = (pixels: [UInt8], width: Int, scale: Double)
    private(set) var generation = 0
    private var iconSet: LoomIconCatalog?
    private var themed: ((String) -> ThemePicture?)?
    private var themePictures: [String: (picture: OwnedDerivedImage, scale: Double)?] = [:]
    private var grays = GrayImages()
    let samples = SampledImages()
    let bitmapScale = 2.0
    var probe: (UInt32) -> (state: UInt32, size: CGSize) = { (loom_image_state($0), CGSize(width: Double(loom_image_width($0)), height: Double(loom_image_height($0)))) }
    var close: (UInt32) -> Void = loom_image_close
    private let session = loom_image_session()

    init(icons: URL?, media: URL?) throws {
        let isSet = icons?.pathExtension.lowercased() == "lvt"
        iconSet = isSet ? try icons.map(LoomIconCatalog.init(file:)) : nil
        let folder = isSet ? nil : icons
        self.folder = folder
        let index = folder?.appendingPathComponent("icons.json")
        if let index, FileManager.default.fileExists(atPath: index.path) {
            self.icons = try JSONDecoder().decode([String: Icon].self, from: Data(contentsOf: index))
        } else {
            self.icons = [:]
        }
        mediaFolder = media?.deletingLastPathComponent()
        self.media = try media.map { try JSONDecoder().decode([String: String].self, from: Data(contentsOf: $0)) } ?? [:]
        registryObserver = NotificationCenter.default.addObserver(forName: LoomMediaData.didChange, object: nil, queue: nil) { [weak self] notification in
            guard let self, let id = notification.userInfo?[LoomMediaData.changedIDKey] as? String else { return }
            self.closeRegisteredImage(id)
            loom_host_redraw()
        }
    }

    deinit {
        if let registryObserver { NotificationCenter.default.removeObserver(registryObserver) }
        for item in registeredImages.values { loom_image_close_lottie(item.image) }
        if session == loom_image_session() {
            handles.values.forEach(close)
            for case let symbol? in symbols.values { loom_image_symbol_close(symbol.id) }
        }
    }

    private func closeRegisteredImage(_ id: String) {
        if let item = registeredImages.removeValue(forKey: id) {
            samples.discard(item.image.id)
            loom_image_close_lottie(item.image)
        }
    }

    func registeredPicture(_ source: LoomMediaSource) -> (image: LoomLottieImage, revision: Int)? {
        guard source.kind == "lottie", let id = source.dataID, let payload = source.payload else { return nil }
        if let known = registeredImages[id], known.revision == payload.revision, loom_image_lottie_exists(known.image) {
            return known
        }
        closeRegisteredImage(id)
        guard !payload.data.isEmpty, payload.data.count <= loom_image_lottie_limit() else { return nil }
        let bytes = [UInt8](payload.data)
        let image = loom_image_load_lottie(bytes, bytes.count)
        guard image.id != 0 else { return nil }
        registeredImages[id] = (payload.revision, image)
        return (image, payload.revision)
    }

    private func open(_ url: URL) -> UInt32 {
        if let known = handles[url.path] { return known }
        let id = loom_image_open(url.path)
        handles[url.path] = id
        return id
    }

    func art(_ name: String) -> Art? {
        if hostHandles(name) { return nil }
        if let known = arts[name] { return known }
        if name.hasPrefix(LoomFlightRecord.ghostPrefix) { return nil }
        let made = themePicture(name) ?? packed(name).map { .vector($0, Icon(file: name)) } ?? load(name)
        if made == nil { Log.missing("image", name) }
        arts[name] = .some(made)
        return made
    }

    func holds(_ name: String) -> Bool {
        if hostHandles(name) { return true }
        if let known = arts[name] { return known != nil }
        return lookup(name) != nil || themePicture(name) != nil || packed(name) != nil || icon(name) != nil
    }

    func isMissing(_ name: String) -> Bool {
        if case .some(.none) = arts[name] { return true }
        return false
    }

    private func packed(_ name: String) -> LoomVector? {
        lookup(name) == nil ? iconSet?.vector(named: name) : nil
    }

    func takesInk(_ name: String) -> Bool { iconSet != nil && !hostHandles(name) && themePicture(name) == nil && packed(name) != nil }

    func wear(icons: LoomIconCatalog?, pictures: ((String) -> ThemePicture?)?) {
        for case let known? in themePictures.values { samples.discard(known.picture.id) }
        (iconSet, themed, themePictures, arts, grays) = (icons, pictures, [:], [:], GrayImages())
        generation += 1
    }

    private func themePicture(_ name: String) -> Art? {
        guard let themed, !name.isEmpty, lookup(name) == nil else { return nil }
        let known: (picture: OwnedDerivedImage, scale: Double)?
        if let made = themePictures[name] {
            known = made
        } else {
            known = themed(name).flatMap { source in OwnedDerivedImage(source.pixels, width: UInt32(source.width)).map { ($0, source.scale) } }
            themePictures[name] = .some(known)
        }
        return known.map { .bitmap($0.picture.id, scale: $0.scale) }
    }

    func gray(_ name: String) -> Art? {
        switch art(name) {
        case let .vector(vector, icon)?: return .vector(grays.vector(name, vector), icon)
        case let .bitmap(id, scale)?: return .bitmap(grays.picture(id) ?? id, scale: scale)
        case nil: return nil
        }
    }

    static func isSymbol(_ name: String) -> Bool { !name.isEmpty && name.utf8.allSatisfy { 97...122 ~= $0 || 48...57 ~= $0 || $0 == 46 } }

    func prepare(_ names: [String]) {
        for name in names where arts[name] == nil {
            if let file = lookup(name) {
                _ = open(file)
            } else if let (file, _) = icon(name), !Self.isDrawing(file) {
                _ = open(file)
            }
        }
    }

    private static func isDrawing(_ file: URL) -> Bool { file.pathExtension.lowercased() == "svg" }

    private func icon(_ name: String) -> (file: URL, entry: Icon)? {
        guard let folder else { return nil }
        let entry = icons[name] ?? Self.named(name)
        let root = LoomScreenBuild.sourceFile(folder, followingLinks: false), file = LoomScreenBuild.sourceFile(folder.appendingPathComponent(entry.file), followingLinks: false)
        guard file.path.hasPrefix(root.path + "/"), FileManager.default.fileExists(atPath: file.path) else { return nil }
        return (file, entry)
    }

    private func load(_ name: String) -> Art? {
        if let file = lookup(name) { return .bitmap(open(file), scale: 1) }
        guard let (file, entry) = icon(name) else { return nil }
        guard Self.isDrawing(file) else { return .bitmap(open(file), scale: bitmapScale) }
        do {
            return .vector(try LoomSVG.compile(String(contentsOf: file, encoding: .utf8)).vector, entry)
        } catch {
            Log.warn("\(file.lastPathComponent): \(error)")
            return nil
        }
    }

    private static func named(_ name: String) -> Icon {
        let parts = name.split(separator: ":").map(String.init)
        if parts.count > 1, parts[0] == "theme" {
            return Icon(file: parts[1] + ".svg", tint: parts.count > 2 ? parts[2] + (parts.count > 3 ? "@" + parts[3] : "") : nil)
        }
        if parts.count > 3, parts[0] == "symbol" { return Icon(file: "symbol." + parts[1] + ".svg", tint: parts[3] == "gray" ? "secondary" : parts[3]) }
        return Icon(file: (name.hasPrefix("icon.") ? String(name.dropFirst(5)) : name) + ".svg")
    }

    private func lookup(_ name: String) -> URL? {
        guard let mediaFolder, !name.isEmpty else { return nil }
        let file = media[name] ?? media.filter { $0.key.hasSuffix("*") && name.hasPrefix($0.key.dropLast()) }.max { $0.key.count < $1.key.count }?.value
        return file.map { mediaFolder.appendingPathComponent($0) }
    }

    var host: ((String, CGSize) -> HostPicture?)?
    var hostHandles: (String) -> Bool = { _ in false }
    var hostSize: ((String) -> CGSize?)?

    func picture(_ name: String) -> UInt32? { lookup(name).map(open) }

    func kind(_ name: String) -> LoomContentTransition.Picture {
        name.isEmpty ? .none : lookup(name) != nil || art(name) == nil ? .hosted : .plain
    }

    var held: ((String) -> Bool)?

    func size(_ name: String) -> CGSize? {
        if held?(name) == true { return nil }
        if hostHandles(name) { return hostSize?(name) }
        switch art(name) {
        case let .vector(vector, icon)?:
            if let base = icon.base { return CGSize(width: base.side, height: base.side) }
            let zoom = CGFloat(icon.zoom ?? 1)
            return CGSize(width: vector.size.width * zoom, height: vector.size.height * zoom)
        case let .bitmap(id, scale)?:
            let bitmap = probe(id)
            guard bitmap.state == 1 else { return nil }
            return CGSize(width: bitmap.size.width / scale, height: bitmap.size.height / scale)
        case nil: return nil
        }
    }

    func loading(_ name: String) -> Bool {
        if held?(name) == true { return true }
        guard case let .bitmap(id, _)? = art(name) else { return false }
        return probe(id).state == 0
    }

    static func compilePath(_ data: String) -> LoomVector? {
        let clean = data.filter { $0 != "\"" && $0 != "<" && $0 != "&" }
        return try? LoomSVG.compile("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"100\" height=\"100\" viewBox=\"0 0 100 100\"><path d=\"\(clean)\"/></svg>").vector
    }

    func path(_ data: String) -> PathShape? {
        if let known = paths[data] { return known }
        let made = Self.compilePath(data).flatMap(PathShape.init)
        if paths.count > 512 { paths.removeAll() }
        paths[data] = .some(made)
        return made
    }
}
