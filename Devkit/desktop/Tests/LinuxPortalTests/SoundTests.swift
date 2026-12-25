import Foundation
import LoomAudioPayload
import PlatformLinux
import PlatformServices
import XCTest
@testable import LinuxPortal

final class SoundTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("loom-sounds-\(UUID().uuidString)")

    override func setUpWithError() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func theme(_ name: String, _ files: [String]) throws -> URL {
        let theme = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: theme, withIntermediateDirectories: true)
        for file in files { try silence.write(to: theme.appendingPathComponent(file)) }
        return theme
    }

    func testThePlatformPlaysAndStopsASound() throws {
        let idle = LinuxIdleTime(isWaylandSession: false, mutter: { nil }, screenSaver: { nil })
        let sounds = LinuxPlatform(portal: nil, notifications: nil, monitors: nil, idle: idle, sounds: HostSounds(folders: [])).sounds
        let file = folder.appendingPathComponent("Звук.wav")
        try silence.write(to: file)
        let sound = try XCTUnwrap(sounds.sound(contentsOf: file, byReference: false))
        try FileManager.default.removeItem(at: file)
        sound.volume = 0
        XCTAssertFalse(sound.stop())
        XCTAssertTrue(sound.play())
        XCTAssertTrue(sound.play())
        XCTAssertTrue(sound.stop())
        XCTAssertFalse(sound.stop())
    }

    func testCommonFormatsNeedNoOtherProgram() throws {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../media/fixtures").standardizedFileURL
        for name in ["tone.mp3", "tone.flac", "tone.m4a", "tone.aac", "tone.caf", "tone.ogg"] {
            let file = try Data(contentsOf: fixtures.appendingPathComponent(name)), wave = try XCTUnwrap(HostSounds.plainWave(file), name)
            XCTAssertEqual(try LoomAudioPayload.decodeWave(Data(wave), limits: .plugin), try LoomAudioPayload.decodeFile(file, limits: .plugin), name)
        }
        let stereo = LoomAudioPayload(sampleRate: 11025, channels: 2, frames: 3, samples: [0.5, -1, 0, 0.25, 2, -0.125])
        XCTAssertEqual(try LoomAudioPayload.decodeWave(Data(HostSounds.wave(stereo)), limits: .plugin), stereo)
        func plain(seconds: Int) -> Data {
            func number(_ value: Int, _ width: Int) -> Data { Data((0..<width).map { UInt8(truncatingIfNeeded: value >> ((width - 1 - $0) * 8)) }) }
            let length = seconds * 8000, format = [number(Int(8000.0.bitPattern), 8), Data("lpcm".utf8), number(0, 4), number(1, 4), number(1, 4), number(1, 4), number(8, 4)].reduce(Data(), +)
            return [Data("caff".utf8), number(1 << 16, 4), Data("desc".utf8), number(32, 8), format, Data("data".utf8), number(length + 4, 8), Data(count: length + 4)].reduce(Data(), +)
        }
        XCTAssertEqual(HostSounds.plainWave(plain(seconds: 180))?.count, 180 * 8000 * 4 + 44)
        XCTAssertNil(HostSounds.plainWave(plain(seconds: 181)))
        for data in [silence, Data("OggS".utf8) + Data(count: 60), Data()] { XCTAssertNil(HostSounds.plainWave(data)) }
    }

    func testThePlatformRepeatsASoundUntilItIsStopped() throws {
        let idle = LinuxIdleTime(isWaylandSession: false, mutter: { nil }, screenSaver: { nil })
        let sounds = LinuxPlatform(portal: nil, notifications: nil, monitors: nil, idle: idle, sounds: HostSounds(folders: [])).sounds
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../media/fixtures").standardizedFileURL
        let file = folder.appendingPathComponent("ring.wav")
        try silence.write(to: file)
        XCTAssertNil(sounds.repeatingSound(contentsOf: folder.appendingPathComponent("missing.wav"), repeats: -1))
        for url in [file] + ["tone.caf", "tone.m4a", "tone.mp3"].map({ fixtures.appendingPathComponent($0) }) {
            for repeats in [Int.min, -1, 0, 3, .max] {
                let sound = try XCTUnwrap(sounds.repeatingSound(contentsOf: url, repeats: repeats), "\(url.lastPathComponent) \(repeats)")
                sound.volume = 0
                XCTAssertTrue(sound.play())
                XCTAssertTrue(sound.stop())
                XCTAssertFalse(sound.stop())
            }
        }
    }

    func testRepeatingSoundsNeedAFileWithData() throws {
        let file = folder.appendingPathComponent("ring.wav"), sounds = HostSounds(folders: [])
        XCTAssertNil(sounds.makeRepeatingSound(fileURL: file, repeats: -1))
        XCTAssertNil(sounds.makeRepeatingSound(fileURL: folder, repeats: -1))
        try Data().write(to: file)
        XCTAssertNil(sounds.makeRepeatingSound(fileURL: file, repeats: -1))
        try Data(count: LinuxFeedback.defaultMaxSoundDataBytes + 1).write(to: file)
        XCTAssertNil(sounds.makeRepeatingSound(fileURL: file, repeats: -1))
        try silence.write(to: file)
        XCTAssertNotNil(sounds.makeRepeatingSound(fileURL: file, repeats: -1))
    }

    func testNamesComeFromTheThemeOfTheUserFirst() throws {
        let user = try theme("user", ["complete.oga", "camera.disabled"])
        let system = try theme("system", ["complete.oga", "bell.wav", "message-new.ogg", "camera.oga"])
        let sounds = HostSounds(folders: [user, system])
        XCTAssertEqual(sounds.file(named: "complete")?.path, user.appendingPathComponent("complete.oga").path)
        XCTAssertEqual(sounds.file(named: "bell")?.path, system.appendingPathComponent("bell.wav").path)
        XCTAssertEqual(sounds.file(named: "message-new-instant")?.path, system.appendingPathComponent("message-new.ogg").path)
        XCTAssertNotNil(sounds.makeSound(named: "Glass"))
        for name in ["", "missing", "camera", "../system/bell", ".hidden"] { XCTAssertNil(sounds.file(named: name), name) }
    }

    func testTheThemeFoldersFollowTheEnvironment() {
        func folders(_ environment: [String: String]) -> [String] { HostSounds.themeFolders(environment: environment, home: "/home/me").map(\.path) }
        let end = "/sounds/freedesktop/stereo"
        XCTAssertEqual(folders([:]), ["/home/me/.local/share", "/usr/local/share", "/usr/share"].map { $0 + end })
        XCTAssertEqual(folders(["XDG_DATA_HOME": "/data", "XDG_DATA_DIRS": "relative:/app/share"]), ["/data", "/app/share"].map { $0 + end })
        XCTAssertEqual(folders(["XDG_DATA_HOME": "relative", "XDG_DATA_DIRS": "/app/share"]), ["/home/me/.local/share", "/app/share"].map { $0 + end })
        XCTAssertEqual(folders(["XDG_DATA_HOME": "/data", "XDG_DATA_DIRS": "relative:other"]), ["/data", "/usr/local/share", "/usr/share"].map { $0 + end })
    }

    func testMissingEmptyAndOversizedFilesMakeNoSound() throws {
        let sounds = HostSounds(folders: [])
        let file = folder.appendingPathComponent("file.wav")
        XCTAssertNil(sounds.makeSound(fileURL: file, byReference: true))
        XCTAssertNil(sounds.makeSound(fileURL: folder, byReference: true))
        try Data().write(to: file)
        XCTAssertNil(sounds.makeSound(fileURL: file, byReference: true))
        try Data(count: LinuxFeedback.defaultMaxSoundDataBytes + 1).write(to: file)
        XCTAssertNil(sounds.makeSound(fileURL: file, byReference: true))
    }

    func testTheThemeSoundsOnTheDevice() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LOOM_SOUND_SMOKE"] == "1")
        LinuxPlatform.install()
        let sounds = Platform.current.sounds
        XCTAssertTrue(sounds.isAudible(.system))
        sounds.beep()
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertTrue(try XCTUnwrap(sounds.sound(named: "Glass")).play())
        Thread.sleep(forTimeInterval: 2.5)
    }

    private var silence: Data {
        var wave = Data("RIFF".utf8) + [68, 1, 0, 0] + Data("WAVEfmt ".utf8) + [16, 0, 0, 0, 1, 0, 1, 0, 0xC0, 0x5D, 0, 0, 0x80, 0xBB, 0, 0, 2, 0, 16, 0]
        wave += Data("data".utf8) + [32, 1, 0, 0] + Data(count: 288)
        return wave
    }
}
