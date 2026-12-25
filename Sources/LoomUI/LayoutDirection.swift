extension LoomView {
    func applyLayoutDirection() {
        guard turnLayout(rightToLeft: isRightToLeftLayout) else { return }
        renderer.detach(runtime.root)
        update(force: true)
    }
}
