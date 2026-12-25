import Foundation
import LoomCore

struct LoomImageKey: Hashable {
    let name: String
    let width: CGFloat
    let height: CGFloat
    let scale: CGFloat
    let options: LoomImageOptions

    init(name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions) {
        self.name = name
        width = size.width
        height = size.height
        self.scale = scale
        self.options = options
    }

    var size: CGSize { CGSize(width: width, height: height) }
}

final class LoomImageLoads {
    typealias Deliver = (_ image: LoomPixelImage?, _ final: Bool) -> Void
    typealias Update = (_ image: LoomPixelImage?, _ animated: Bool) -> Void
    typealias Start = (_ key: LoomImageKey, _ deliver: @escaping Deliver) -> (() -> Void)?
    typealias Render = (_ image: LoomPixelImage, _ key: LoomImageKey) -> LoomPixelImage?

    struct Stores {
        let ready: LoomImageCache<LoomImageKey>
        let partial: LoomImageCache<LoomImageKey>
    }

    struct Loader {
        let prefix: String
        let start: Start
        let render: Render
    }

    private final class Subscriber {
        let update: Update
        var shown: Bool
        var visible = true
        var cancelled = false

        init(update: @escaping Update, shown: Bool) {
            self.update = update
            self.shown = shown
        }
    }

    private final class Job {
        let key: LoomImageKey
        let work: LoomImageWork
        let start: (Job) -> (() -> Void)?
        var subscribers: [Subscriber] = []
        var cancelLoad: (() -> Void)?

        init(key: LoomImageKey, work: LoomImageWork, start: @escaping (Job) -> (() -> Void)?) {
            self.key = key
            self.work = work
            self.start = start
        }

        func updatePriority() { work.setVisible(subscribers.contains { $0.visible }) }

        func stop() {
            work.cancel()
            let cancel = cancelLoad
            cancelLoad = nil
            cancel?()
        }
    }

    private let stores: Stores
    private let queue: OperationQueue
    private let deliveries: LoomImageDeliveries
    private let schedule: (@escaping () -> Void) -> Void
    private var loaders: [Loader] = []
    private var jobs: [LoomImageKey: Job] = [:]
    private var pending: [Job] = []

    private(set) var started = 0
    var active: Int { jobs.count }

    init(stores: Stores, queue: OperationQueue, deliveries: LoomImageDeliveries,
         schedule: @escaping (@escaping () -> Void) -> Void = { action in DispatchQueue.main.async { action() } }) {
        self.stores = stores
        self.queue = queue
        self.deliveries = deliveries
        self.schedule = schedule
    }

    deinit {
        for job in jobs.values { job.stop() }
    }

    func register(_ loader: Loader) { loaders.append(loader) }

    func handles(_ name: String) -> Bool { loader(for: name) != nil }

    private func loader(for name: String) -> Loader? { loaders.first { name.hasPrefix($0.prefix) } }

    func hasReadyImage(_ key: LoomImageKey) -> Bool { (stores.ready.get(key) ?? stores.partial.get(key) ?? nil) != nil }

    func load(_ key: LoomImageKey, update: @escaping Update) -> LoomImageRequest? {
        if let ready = stores.ready.get(key) {
            update(ready, false)
            return nil
        }
        guard let loader = loader(for: key.name) else { return nil }
        var shown = false
        if let stage = stores.partial.get(key), let image = stage {
            update(image, false)
            shown = true
        }
        let job = jobs[key] ?? makeJob(key, loader)
        let subscriber = Subscriber(update: update, shown: shown)
        job.subscribers.append(subscriber)
        job.updatePriority()
        return LoomImageRequest(priority: { [weak self, weak job, weak subscriber] visible in
            guard let self, let job, let subscriber, self.jobs[key] === job, !subscriber.cancelled else { return false }
            if subscriber.visible != visible {
                subscriber.visible = visible
                job.updatePriority()
            }
            return true
        }, cancel: { [weak self, weak job, weak subscriber] in
            subscriber?.cancelled = true
            guard let self, let job, self.jobs[key] === job else { return }
            job.subscribers.removeAll { $0.cancelled }
            if job.subscribers.isEmpty {
                self.jobs[key] = nil
                job.stop()
            } else {
                job.updatePriority()
            }
        })
    }

    private func makeJob(_ key: LoomImageKey, _ loader: Loader) -> Job {
        let job = Job(key: key, work: LoomImageWork(queue: queue, deliveries: deliveries)) { [weak self] job in
            loader.start(key) { [weak self, weak job] image, final in
                guard let job, final || image != nil else { return }
                job.work.submit(final: final) { [weak self, weak job] in
                    guard let job, !job.work.cancelled else { return }
                    let ready = image.flatMap { loader.render($0, key) }
                    guard final || ready != nil else { return }
                    job.work.deliver { [weak self, weak job] in
                        guard let job else { return }
                        self?.finish(job, ready, final: final)
                    }
                }
            }
        }
        jobs[key] = job
        started += 1
        pending.append(job)
        if pending.count == 1 { schedule { [weak self] in self?.startPending() } }
        return job
    }

    private func startPending() {
        let batch = pending
        pending.removeAll()
        let visible = batch.filter { $0.work.isVisible }, speculative = batch.filter { !$0.work.isVisible }
        for job in visible + speculative where !job.work.cancelled {
            let cancel = job.start(job)
            if job.work.cancelled { cancel?() } else { job.cancelLoad = cancel }
        }
    }

    private func finish(_ job: Job, _ image: LoomPixelImage?, final: Bool) {
        guard jobs[job.key] === job, image != nil || final else { return }
        if final {
            if image != nil { stores.ready.set(job.key, image) }
            if stores.partial.get(job.key) != nil { stores.partial.set(job.key, nil) }
            jobs[job.key] = nil
            job.cancelLoad = nil
        } else {
            stores.partial.set(job.key, image)
        }
        for subscriber in job.subscribers where !subscriber.cancelled {
            subscriber.update(image, subscriber.shown)
            if image != nil { subscriber.shown = true }
        }
        if final { job.subscribers.removeAll() }
    }
}
