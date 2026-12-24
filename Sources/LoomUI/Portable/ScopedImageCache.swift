import Foundation
import LoomCore
#if !LOOM_PORTABLE
import LoomCoreAnimationCA
#endif

public final class LoomImageDisplayScope {
    public let id: Int

    fileprivate init(id: Int) {
        self.id = id
    }

    deinit {
        LoomScopedImageCache.scopeClosed(id)
    }
}

public final class LoomScopedImageCache {
    private typealias Book = LoomScopedImageBook<LoomPixelImage, LoomPurgeableImages, LoomSampleBuffer?>

    private struct VolatileCandidate {
        let key: Int
        let generation: Int
        let lastUsed: TimeInterval
        let image: LoomPixelImage
    }

    private struct PreparedStore {
        let key: Int
        let generation: Int
        let lastUsed: TimeInterval
        let store: LoomPurgeableImages
        let slice: Int
    }

    private final class WeakCache {
        weak var value: LoomScopedImageCache?
        init(_ value: LoomScopedImageCache) {
            self.value = value
        }
    }

    static let volatileMinimumCost = 8 * 1024
    public static func wallClock() -> TimeInterval { Date().timeIntervalSinceReferenceDate }

    public let countLimit: Int
    public let byteLimit: Int
    public let volatileByteLimit: Int
    public let idleTimeout: TimeInterval
    public let closedScopeGrace: TimeInterval
    public let volatileAfter: TimeInterval
    private let clock: () -> TimeInterval

    private let lock = NSLock()
    private var book: Book
    private var sweepTimer: DispatchSourceTimer?
    private var sweepScheduledAt: TimeInterval?
    private let sweepQueue = DispatchQueue(label: "loom.scopedImageCache.sweep", qos: .utility)

    public init(countLimit: Int, byteLimit: Int, volatileByteLimit: Int? = nil, idleTimeout: TimeInterval, closedScopeGrace: TimeInterval, volatileAfter: TimeInterval = .infinity, sweepInterval: TimeInterval = 60, clock: @escaping () -> TimeInterval = LoomScopedImageCache.wallClock) {
        let policy = LoomScopedImagePolicy(countLimit: countLimit, byteLimit: byteLimit, volatileByteLimit: volatileByteLimit, idleTimeout: idleTimeout, closedScopeGrace: closedScopeGrace, volatileAfter: volatileAfter, sweepInterval: sweepInterval)
        book = Book(policy: policy)
        self.countLimit = countLimit
        self.byteLimit = byteLimit
        self.volatileByteLimit = policy.volatileByteLimit
        self.idleTimeout = idleTimeout
        self.closedScopeGrace = closedScopeGrace
        self.volatileAfter = volatileAfter
        self.clock = clock
        LoomScopedImageCache.register(self)
    }

    deinit {
        sweepTimer?.cancel()
    }

    public func setImage(_ image: LoomPixelImage, sampleBuffer: LoomSampleBuffer?, forKey key: Int) {
        let cost = image.bytesPerRow * image.height
        lock.lock()
        var released = book.insert(image, extra: sampleBuffer, cost: cost, for: key, now: clock())
        ensureSweepTimer(forDelay: min(idleTimeout, volatileAfter))
        lock.unlock()

        released.removeAll()
    }

    public func image(forKey key: Int) -> (LoomPixelImage, LoomSampleBuffer?)? {
        lock.lock()
        guard let entry = book.entries[key] else {
            lock.unlock()
            return nil
        }
        if let image = entry.image {
            book.use(key, now: clock())
            lock.unlock()
            return (image, entry.extra)
        }
        if let image = entry.store?.makeImage(slice: entry.storeSlice) {
            var released = book.restore(key, as: image, now: clock())
            ensureSweepTimer(forDelay: min(idleTimeout, volatileAfter))
            lock.unlock()
            released.removeAll()
            return (image, entry.extra)
        }
        let removed = book.remove(key)
        if book.isEmpty {
            stopSweepTimer()
        }
        lock.unlock()
        withExtendedLifetime(removed) {}
        return nil
    }

    public func removeImage(forKey key: Int) {
        lock.lock()
        let removed = book.remove(key)
        if book.isEmpty {
            stopSweepTimer()
        }
        lock.unlock()
        _ = removed
    }

    public func removeAll() {
        lock.lock()
        let removed = book.removeAll()
        stopSweepTimer()
        lock.unlock()
        _ = removed
    }

    @discardableResult
    public func removeUnused() -> Int {
        var released: [Book.Entry] = []
        var candidates: [VolatileCandidate] = []
        var bytes = 0
        lock.lock()
        var unused: [Int] = []
        for key in Array(book.entries.keys) where isSolelyOwned(key) {
            guard let entry = book.entries[key], let image = entry.image else {
                continue
            }
            if entry.cost >= LoomScopedImageCache.volatileMinimumCost, parksWhenIdle(entry) {
                candidates.append(VolatileCandidate(key: key, generation: entry.generation, lastUsed: entry.lastUsed, image: image))
            } else {
                unused.append(key)
            }
        }
        for key in unused {
            if let entry = book.remove(key) {
                bytes += entry.cost
                released.append(entry)
            }
        }
        if book.isEmpty {
            stopSweepTimer()
        } else if candidates.isEmpty {
            rescheduleSweepTimer(now: clock())
        }
        lock.unlock()
        released.removeAll()
        if !candidates.isEmpty {
            makeVolatile(&candidates)
        }
        return bytes
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return book.entries.count
    }

    var cost: Int {
        lock.lock()
        defer { lock.unlock() }
        return book.residentCost + book.parkedCost
    }

    var residentCost: Int {
        lock.lock()
        defer { lock.unlock() }
        return book.residentCost
    }

    var volatileCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return book.entries.values.filter { $0.image == nil }.count
    }

    var volatileRegionCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return Set(book.entries.values.compactMap { $0.image == nil ? $0.store.map(ObjectIdentifier.init) : nil }).count
    }

    func isVolatile(forKey key: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return book.entries[key]?.image == nil && book.entries[key]?.store != nil
    }

    func simulatePurge(forKey key: Int) {
        lock.lock()
        let store = book.entries[key]?.store
        lock.unlock()
        store?.simulatePurge()
    }

    private func parksWhenIdle(_ entry: Book.Entry) -> Bool {
        guard let image = entry.image else {
            return false
        }
        return book.policy.mayPark(hasSampleBuffer: entry.extra != nil, rejected: entry.isParkRejected) && LoomPurgeableImages.canStore(image)
    }

    func sweep() {
        #if LOOM_PORTABLE
        LoomScopedImageCache.closeLostScopes()
        #endif
        let now = clock()
        var candidates: [VolatileCandidate] = []

        lock.lock()
        if let scheduled = sweepScheduledAt, scheduled <= LoomScopedImageCache.wallClock() {
            sweepScheduledAt = nil
        }
        var released = book.removeExpired(now: now, isPurged: \.isPurged)
        if volatileAfter.isFinite {
            for key in Array(book.entries.keys) where isSolelyOwned(key) {
                guard let entry = book.entries[key], let image = entry.image, book.policy.isIdleEnoughToPark(lastUsed: entry.lastUsed, now: now), parksWhenIdle(entry) else {
                    continue
                }
                candidates.append(VolatileCandidate(key: key, generation: entry.generation, lastUsed: entry.lastUsed, image: image))
            }
        }
        if book.isEmpty {
            stopSweepTimer()
        } else if candidates.isEmpty {
            rescheduleSweepTimer(now: now)
        }
        lock.unlock()

        released.removeAll()
        if !candidates.isEmpty {
            makeVolatile(&candidates)
        }
    }

    private func makeVolatile(_ candidates: inout [VolatileCandidate]) {
        var prepared: [PreparedStore] = []
        var rejected: [(key: Int, generation: Int)] = []
        var small: [(candidate: VolatileCandidate, data: Data)] = []
        for candidate in candidates {
            guard let data = LoomPurgeableImages.pixelData(candidate.image) else {
                rejected.append((candidate.key, candidate.generation))
                continue
            }
            if candidate.image.bytesPerRow * candidate.image.height < LoomScopedImageCache.volatileMinimumCost {
                small.append((candidate, data))
            } else if let store = LoomPurgeableImages(copying: [(candidate.image, data)]) {
                prepared.append(PreparedStore(key: candidate.key, generation: candidate.generation, lastUsed: candidate.lastUsed, store: store, slice: 0))
            } else {
                rejected.append((candidate.key, candidate.generation))
            }
        }
        candidates.removeAll()
        for region in LoomImageRegions.pack(small.map { $0.candidate.image.bytesPerRow * $0.candidate.image.height }, limit: LoomPurgeableImages.sharedRegionLimit) {
            let batch = small[region]
            if let store = LoomPurgeableImages(copying: batch.map { ($0.candidate.image, $0.data) }) {
                for (slice, item) in batch.enumerated() {
                    prepared.append(PreparedStore(key: item.candidate.key, generation: item.candidate.generation, lastUsed: item.candidate.lastUsed, store: store, slice: slice))
                }
            } else {
                rejected.append(contentsOf: batch.map { ($0.candidate.key, $0.candidate.generation) })
            }
        }
        small.removeAll()

        var dropped: [LoomPixelImage] = []
        lock.lock()
        for item in rejected {
            book.rejectParking(item.key, generation: item.generation)
        }
        for item in prepared where book.mayPark(item.key, generation: item.generation, lastUsed: item.lastUsed) && isSolelyOwned(item.key) {
            if let image = book.park(item.key, in: item.store, slice: item.slice) {
                dropped.append(image)
            }
        }
        let evicted = book.evict()
        rescheduleSweepTimer(now: clock())
        lock.unlock()

        withExtendedLifetime(evicted) {}
        dropped.removeAll()
        prepared.removeAll()
    }

    private func isSolelyOwned(_ key: Int) -> Bool {
        #if LOOM_PORTABLE
        return book.isUnique(key)
        #else
        return LoomScopedImageCache.imageRetainCount(book.entries, key) <= LoomScopedImageCache.soleOwnerRetainCount + book.shares(key) - 1
        #endif
    }

    #if !LOOM_PORTABLE
    @inline(never)
    private static func imageRetainCount(_ entries: [Int: Book.Entry], _ key: Int) -> Int {
        guard let image = entries[key]?.image else {
            return Int.max
        }
        return CFGetRetainCount(image)
    }

    private static let soleOwnerRetainCount: Int = {
        let entries = probeBook().entries
        return entries.isEmpty ? 0 : imageRetainCount(entries, 0)
    }()

    @inline(never)
    private static func probeBook() -> Book {
        var book = Book(policy: LoomScopedImagePolicy(countLimit: 1, byteLimit: 1, volatileByteLimit: nil, idleTimeout: .infinity, closedScopeGrace: 0, volatileAfter: .infinity, sweepInterval: 0))
        guard let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue), let image = context.makeImage() else {
            return book
        }
        _ = book.insert(image, extra: nil, cost: 0, for: 0, now: 0)
        return book
    }
    #endif

    private func contains(_ image: LoomPixelImage) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return book.contains(image)
    }

    private func attach(_ image: LoomPixelImage, to scope: Int) {
        lock.lock()
        book.attach(image, to: scope, now: clock())
        lock.unlock()
    }

    private func closeScope(_ scope: Int) {
        lock.lock()
        var (released, orphaned) = book.close(scope: scope, now: clock())
        if book.isEmpty {
            stopSweepTimer()
        }
        lock.unlock()

        if orphaned {
            sweepQueue.asyncAfter(deadline: .now() + closedScopeGrace) { [weak self] in
                self?.sweep()
            }
        }
        released.removeAll()
    }

    private func ensureSweepTimer(forDelay candidateDelay: TimeInterval) {
        guard !book.isEmpty else {
            stopSweepTimer()
            return
        }
        guard candidateDelay.isFinite else {
            return
        }
        let delay = book.policy.sweepDelay(candidateDelay)
        let targetWall = LoomScopedImageCache.wallClock() + delay
        if book.policy.keepsTimer(scheduledAt: sweepTimer == nil ? nil : sweepScheduledAt, target: targetWall) {
            return
        }
        armSweepTimer(delay: delay, targetWall: targetWall)
    }

    private func rescheduleSweepTimer(now: TimeInterval) {
        guard let delay = book.nextSweepDelay(now: now, isPurged: \.isPurged, canPark: parksWhenIdle) else {
            stopSweepTimer()
            return
        }
        armSweepTimer(delay: delay, targetWall: LoomScopedImageCache.wallClock() + delay)
    }

    private func armSweepTimer(delay: TimeInterval, targetWall: TimeInterval) {
        let timer: DispatchSourceTimer
        if let existing = sweepTimer {
            timer = existing
        } else {
            let created = DispatchSource.makeTimerSource(queue: sweepQueue)
            created.setEventHandler { [weak self] in
                self?.sweep()
            }
            created.resume()
            sweepTimer = created
            timer = created
        }
        timer.schedule(deadline: .now() + delay, leeway: .milliseconds(Int(min(delay, 60) * 100)))
        sweepScheduledAt = targetWall
    }

    private func stopSweepTimer() {
        sweepTimer?.cancel()
        sweepTimer = nil
        sweepScheduledAt = nil
    }
}

extension LoomScopedImageCache {
    private static let registryLock = NSLock()
    private static var registry: [WeakCache] = []
    private static var nextScopeId: Int = 0

    private static func register(_ cache: LoomScopedImageCache) {
        registryLock.lock()
        registry.removeAll(where: { $0.value == nil })
        registry.append(WeakCache(cache))
        registryLock.unlock()
    }

    private static var liveCaches: [LoomScopedImageCache] {
        registryLock.lock()
        defer { registryLock.unlock() }
        return registry.compactMap { $0.value }
    }

    @discardableResult
    public static func removeUnusedFromAll() -> Int {
        return liveCaches.reduce(0) { $0 + $1.removeUnused() }
    }

    public static func noteDisplayed(_ image: LoomPixelImage, in host: LoomHost) {
        let holders = liveCaches.filter { $0.contains(image) }
        guard !holders.isEmpty, let scope = displayScope(for: host) else {
            return
        }
        for cache in holders {
            cache.attach(image, to: scope.id)
        }
    }

    static func makeScope() -> LoomImageDisplayScope {
        registryLock.lock()
        defer { registryLock.unlock() }
        nextScopeId += 1
        return LoomImageDisplayScope(id: nextScopeId)
    }

    fileprivate static func scopeClosed(_ scope: Int) {
        for cache in liveCaches {
            cache.closeScope(scope)
        }
    }
}
