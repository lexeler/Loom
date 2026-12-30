import CLoomHost
import Foundation
import HostInput
import PlatformServices

final class HostPowerBus: PlatformPower {
    static let shared = HostPowerBus()
    private let lock = NSLock()
    private var lastID: UInt64 = 0
    private let readings = HostEventObservers<(id: UInt64, battery: PlatformBattery)>()

    private init() {}

    func observeBattery(on queue: DispatchQueue, _ handler: @escaping (PlatformBattery) -> Void) -> PlatformObservation {
        let watch = PlatformWatch(queue: queue, handler: PlatformBattery.ignoringRisesOfOnePercent(handler))
        let id = lock.withLock {
            lastID &+= 1
            return lastID
        }
        let listening = readings.add { [weak watch] reading in
            if reading.id == id { watch?.refresh { $0(reading.battery) } }
        }
        watch.follow(PlatformBlockObservation {
            listening.cancel()
            loom_power_stop(id)
        })
        loom_power_observe(id) { id, present, percentage in
            guard let battery = present ? PlatformBattery(percent: percentage) : .absent else { return }
            HostPowerBus.shared.readings.notify((id, battery))
            HostMainQueue.wake()
        }
        return watch
    }
}
