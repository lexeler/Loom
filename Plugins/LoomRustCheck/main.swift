import Foundation

let arguments = CommandLine.arguments
let (root, library, script) = (arguments[1], arguments[2], arguments[3])
func stop(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}
let manager = FileManager.default
guard let built = (try? manager.attributesOfItem(atPath: library)[.modificationDate]) as? Date else {
    stop("The Rust library \(library) is missing: run `\(script)` once, then build again.")
}
let folder = root + "/rust"
for case let file as String in manager.enumerator(atPath: folder) ?? FileManager.DirectoryEnumerator() {
    guard !file.hasPrefix("target"), file.hasSuffix(".rs") || file.hasSuffix("Cargo.toml") || file == "Cargo.lock",
          let changed = (try? manager.attributesOfItem(atPath: folder + "/" + file)[.modificationDate]) as? Date, changed > built else { continue }
    stop("The Rust library is older than rust/\(file): run `\(script)`, then build again.")
}
