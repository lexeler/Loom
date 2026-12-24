import LoomCore

extension LoomView {
    func projectIntoScene(_ control: LoomNativeControl, frame: CGRect, in content: CALayer?) {
        guard let projected = control as? LoomSceneProjectedControl else { return }
        guard let content else { return unprojectFromScene(projected) }
        let id = ObjectIdentifier(projected.projectedView)
        let plane = sceneProjections[id] ?? Self.projectionPlane()
        sceneProjections[id] = plane
        LoomLayerTransaction.begin(animated: false)
        if plane.superlayer !== content { content.addSublayer(plane) }
        if plane.frame != frame { plane.frame = frame }
        LoomLayerTransaction.commit()
        projected.projectedView.mountRenderedLayers(in: plane)
    }

    func unprojectFromScene(_ control: AnyObject) {
        guard let projected = control as? LoomSceneProjectedControl,
              let plane = sceneProjections.removeValue(forKey: ObjectIdentifier(projected.projectedView)) else { return }
        projected.projectedView.mountRenderedLayers(in: nil)
        plane.removeFromSuperlayer()
    }

    func scenePlane(of control: LoomNativeControl) -> CALayer? {
        (control as? LoomSceneProjectedControl).flatMap { sceneProjections[ObjectIdentifier($0.projectedView)] }
    }

    func sceneProjection(of view: LoomView) -> CALayer? { sceneProjections[ObjectIdentifier(view)] }

    private static func projectionPlane() -> CALayer {
        let plane = CALayer()
        plane.anchorPoint = .zero
        plane.actions = ["bounds": NSNull(), "position": NSNull(), "sublayers": NSNull(), "onOrderIn": NSNull(), "onOrderOut": NSNull()]
        return plane
    }
}
