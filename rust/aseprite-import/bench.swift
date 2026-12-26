import Foundation

func peakMegabytes() -> Double {
    let text = (try? String(contentsOfFile: "/proc/self/status", encoding: .utf8)) ?? ""
    for line in text.split(separator: "\n") where line.hasPrefix("VmHWM:") {
        return (Double(line.split(separator: " ")[1]) ?? 0) / 1024
    }
    return 0
}

func faults() -> Int {
    let text = (try? String(contentsOfFile: "/proc/self/stat", encoding: .utf8)) ?? ""
    guard let close = text.lastIndex(of: ")") else { return 0 }
    let fields = text[text.index(after: close)...].split(separator: " ")
    return fields.count > 7 ? Int(fields[7]) ?? 0 : 0
}

let arguments = CommandLine.arguments
guard arguments.count == 4, let runs = Int(arguments[2]), runs > 0, let data = FileManager.default.contents(atPath: arguments[1]) else { exit(2) }
let stage = arguments[3]
let bytes = [UInt8](data)
let clock = ContinuousClock()
var times: [Double] = []
var sink = 0
let document: LoomAsepriteDocument
do { document = try LoomAseprite.parse(bytes) } catch { FileHandle.standardError.write(Data("\(error)\n".utf8)); exit(1) }
let before = faults()
for _ in 0..<runs {
    let elapsed = clock.measure {
        do {
            switch stage {
            case "parse": sink &+= try LoomAseprite.parse(bytes).frames.count
            case "compose": sink &+= try document.compositedFrames().count
            default: sink &+= try document.makeSpriteSheet(named: "bench").art.indices.count
            }
        } catch { FileHandle.standardError.write(Data("\(error)\n".utf8)); exit(1) }
    }
    times.append(Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18)
}
let each = (faults() - before) / runs
if sink < 0 { exit(1) }
times.sort()
print(String(format: "runs %d | median %.4f ms | best %.4f ms | worst %.4f ms | peak %.1f MB | faults %d", runs, times[runs / 2] * 1000, times[0] * 1000, times[runs - 1] * 1000, peakMegabytes(), each))
