import Foundation
import LoomCompiler
import LoomCore
import LoomDesktop
import LoomNavigation
import LoomUI

let environment = ProcessInfo.processInfo.environment
let program = try LoomHostProgram(Array(CommandLine.arguments.dropFirst()), size: CGSize(width: 420, height: 300))
let window = LoomViewWindow(size: program.size)
let attributes: [NSAttributedString.Key: Any] = [.font: LoomFont.systemFont(ofSize: 18), .foregroundColor: LoomColor.black]
let mention = NSAttributedString.Key("mention")

func report(_ values: [String: Any]) {
    let line = String(decoding: try! JSONSerialization.data(withJSONObject: values, options: [.sortedKeys]), as: UTF8.self)
    FileHandle.standardOutput.write(Data("hosted: \(line)\n".utf8))
}

func initialText(_ kind: String) -> NSAttributedString {
    guard kind == "attachments" else { return NSAttributedString(string: kind, attributes: attributes) }
    var picture = attributes, name = attributes
    picture[.attachment] = LoomTextInlineAttachment(identifier: "emoji", size: CGSize(width: 18, height: 18), text: ":)")
    (name[mention], name[.foregroundColor]) = ("user", LoomColor(red: 0, green: 0.3, blue: 0.8, alpha: 1))
    let text = NSMutableAttributedString(string: "a", attributes: attributes)
    text.append(NSAttributedString(string: "\u{fffc}", attributes: picture))
    text.append(NSAttributedString(string: "@Ann", attributes: name))
    return text
}

func open(_ id: String, at y: CGFloat, text: NSAttributedString) throws -> (view: LoomView, editor: LoomTypesetEditor) {
    let view = LoomView(document: try LoomCompiler.compile("Rect().fillWidth().fillHeight()"), context: LoomUIContext(theme: .light, localize: { $0 }),
                        frame: CGRect(x: 20, y: y, width: 380, height: 100), trust: .app)
    window.root.addSubview(view)
    let editor = LoomTypesetEditor()
    editor.attach(to: view)
    editor.setAttributedText(text)
    func place(_ range: NSRange) -> [Int] {
        guard let rect = editor.rect(for: range).map({ view.convert($0.rect, to: nil) }) else { return [] }
        return [rect.minX, rect.minY, rect.width, rect.height].map { Int($0.rounded()) }
    }
    func state(_ event: String) {
        let marked = editor.markedRange, selection = editor.selection
        var styled: [[Any]] = []
        editor.attributedText.enumerateAttributes(in: NSRange(location: 0, length: editor.attributedText.length)) { found, range, _ in
            if found[.attachment] != nil { styled.append(["attachment", range.location, range.length]) }
            if found[mention] != nil { styled.append(["mention", range.location, range.length]) }
        }
        report(["editor": id, "event": event, "text": editor.string, "selection": [selection.location, selection.length], "styled": styled,
                "marked": marked.location == NSNotFound ? [] : [marked.location, marked.length], "caret": place(NSRange(location: NSMaxRange(selection), length: 0)),
                "markedRect": marked.location == NSNotFound ? [] : place(marked)])
    }
    editor.onTextChange = { state("text") }
    editor.onSelectionChange = { state("selection") }
    editor.onFocusChange = { state($0 ? "focus" : "blur") }
    editor.keyHandler = { event in
        guard LoomKeyNames.navigation(event.keyCode) == "return", !event.eventModifiers.contains(.shift) else { return false }
        report(["editor": id, "event": "send", "text": editor.string])
        return true
    }
    return (view, editor)
}

let first = try open("first", at: 20, text: initialText(environment["HOSTED_TEXT"] ?? ""))
let second = try open("second", at: 160, text: initialText(""))
window.makeFirstResponder(first.view)
if let range = environment["HOSTED_SELECTION"]?.split(separator: ",").compactMap({ Int($0) }), range.count == 2 {
    first.editor.select(NSRange(location: range[0], length: range[1]))
} else {
    first.editor.select(NSRange(location: first.editor.string.utf16.count, length: 0))
}
Thread {
    while let command = readLine() {
        DispatchQueue.main.async {
            switch command {
            case "replace": first.editor.setAttributedText(initialText("draft"))
            case "focus": window.makeFirstResponder(second.view)
            default: return
            }
            report(["editor": "first", "event": command])
        }
    }
}.start()
report(["editor": "first", "event": "ready"])
exit(try program.run(window, title: "Hosted editor") ? 0 : 1)
