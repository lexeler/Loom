import AppKit
import LoomCore
import LoomUI

func pin(_ item: Any, to other: Any, _ edges: NSLayoutConstraint.Attribute...) {
    NSLayoutConstraint.activate((edges.isEmpty ? [.top, .leading, .trailing, .bottom] : edges).map {
        NSLayoutConstraint(item: item, attribute: $0, relatedBy: .equal, toItem: other, attribute: $0, multiplier: 1, constant: 0)
    })
}

final class DemoToolPane: NSView {
    let host: LoomChromeHostView
    private(set) var state = ToolPaneState()

    override init(frame: CGRect) {
        host = LoomChromeHostView(source: EditorChromeDocuments.toolPane, frame: CGRect(origin: .zero, size: frame.size))
        super.init(frame: frame)
        host.autoresizingMask = [.width, .height]
        host.onEmit = { [weak self] name, args in self?.receive(name, args) }
        addSubview(host)
    }

    required init?(coder: NSCoder) { fatalError() }

    func prepare(_ tool: LoomDemoTool) {
        state.reset(help: tool.help)
        show()
    }

    var text: String {
        get { state.text }
        set { if state.text != newValue { state.text = newValue; show() } }
    }

    func addButton(_ title: String, checked: Bool? = nil, action: @escaping () -> Void) {
        let control = ToolPaneControl(checked == nil ? .button : .check, title) { _ in action() }
        control.selected = checked == true ? 1 : 0
        add(control)
    }

    @discardableResult
    func addMenu(_ titles: [String], selected: Int = 0, description: String, action: ((Int) -> Void)? = nil) -> ToolPaneControl {
        let control = ToolPaneControl(.menu, description, action: action)
        (control.choices, control.selected) = (titles, selected)
        add(control)
        return control
    }

    func addField(_ hint: String, value: String = "") -> ToolPaneControl {
        let control = ToolPaneControl(.field, hint)
        control.stringValue = value
        add(control)
        return control
    }

    private func add(_ control: ToolPaneControl) {
        control.changed = { [weak self] in self?.show() }
        state.controls.append(control)
        show()
    }

    func receive(_ name: String, _ args: [Value]) {
        if name == "menu", let index = args.first?.asInt, state.controls.indices.contains(index) { return popUp(index) }
        if name == "copy" { return LoomHostPasteboard.copy(text) }
        state.handle(name, args)
        show()
    }

    private func popUp(_ index: Int) {
        let menu = NSMenu(), control = state.controls[index]
        for (choice, title) in control.choices.enumerated() {
            let item = NSMenuItem(title: title, action: #selector(choose(_:)), keyEquivalent: "")
            (item.target, item.tag, item.representedObject, item.state) = (self, choice, index, choice == control.selected ? .on : .off)
            menu.addItem(item)
        }
        let at = host.loomView.element(id: "tool.\(index)").map { host.loomView.absoluteFrame($0) } ?? .zero
        menu.popUp(positioning: control.choices.indices.contains(control.selected) ? menu.item(at: control.selected) : nil, at: at.origin, in: host.loomView)
    }

    @objc private func choose(_ item: NSMenuItem) {
        if let index = item.representedObject as? Int { receive("choose", [.int(index), .int(item.tag)]) }
    }

    private func show() {
        for (name, value) in state.values { host.set(name, value) }
        host.flush()
    }
}
