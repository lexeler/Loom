#if os(Linux) || os(Windows)
import CLoomHost
import Foundation
import Loom3D
import LoomCore

final class ScenePanels: ElementBodies {
    private final class Sheet {
        private static var last: UInt32 = 0
        let id: UInt32

        init() {
            Self.last &+= 1
            id = Self.last
        }

        deinit { loom_panel_close(id) }
    }

    private static let drawn: UInt32 = 2
    private static let failed: UInt32 = 0

    private unowned let screen: Screen
    private(set) var driver: SceneDriver3D?
    private weak var scene: Element?
    var bodies: ElementBodies?
    private var pointer: CGPoint?
    private var sheets: [ObjectIdentifier: Sheet] = [:]
    private var painted: Element?
    private(set) var pictures = 0

    init(_ screen: Screen) { self.screen = screen }

    func hold(_ driver: SceneDriver3D?, of scene: Element?) {
        self.scene = scene
        guard driver !== self.driver else { return }
        self.driver?.holdsPanels = false
        driver?.holdsPanels = true
        self.driver = driver
        sheets = [:]
    }

    func release(from driver: SceneDriver3D) {
        if driver === self.driver { sheets = [:] }
    }

    func paint(in driver: SceneDriver3D, backing: Double) {
        guard driver === self.driver else { return }
        let views = driver.panelViews(backing: CGFloat(backing))
        let live = Set(views.map { ObjectIdentifier($0.element) })
        if sheets.keys.contains(where: { !live.contains($0) }) { sheets = sheets.filter { live.contains($0.key) } }
        for view in views { paint(view, driver) }
    }

    private func paint(_ view: PanelView3D, _ driver: SceneDriver3D) {
        let painter = screen.painter, element = view.element, size = element.frame.size, scale = Double(view.scale)
        let sheet = sheets[ObjectIdentifier(element)] ?? Sheet()
        sheets[ObjectIdentifier(element)] = sheet
        loom_panel_begin(Float(size.width), Float(size.height))
        painted = element
        var canvas = Canvas()
        canvas.scale = scale
        _ = painter.glass.capture { painter.draw(element, painter.look(element), canvas, Area(CGRect(origin: .zero, size: size))) }
        painted = nil
        let made = loom_panel_end(sheet.id, Float(scale))
        if made.state == Self.failed { return driver.show(nil, for: element) }
        guard made.state == Self.drawn else { return }
        let width = Int(made.width), height = Int(made.height)
        var texels = [SIMD4<UInt8>](repeating: .zero, count: width * height)
        guard loom_panel_copy(sheet.id, &texels, texels.count * 4) else { return driver.show(nil, for: element) }
        pictures += 1
        driver.show(PanelPicture3D(width: width, height: height, extent: CGSize(width: Double(size.width) * scale, height: Double(size.height) * scale), texels: texels), for: element)
    }

    func hits(in scene: Element, at point: CGPoint) -> [Element] {
        guard let driver, scene === self.scene else { return [] }
        pointer = point
        return driver.panelHits(at: point).map(\.element)
    }

    func aim(at point: CGPoint) {
        guard let scene else { return }
        pointer = screen.window(scene).inverse?.apply(point)
    }

    func letsPointerThrough(_ element: Element) -> Bool {
        guard let driver, let panel = sequence(first: element, next: \.parent).first(where: { $0.style.panel3d != .null }) else { return false }
        return driver.letsPointerThrough(panel)
    }

    func placement(of element: Element) -> BodyPlacement? {
        guard element.style.panel3d != .null else { return bodies?.placement(of: element) }
        if element === painted { return BodyPlacement(pose: Affine()) }
        guard let projection = driver?.panelProjection(of: element) else { return nil }
        let middle = CGPoint(x: element.frame.width / 2, y: element.frame.height / 2)
        guard let tangent = pointer.flatMap(projection.unproject).flatMap(projection.tangent) ?? projection.tangent(at: middle) else { return nil }
        return BodyPlacement(pose: Affine(a: tangent.a, b: tangent.b, c: tangent.c, d: tangent.d, tx: tangent.tx, ty: tangent.ty))
    }

    func hides(_ element: Element) -> Bool { bodies?.hides(element) ?? false }

    func chains(in container: Element) -> [BodyChain] { bodies?.chains(in: container) ?? [] }

    func softBodies(in container: Element) -> [SoftBody] { bodies?.softBodies(in: container) ?? [] }

    func softBody(of element: Element) -> SoftBody? { bodies?.softBody(of: element) }

    func camera(of container: Element) -> Affine? { bodies?.camera(of: container) }
}
#endif
