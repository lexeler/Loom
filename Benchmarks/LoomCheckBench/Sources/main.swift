import Foundation
import LoomCompiler
import LoomUI

let arguments = Array(CommandLine.arguments.dropFirst())
guard let mode = arguments.first, ["compile", "check"].contains(mode), arguments.count > 1 else {
    print("usage: loom-check-bench compile|check document.loom …")
    exit(2)
}
var count = 0
for path in arguments.dropFirst() {
    let file = URL(fileURLWithPath: path)
    _ = try LoomCompiler.compile(try String(contentsOf: file, encoding: .utf8),
                                 modules: LoomModules.fileResolver(root: LoomScreenBuild.moduleRoot(from: file.deletingLastPathComponent())),
                                 sourceID: file.path, warnings: mode == "check" ? { _ in count += 1 } : nil)
}
print("\(arguments.count - 1) documents, \(count) warnings")
