import AppKit

let path = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "names.txt"
let names = try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n").map(String.init)
let sizes: [CGFloat] = [10, 12, 15, 19, 24, 44]
let weights: [(String, NSFont.Weight)] = [("light", .light), ("regular", .regular), ("semibold", .semibold), ("bold", .bold)]
print("name\tsize\tweight\twidth\theight")
for name in names {
    for size in sizes {
        for (label, weight) in weights {
            let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
            if let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) {
                print("\(name)\t\(size)\t\(label)\t\(image.size.width)\t\(image.size.height)")
            } else {
                print("\(name)\t\(size)\t\(label)\tnone\tnone")
            }
        }
    }
}
