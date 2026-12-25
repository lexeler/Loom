#if LOOM_PORTABLE
import CLoomHost
import Foundation
import LoomCore

final class QueueShaper {
    private final class Worker {
        private let asked = DispatchSemaphore(value: 0)
        private let answered = DispatchSemaphore(value: 0)
        private var job: (() -> Void)?

        init() {
            let thread = Thread { [self] in
                QueueShaper.census.withLock { QueueShaper.running += 1 }
                defer { QueueShaper.census.withLock { QueueShaper.running -= 1 } }
                while true {
                    asked.wait()
                    guard perform() else { return loom_ink_end() }
                    job = nil
                    answered.signal()
                }
            }
            thread.name = "Loom text"
            thread.qualityOfService = .userInitiated
            thread.start()
        }

        private func perform() -> Bool {
            guard let job else { return false }
            job()
            return true
        }

        func run(_ work: () -> Void) {
            withoutActuallyEscaping(work) { work in
                job = work
                asked.signal()
                answered.wait()
            }
        }

        func stop() { asked.signal() }
    }

    static let shared = QueueShaper()
    private static let census = NSLock()
    private static var running = 0

    /// How many threads of this kind are alive, for the tests.
    static var threads: Int { census.withLock { running } }

    private static let clusterLimit = 1 << 20

    private let turn = NSLock()
    private let currentFonts: () -> UInt32
    private let byteLimit: Int
    private lazy var worker = Worker()
    private var isStarted = false
    private var shaper: HostTextShaper?
    private var fonts: UInt32 = 0
    private var bytes = 0
    private(set) var renewals = 0

    init(byteLimit: Int = 1 << 16, fonts: @escaping () -> UInt32 = { loom_text_fonts() }) {
        self.byteLimit = byteLimit
        currentFonts = fonts
    }

    deinit {
        if isStarted { worker.stop() }
    }

    func clusters(of text: String, _ face: Face, italic: Bool, kern: Double) -> [LoomGlyphCluster] {
        guard !text.isEmpty else { return [] }
        return turn.withLock {
            let newest = currentFonts()
            if newest == fonts, let known = shaper?.remembered(text, face, italic: italic, kern: kern) { return known }
            isStarted = true
            var made: [LoomGlyphCluster] = []
            worker.run {
                let shaper = readyShaper(newest, for: text.utf8.count)
                made = shaper.clusters(of: text, style: shaper.style(face, italic: italic, kern: kern))
            }
            return made
        }
    }

    private func readyShaper(_ newest: UInt32, for count: Int) -> HostTextShaper {
        let isNew = shaper == nil || newest != fonts
        if isNew || bytes + count > byteLimit {
            loom_ink_end()
            _ = loom_ink_begin()
            bytes = 0
            renewals += 1
        }
        bytes += count
        let ready = isNew ? HostTextShaper(byteLimit: Self.clusterLimit) : shaper ?? HostTextShaper(byteLimit: Self.clusterLimit)
        (shaper, fonts) = (ready, newest)
        return ready
    }
}
#endif
