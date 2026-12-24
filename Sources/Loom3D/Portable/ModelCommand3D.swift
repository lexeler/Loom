import LoomCore

enum ModelCommand3D: String, CaseIterable {
    case play = "g3d.play"
    case stop = "g3d.stop"
    case setSpeed = "g3d.setSpeed"
    case setTime = "g3d.setTime"

    func apply(_ args: [Value], in scene: Scene3DModel) -> Bool {
        guard let id = args.first?.asString, let player = scene.node(id)?.animPlayer else { return false }
        func num(_ i: Int) -> Float? { args.clampedFloat(at: i, limit: 1e6) }
        switch self {
        case .play:
            guard args.count >= 2, let clip = args[1].asString, player.asset.clipIndexByName[clip] != nil else { return false }
            let loop = args.count > 2 ? args[2].isTruthy : true
            player.play(clip: clip, loop: loop, blend: num(3) ?? 0, speed: num(4))
        case .stop:
            player.stop()
        case .setSpeed:
            guard let speed = num(1) else { return false }
            player.setSpeed(speed)
        case .setTime:
            guard let time = num(1) else { return false }
            player.setTime(time)
        }
        if player.isActive { scene.animatingModels = true }
        return true
    }
}
