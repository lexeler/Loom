#if os(Linux) || os(Windows)
import CLoomHost
import Foundation
import LoomSpelling

enum Speller {
    static let mostLanguages = 3

    static func check(_ text: String, environment: [String: String] = ProcessInfo.processInfo.environment, home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> [String] {
        guard !LoomSpellingWord.words(in: text).isEmpty else { return [] }
        let folders = folders(environment, home: home), files = dictionaries(in: folders), languages = languages(environment)
        var used: [String] = [], broken: [String] = []
        let checker = LoomSpellingChecker { script, done in
            done(choose(from: files, for: script, languages: languages).compactMap { file in
                guard let made = read(file) else {
                    broken.append(file.path)
                    return nil
                }
                used.append(file.lastPathComponent)
                return made
            })
        }
        let letters = Array(text.utf16), wrong = checker.misspellings(in: text).map { String(decoding: letters[$0], as: UTF16.self) }
        if !broken.isEmpty { throw Failure("cannot read the dictionary " + broken.joined(separator: ", ")) }
        if used.isEmpty { throw Failure("no dictionary for this text in " + folders.map(\.path).joined(separator: ", ")) }
        if Log.verbose { Log.warn("dictionaries: " + used.joined(separator: ", ")) }
        return wrong.map { word in
            let guesses = checker.suggestions(for: word)
            return guesses.isEmpty ? word : word + ": " + guesses.joined(separator: ", ")
        }
    }

    static func make(environment: [String: String] = ProcessInfo.processInfo.environment, home: URL = FileManager.default.homeDirectoryForCurrentUser, inBackground: Bool = true) -> LoomSpellingChecker {
        let personal = personalFile(environment, home: home)
        let learned = (try? Data(contentsOf: personal)).map { String(decoding: $0, as: UTF8.self) }?.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces.union(["\u{FEFF}"])) } ?? []
        func load(_ script: LoomSpellingScript) -> [LoomSpellingDictionary] {
            choose(from: dictionaries(in: folders(environment, home: home)), for: script, languages: languages(environment)).compactMap { file in
                let made = read(file)
                if made == nil { Log.warn("cannot read the dictionary \(file.path)") }
                return made
            }
        }
        func perform<T>(_ qos: DispatchQoS.QoSClass, _ work: @escaping () -> T, _ done: @escaping (T) -> Void) {
            guard inBackground else { return done(work()) }
            DispatchQueue.global(qos: qos).async {
                let made = work()
                DispatchQueue.main.async { done(made) }
                loom_host_signal()
            }
        }
        return LoomSpellingChecker(learned: learned, keep: { keep($0, in: personal) }, work: { perform(.userInitiated, $0, $1) }) { script, done in
            perform(.utility, { load(script) }, done)
        }
    }

    private static func personalFile(_ environment: [String: String], home: URL) -> URL {
        #if os(Windows)
        let folder = environment["LOCALAPPDATA"].map { URL(fileURLWithPath: $0) } ?? home
        #else
        let folder = environment["XDG_DATA_HOME"].flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil } ?? home.appendingPathComponent(".local/share")
        #endif
        return folder.appendingPathComponent("LoomDesktop/spelling.txt")
    }

    private static func keep(_ word: String, in file: URL) {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: file.path) { try Data().write(to: file) }
            let kept = try FileHandle(forUpdating: file)
            defer { try? kept.close() }
            let end = try kept.seekToEnd()
            if end > 0 { try kept.seek(toOffset: end - 1) }
            let last = try kept.read(upToCount: 1) ?? Data()
            try kept.write(contentsOf: Data(((last.isEmpty || last == Data([0x0A]) ? "" : "\n") + word + "\n").utf8))
        } catch {
            Log.warn("cannot keep the word: \(error)")
        }
    }

    private static func read(_ file: URL) -> LoomSpellingDictionary? {
        guard let affixes = try? Data(contentsOf: file.appendingPathExtension("aff")), let words = try? Data(contentsOf: file.appendingPathExtension("dic")) else { return nil }
        return LoomSpellingDictionary(affixes: [UInt8](affixes), words: [UInt8](words))
    }

    static func folders(_ environment: [String: String], home: URL) -> [URL] {
        #if os(Windows)
        return (environment["DICPATH"] ?? "").split(separator: ";").map { URL(fileURLWithPath: String($0)) }
        #else
        var folders = (environment["DICPATH"] ?? "").split(separator: ":").map(String.init)
        folders.append((environment["XDG_DATA_HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? home.path + "/.local/share") + "/hunspell")
        let shared = (environment["XDG_DATA_DIRS"] ?? "").split(separator: ":").map(String.init).filter { $0.hasPrefix("/") }
        for folder in (shared.isEmpty ? ["/usr/local/share", "/usr/share"] : shared) { folders += [folder + "/hunspell", folder + "/myspell", folder + "/myspell/dicts"] }
        return folders.map { URL(fileURLWithPath: $0) }
        #endif
    }

    static func dictionaries(in folders: [URL]) -> [String: URL] {
        var result: [String: URL] = [:]
        for folder in folders {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.sorted() ?? [] where name.hasSuffix(".dic") && !name.hasPrefix("hyph_") {
                let key = String(name.dropLast(4)), file = folder.appendingPathComponent(key)
                guard result[key] == nil, FileManager.default.fileExists(atPath: file.path + ".aff") else { continue }
                result[key] = file
            }
        }
        return result
    }

    static func languages(_ environment: [String: String]) -> [String] {
        var names = (environment["LANGUAGE"] ?? "").split(separator: ":").map(String.init)
        names += ["LC_ALL", "LC_MESSAGES", "LANG"].compactMap { environment[$0] }
        #if os(Windows)
        names += Locale.preferredLanguages
        #endif
        var result: [String] = []
        for name in names {
            let key = String(name.prefix { $0 != "." && $0 != "@" }).replacingOccurrences(of: "-", with: "_")
            if !key.isEmpty, key != "C", key != "POSIX", !result.contains(key) { result.append(key) }
        }
        return result
    }

    static func choose(from files: [String: URL], for script: LoomSpellingScript, languages: [String]) -> [URL] {
        func language(_ key: String) -> String { String(key.prefix { $0 != "_" && $0 != "-" }).lowercased() }
        func best(_ wanted: String) -> URL? {
            if let file = files[wanted] { return file }
            let own = language(wanted)
            let near = files.keys.filter { language($0) == own }.sorted()
            return (near.first { $0.lowercased() == own || $0.lowercased() == own + "_" + own } ?? near.first).flatMap { files[$0] }
        }
        var chosen: [URL] = [], used: Set<String> = []
        let own = languages.filter { LoomSpellingScript(language: language($0)) == script }
        if let first = own.first(where: { language($0) != "en" }), best(first) == nil { return [] }
        for wanted in own where used.insert(language(wanted)).inserted {
            if let file = best(wanted) { chosen.append(file) }
        }
        if script == .latin, !chosen.isEmpty, !used.contains("en"), let english = best("en_US") { chosen = chosen.prefix(mostLanguages - 1) + [english] }
        if chosen.isEmpty {
            let others = script == .latin ? ["en_US"] : Set(files.keys.map(language)).filter { LoomSpellingScript(language: $0) == script }.sorted()
            chosen = others.compactMap(best)
        }
        return Array(chosen.prefix(mostLanguages))
    }
}
#endif
