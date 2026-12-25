import CLoomHost
import Foundation
import LoomAudioPayload
import PlatformLinux
import PlatformServices

final class HostSounds: LinuxSoundHost {
    private static let names = ["Glass": "complete"]
    private let folders: [URL]

    init(folders: [URL] = HostSounds.themeFolders()) {
        self.folders = folders
    }

    static func themeFolders(environment: [String: String] = ProcessInfo.processInfo.environment, home: String = NSHomeDirectory()) -> [URL] {
        HostFiles.dataFolders(environment, home: home).map {
            URL(fileURLWithPath: $0).appendingPathComponent("sounds/freedesktop/stereo")
        }
    }

    func isAudible(_ output: PlatformSoundOutput) -> Bool { loom_sound_audible() }

    func bell() { makeSound(named: "bell")?.play() }

    func playSystemSound(fileURL: URL) -> Bool { makeSound(fileURL: fileURL, byReference: true)?.play() ?? false }

    func makeSound(named name: String) -> LinuxSoundPlayback? {
        file(named: Self.names[name] ?? name).flatMap { makeSound(fileURL: $0, byReference: true) }
    }

    func makeSound(fileURL: URL, byReference: Bool) -> LinuxSoundPlayback? { read(fileURL).flatMap(makeSound(data:)) }

    /// Plays the file again `repeats` more times, as often as the Mac and Windows do; a negative number goes on until the sound is stopped.
    func makeRepeatingSound(fileURL: URL, repeats: Int) -> LinuxSoundPlayback? {
        read(fileURL).flatMap { $0.isEmpty ? nil : HostSound($0, repeats: Int32(clamping: repeats)) }
    }

    private func read(_ fileURL: URL) -> Data? {
        guard let values = try? fileURL.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true,
              let size = values.fileSize, size <= LinuxFeedback.defaultMaxSoundDataBytes else { return nil }
        return try? Data(contentsOf: fileURL)
    }

    func makeSound(data: Data) -> LinuxSoundPlayback? { data.isEmpty ? nil : HostSound(data) }

    static func plainWave(_ data: Data) -> [UInt8]? {
        let limits = LoomAudioLimits(maxFileBytes: LinuxFeedback.defaultMaxSoundDataBytes, maxSeconds: 180, maxPayloadBytes: 180 * 48000 * 8 + LoomAudioPayload.headerSize, maxSampleRate: 192_000)
        guard LoomAudioContainer.sniff(data) != .wav else { return nil }
        return try? wave(LoomAudioPayload.decodeFile(data, limits: limits))
    }

    static func wave(_ sound: LoomAudioPayload) -> [UInt8] {
        func number(_ value: Int, _ width: Int) -> [UInt8] { (0..<width).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }
        let frame = sound.channels * 4, length = sound.frames * frame
        var wave = Array("RIFF".utf8) + number(length + 36, 4) + Array("WAVEfmt ".utf8) + number(16, 4) + number(3, 2) + number(sound.channels, 2)
        wave += number(sound.sampleRate, 4) + number(sound.sampleRate * frame, 4) + number(frame, 2) + number(32, 2) + Array("data".utf8) + number(length, 4)
        wave.reserveCapacity(wave.count + length)
        for index in 0..<sound.frames {
            for channel in 0..<sound.channels {
                let bits = sound.samples[channel * sound.frames + index].bitPattern
                for shift in [0, 8, 16, 24] as [UInt32] { wave.append(UInt8(truncatingIfNeeded: bits >> shift)) }
            }
        }
        return wave
    }

    func file(named name: String) -> URL? {
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/") else { return nil }
        var parts = name.split(separator: "-", omittingEmptySubsequences: false)
        while !parts.isEmpty {
            let name = parts.joined(separator: "-")
            for folder in folders {
                for type in ["disabled", "oga", "ogg", "wav"] {
                    let file = folder.appendingPathComponent(name + "." + type)
                    guard FileManager.default.fileExists(atPath: file.path) else { continue }
                    return type == "disabled" ? nil : file
                }
            }
            parts.removeLast()
        }
        return nil
    }
}

extension HostSounds: LinuxCursorHost {
    func applyCursor(_ cursor: LinuxCursorName) {}
    func setCursorVisible(_ visible: Bool) {}
}

private final class HostSound: LinuxSoundPlayback {
    private let data: Data
    private let repeats: Int32
    private var id: UInt32 = 0
    var volume: Float = 1 {
        didSet { loom_sound_volume(id, volume) }
    }

    init(_ data: Data, repeats: Int32 = 0) {
        self.data = data
        self.repeats = repeats
    }

    func play() -> Bool {
        stop()
        id = loom_sound_open(volume)
        guard id != 0 else { return false }
        DispatchQueue.global(qos: .userInitiated).async { [data, id, repeats] in
            let bytes = HostSounds.plainWave(data) ?? [UInt8](data)
            loom_start_bytes(id, bytes, bytes.count, repeats)
        }
        return true
    }

    @discardableResult
    func stop() -> Bool {
        defer { id = 0 }
        loom_sound_stop(id)
        return id != 0
    }
}
