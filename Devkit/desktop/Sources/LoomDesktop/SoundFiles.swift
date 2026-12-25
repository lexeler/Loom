#if LOOM_PORTABLE
import Foundation
import LoomAudio
import LoomAudioPayload
import LoomRenderer
import protocol LoomUI.LoomAudioAssetSource

final class SoundFiles: LoomAudioAssetSource {
    static let mostFiles = 256
    static var advice = ""
    private static var unknown = Set<String>()
    private static var unusable = Set<String>()

    let audioAssetScope = UUID().uuidString
    private let paths: [String: String]
    private let mostBytes: Int
    private let lock = NSLock()
    private var isStarted = false
    private var left: [(path: String, names: [String])]
    private var waiting: Set<String>
    private var payloads: [String: Data] = [:]
    private var requests: [String: [(Data?) -> Void]] = [:]

    init(_ source: URL, isFound: Bool = false, mostBytes: Int = 128 << 20) throws {
        self.mostBytes = mostBytes
        var isFolder: ObjCBool = false
        let isThere = FileManager.default.fileExists(atPath: source.path, isDirectory: &isFolder)
        let files = try isThere && isFolder.boolValue ? Self.folder(source) : Self.manifest(source, isFound: isFound)
        let paths = files.mapValues { $0.standardizedFileURL.path }
        let names = Dictionary(grouping: paths.keys) { paths[$0] ?? "" }
        guard names.count <= Self.mostFiles else { throw Failure("--sounds accepts at most \(Self.mostFiles) files") }
        for name in paths.keys where !(1...200).contains(name.utf8.count) || name.hasPrefix(".") || name.contains("/") || name.contains("\\") || name.hasPrefix("builtin:") {
            throw Failure("--sounds cannot use the name \(name): it needs 1 to 200 bytes, no slash, no dot at the start and no builtin:")
        }
        self.paths = paths
        left = names.map { (path: $0.key, names: $0.value.sorted()) }
        waiting = Set(paths.keys)
    }

    static func found(_ file: URL) -> SoundFiles? {
        do {
            return try SoundFiles(file, isFound: true)
        } catch {
            if unusable.insert(file.path).inserted { Log.warn("no own sounds: " + ((error as? Failure)?.description ?? "\(file.path) does not map names to files")) }
            return nil
        }
    }

    private static func manifest(_ file: URL, isFound: Bool) throws -> [String: URL] {
        let folder = file.deletingLastPathComponent()
        let files = try JSONDecoder().decode([String: String].self, from: read(file, limit: 1 << 20)).mapValues { URL(fileURLWithPath: $0, isDirectory: false, relativeTo: folder).standardizedFileURL }
        if isFound {
            for (name, path) in files where !contains(folder.standardizedFileURL, path) || !contains(folder.resolvingSymlinksInPath(), path.resolvingSymlinksInPath()) {
                throw Failure("the file of \"\(name)\" is outside of \(folder.path), only --sounds accepts that")
            }
        }
        return files
    }

    private static func contains(_ folder: URL, _ file: URL) -> Bool { file.path.hasPrefix(folder.path.hasSuffix("/") ? folder.path : folder.path + "/") }

    private static func folder(_ folder: URL) throws -> [String: URL] {
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles).filter {
            !$0.lastPathComponent.hasPrefix(".") && ["wav", "caf", "m4a", "aac", "flac", "mp3", "ogg", "oga", "aiff", "aif", "aifc"].contains($0.pathExtension.lowercased())
        }
        var names = Dictionary(files.map { ($0.lastPathComponent, $0) }) { first, _ in first }
        for (stem, group) in Dictionary(grouping: files, by: { $0.deletingPathExtension().lastPathComponent }) where group.count == 1 && names[stem] == nil { names[stem] = group[0] }
        return names
    }

    private static func read(_ file: URL, limit: Int) throws -> Data {
        guard let info = try? file.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), info.isRegularFile == true, let size = info.fileSize, size <= limit else {
            throw Failure("--sounds expected a file of at most \(limit >> 20) MiB at \(file.path)")
        }
        return try Data(contentsOf: file)
    }

    static func reportUnknown(_ name: String) {
        if unknown.count < mostFiles, unknown.insert(name).inserted { Log.warn("no sound \"\(name)\"" + advice) }
    }

    func prepare() {
        lock.lock()
        defer { lock.unlock() }
        guard !isStarted else { return }
        isStarted = true
        DispatchQueue.global(qos: .userInitiated).async { [self] in decode() }
    }

    private func next() -> (path: String, names: [String])? {
        lock.lock()
        defer { lock.unlock() }
        guard !left.isEmpty else { return nil }
        return left.remove(at: left.firstIndex { $0.names.contains { requests[$0] != nil } } ?? 0)
    }

    private func decode() {
        let sizes = Dictionary(uniqueKeysWithValues: Set(paths.values).map { ($0, (try? FileManager.default.attributesOfItem(atPath: $0))?[.size] as? Int ?? 0) })
        lock.lock()
        left.sort { (sizes[$0.path] ?? 0, $0.path) < (sizes[$1.path] ?? 0, $1.path) }
        lock.unlock()
        var room = mostBytes
        while let (path, names) = next() {
            var payload: Data?
            do {
                var limits = LoomAudioLibrary.limits(for: .app)
                limits.maxPayloadBytes = min(limits.maxPayloadBytes, room)
                let decoded = try LoomAudioPayload.decodeFile(Self.read(URL(fileURLWithPath: path), limit: limits.maxFileBytes), limits: limits).encoded()
                payload = decoded
                room -= decoded.count
            } catch {
                Log.warn("no sound for \"\(names.joined(separator: "\", \""))\": " + reason(error, path))
            }
            lock.lock()
            for name in names { payloads[name] = payload }
            waiting.subtract(names)
            let asked = names.flatMap { requests.removeValue(forKey: $0) ?? [] }
            lock.unlock()
            if !asked.isEmpty { LoomAudioTimers.shared.main { for finish in asked { finish(payload) } } }
        }
    }

    private func reason(_ error: Error, _ path: String) -> String {
        switch error {
        case let failure as Failure: return failure.description
        case LoomAudioPayloadError.limitExceeded: return "\(path) is longer than ten minutes, or it does not fit into \(mostBytes >> 20) MiB of decoded sound with the others"
        case LoomAudioPayloadError.badFormat: return "cannot read \(path) (badFormat), a sound has 8 to 48 kHz and one or two channels"
        default: return "cannot read \(path) (\(error))"
        }
    }

    func audioPayloadData(named name: String) -> Data? {
        guard paths[name] != nil else {
            Self.reportUnknown(name)
            return nil
        }
        prepare()
        lock.lock()
        defer { lock.unlock() }
        return payloads[name]
    }

    func loadAudioPayload(named name: String, _ completion: @escaping (Data?) -> Void) {
        guard paths[name] != nil else {
            Self.reportUnknown(name)
            return completion(nil)
        }
        prepare()
        lock.lock()
        guard waiting.contains(name) else {
            let payload = payloads[name]
            lock.unlock()
            return completion(payload)
        }
        let asked = ProcessInfo.processInfo.systemUptime
        requests[name, default: []].append { payload in
            let late = ProcessInfo.processInfo.systemUptime - asked
            if payload != nil, late >= 0.35 { Log.warn("\"\(name)\" was ready \(String(format: "%.1f", late)) s after it was asked for: a loop or music starts now, a sound that plays once is dropped") }
            completion(payload)
        }
        lock.unlock()
    }
}
#endif
