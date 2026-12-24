import Foundation
import LoomCore

final class PortableFills {
    static let movingSide = 1024.0
    static let stillSide = 1024.0
    private static let placedMovingSide = 128.0
    private static let placedStillSide = 384.0
    private static let movingWork = 2e6
    private static let stillWork = 2e7
    private static let leastWork = movingWork / 32

    private struct Key: Equatable {
        let width: Int
        let height: Int
        let size: CGSize
        let arguments: [SIMD4<Float>]
        let time: Float
        var place = ""
        var count = 0
        var records: UInt32?
        var shader = ""
        var image: InstanceImage?
    }

    private final class Shown {
        var key: Key?
        var bgra: [UInt8] = []
        var rows = 1
        var turn = 0
        var order = 0
        var moves = false
        var cost = 0.0
        var drawn = 0
        var drawRank = 0
        var mayDraw = true
        var wanted: InstanceImage?
        var loaded = 0
        var loadRank = 0
        var mayLoad = true
    }

    private let programs: [String: LoomShaderProgram]
    private var machines: [String: LoomShaderMachine] = [:]
    private var works: [String: Double] = [:]
    private var shown: [ObjectIdentifier: Shown] = [:]
    private var spent = 0.0
    private var recorded = 0.0
    private(set) var computed = 0
    let shaders: DocumentShaders
    private var movingLists = 0
    private var painted = 0
    private static let recordSide = 512.0
    private static let leastRecordSide = 96.0
    private static let recordBudget = 4e6
    private static let movingBudget = 3e6
    private static let boxWork = 4.0
    private static let recordWork = 8.0
    private static let pixelWork = 12.0
    private static let texturePixels = 4 * 1_048_576
    private var remainingPixels = texturePixels
    private var textures: [InstanceImage: (pixels: InstancePixels, turn: Int)] = [:]

    init(_ document: Document) {
        shaders = DocumentShaders(document)
        var programs: [String: LoomShaderProgram] = [:]
        for info in LoomShaderCode.shaders(in: document.meta) {
            if let program = LoomShaderCode.program(info), [.fill, .instance, .place].contains(program.kind) { programs[info.name] = program }
        }
        self.programs = programs
    }

    func draws(_ name: String) -> Bool { programs[name]?.kind == .fill }

    func instances(_ name: String) -> Bool { programs[name]?.kind == .instance }

    func places(_ name: String, with place: String) -> Bool { programs[name]?.kind == .instance && programs[place]?.kind == .place }

    private func machine(_ name: String) -> LoomShaderMachine? {
        if let known = machines[name] { return known }
        guard let program = programs[name], let made = try? LoomShaderMachine(program) else { return nil }
        machines[name] = made
        return made
    }

    func picture(_ name: String, for e: Element, size: CGSize, magnitude: Double, arguments: ShaderArguments, time: Float, moving: Bool, turn: Int) -> (bgra: [UInt8], width: Int)? {
        guard let shader = shaders[name], shader.kind == .fill, size.width > 0, size.height > 0 else { return nil }
        let wanted = max(Double(size.width), Double(size.height)) * magnitude, area = Double(size.width) * Double(size.height) * magnitude * magnitude
        let work = moving ? max(Self.movingWork - spent, Self.leastWork) : Self.stillWork
        let fit = min(1, (moving ? Self.movingSide : Self.stillSide) / max(1, wanted), (work / max(1, shader.cost * area)).squareRoot())
        let width = max(1, Int((Double(size.width) * magnitude * fit).rounded())), height = max(1, Int((Double(size.height) * magnitude * fit).rounded()))
        let id = ObjectIdentifier(e), held = shown[id] ?? Shown()
        shown[id] = held
        held.turn = turn
        let key = Key(width: width, height: height, size: size, arguments: arguments.values, time: time)
        if held.key == key { return (held.bgra, width) }
        guard let bgra = shader.picture(width: width, height: height, size: size, arguments: arguments, time: time) else { return nil }
        if moving { spent += shader.cost * Double(width * height) }
        held.key = key
        held.bgra = bgra
        computed += 1
        return (bgra, width)
    }

    func placed(_ name: String, place: String, count: Int, for e: Element, size: CGSize, magnitude: Double, arguments: ShaderArguments, time: Float, moving: Bool, turn: Int) -> (bgra: [UInt8], width: Int)? {
        guard let fragment = machine(name), let placer = machine(place), size.width > 0, size.height > 0 else { return nil }
        let wanted = max(Double(size.width), Double(size.height)) * magnitude
        let fit = min(1, (moving ? Self.placedMovingSide : Self.placedStillSide) / max(1, wanted))
        let width = max(1, Int((Double(size.width) * magnitude * fit).rounded())), height = max(1, Int((Double(size.height) * magnitude * fit).rounded()))
        let id = ObjectIdentifier(e), held = shown[id] ?? Shown()
        shown[id] = held
        held.turn = turn
        let key = Key(width: width, height: height, size: size, arguments: arguments.values, time: time, place: place, count: count)
        if held.key == key { return (held.bgra, width) }
        var color = [SIMD4<Float>](repeating: .zero, count: width * height)
        LoomPlacedSprites.draw(fragment: fragment, placer: placer, count: count, size: SIMD2(Float(size.width), Float(size.height)), width: width, height: height,
                               time: time, arguments: arguments.values, into: &color)
        let bgra = InstanceRaster.bgra(color)
        held.key = key
        held.bgra = bgra
        computed += 1
        return (bgra, width)
    }

    private func pixels(_ image: InstanceImage, for held: Shown, turn: Int) -> (pixels: InstancePixels?, waits: Bool) {
        if let known = textures[image] {
            textures[image]?.turn = turn
            return (known.pixels, false)
        }
        guard let area = image.area else { return (nil, false) }
        held.wanted = image
        guard held.mayLoad, area <= remainingPixels else { return (nil, true) }
        remainingPixels -= area
        held.loaded = turn
        let made = image.pixels()
        if let made, image.stamp > 0 { textures[image] = (made, turn) }
        return (made, false)
    }

    private func work(_ name: String) -> Double {
        if let known = works[name] { return known }
        let made = programs[name]?.work ?? 1
        works[name] = made
        return made
    }

    func records(_ name: String, targets: [LoomShaderInstanceSpec], positions: [[Float]], asset: InstanceAsset?, image: InstanceImage?,
                 for e: Element, size: CGSize, magnitude: Double, arguments: ShaderArguments, time: Float, moving: Bool, turn: Int) -> (picture: (bgra: [UInt8], width: Int)?, waits: Bool) {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              magnitude.isFinite, magnitude > 0, targets.count == positions.count else { return (nil, false) }
        var fit = min(magnitude, Self.recordSide / max(Double(size.width), Double(size.height)))
        func side(_ length: CGFloat) -> Int { max(1, Int((Double(length) * fit).rounded())) }
        var width = side(size.width), height = side(size.height)
        let id = ObjectIdentifier(e), held = shown[id] ?? Shown()
        shown[id] = held
        held.turn = turn
        let key = Key(width: width, height: height, size: size, arguments: arguments.values, time: time, records: e.styleStamp, shader: name, image: image)
        if !moving, held.key == key { return (held.bgra.isEmpty ? nil : (held.bgra, held.bgra.count / 4 / held.rows), false) }
        let holds = !held.bgra.isEmpty && held.key?.shader == name
        painted += 1
        held.order = painted
        held.moves = moving
        let last = holds ? (held.bgra, held.bgra.count / 4 / held.rows) : nil
        if moving, holds, !held.mayDraw { return (last, true) }
        let fragment = instances(name) ? machine(name) : nil
        var texture: InstanceTexture?
        if let asset, let image, fragment != nil || name == "atlas" {
            let found = pixels(image, for: held, turn: turn)
            if found.waits { return (last, true) }
            texture = found.pixels.flatMap { InstanceTexture($0, columns: asset.columns, rows: asset.rows, linear: asset.linear) }
        }
        held.key = nil
        guard fragment != nil || texture != nil else { return (nil, false) }
        let keeps = !moving && (asset == nil || texture != nil && image?.stamp != 0)
        let share = Self.movingBudget / Double(max(1, movingLists)), left = max(Self.movingBudget - recorded, Self.movingBudget / 16)
        let limit = keeps ? Self.recordBudget : holds ? share : min(share, left)
        let weight = Self.pixelWork + (fragment == nil ? 0 : work(name))
        let quads = targets.enumerated().compactMap { InstanceQuad($1, values: positions[$0], index: $0, grid: texture?.grid) }
        func cost() -> Double {
            let pixels = InstanceRaster.pixels(quads, width: width, height: height, size: size)
            return Double(width * height) + Double(quads.count) * Self.recordWork + pixels.boxes * Self.boxWork + pixels.covered * weight
        }
        var spending = cost()
        let least = Self.leastRecordSide / max(Double(size.width), Double(size.height))
        while spending > (fit > least ? limit : Self.recordBudget), width > 1 || height > 1 {
            let next = fit * min(0.85, (limit / spending).squareRoot())
            fit = fit > least ? max(least, next) : next
            (width, height) = (side(size.width), side(size.height))
            spending = cost()
        }
        var bgra: [UInt8] = []
        if spending <= Self.recordBudget {
            let raster = InstanceRaster(width: width, height: height, size: size, fragment: fragment, texture: texture, arguments: arguments.values, time: time)
            quads.forEach(raster.draw)
            bgra = InstanceRaster.bgra(raster.color)
            computed += 1
            if !keeps { recorded += spending }
        }
        held.key = key
        held.bgra = bgra
        held.rows = height
        held.cost = spending
        held.drawn = turn
        if !keeps { held.key?.records = nil }
        return (bgra.isEmpty ? nil : (bgra, width), false)
    }

    func finish(turn: Int) {
        spent = 0
        recorded = 0
        painted = 0
        remainingPixels = Self.texturePixels
        textures = textures.filter { $0.value.turn >= turn }
        shown = shown.filter { $0.value.turn >= turn }
        let moving = shown.values.filter { $0.moves && $0.order > 0 }.sorted { ($0.drawn, $0.drawRank, $0.order) < ($1.drawn, $1.drawRank, $1.order) }
        movingLists = moving.count
        var planned = 0.0
        for (rank, list) in moving.enumerated() {
            list.drawRank = rank
            list.mayDraw = planned == 0 || planned + list.cost <= Self.movingBudget
            if list.mayDraw { planned += list.cost }
        }
        var images = Set<InstanceImage>(), area = 0
        let loading = shown.values.filter { $0.wanted != nil }.sorted { ($0.loaded, $0.loadRank, $0.order) < ($1.loaded, $1.loadRank, $1.order) }
        for (rank, list) in loading.enumerated() {
            list.loadRank = rank
            if let image = list.wanted, images.insert(image).inserted { area += image.area ?? 0 }
            list.mayLoad = area <= Self.texturePixels
        }
        for held in shown.values {
            if held.wanted == nil { held.mayLoad = true }
            held.wanted = nil
            held.order = 0
        }
    }
}
