import LoomSIMD

struct SceneLighting3D {
    static let maxPoints = 4

    private(set) var sun: Node3D?
    private(set) var isDefault = false
    private(set) var direction = simd_normalize(F3(-0.4, -1, -0.3))
    private(set) var color = F3(0, 0, 0)
    private(set) var ambient = F3(0, 0, 0)
    private(set) var contacts = ContactShadows3D()
    private(set) var points = 0
    private(set) var pointPos: (F4, F4, F4, F4) = (.zero, .zero, .zero, .zero)
    private(set) var pointColor: (F4, F4, F4, F4) = (.zero, .zero, .zero, .zero)

    init(_ nodes: [Node3D], contactTarget: F3? = nil) {
        var hasAmbient = false
        for node in nodes {
            if node.kind == .model, let contactTarget { contacts.consider(node, around: contactTarget) }
            guard node.kind == .light, node.shown else { continue }
            switch node.lightKind {
            case .directional: if sun == nil { sun = node }
            case .ambient:
                ambient += node.lightColor * node.intensity
                hasAmbient = true
            case .point:
                guard points < Self.maxPoints else { continue }
                add(F4(node.worldPosition, node.range), F4(node.lightColor * node.intensity, 0))
            }
        }
        if let sun {
            direction = sun.direction
            color = sun.lightColor * sun.intensity
        } else if !hasAmbient, points == 0 {
            isDefault = true
            ambient = F3(repeating: 0.45)
            color = F3(repeating: 0.75)
        }
    }

    private mutating func add(_ position: F4, _ light: F4) {
        switch points {
        case 0: (pointPos.0, pointColor.0) = (position, light)
        case 1: (pointPos.1, pointColor.1) = (position, light)
        case 2: (pointPos.2, pointColor.2) = (position, light)
        default: (pointPos.3, pointColor.3) = (position, light)
        }
        points += 1
    }
}
