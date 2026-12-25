import Foundation

public struct LoomProcessCounters {
    public let instructions: UInt64
    public let cycles: UInt64
    public let nanojoules: UInt64
    public let peakFootprint: UInt64
}

public enum LoomBenchCounters {
    public static func holdFullSpeed() -> NSObjectProtocol {
        pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0)
        return ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical, .idleDisplaySleepDisabled], reason: "benchmark")
    }

    private struct TaskInfo {
        let words: ArraySlice<integer_t>

        init(_ flavor: Int32, size: Int) {
            var count = mach_msg_type_number_t(size / MemoryLayout<integer_t>.stride)
            var buffer = [integer_t](repeating: 0, count: Int(count))
            let result = task_info(mach_task_self_, task_flavor_t(flavor), &buffer, &count)
            words = result == KERN_SUCCESS ? buffer.prefix(Int(count)) : []
        }

        func value(at offset: Int?) -> UInt64 {
            guard let offset, offset % 4 == 0 else { return 0 }
            let index = offset / 4
            guard index >= 0, index + 1 < words.count else { return 0 }
            return UInt64(UInt32(bitPattern: words[index])) | (UInt64(UInt32(bitPattern: words[index + 1])) << 32)
        }
    }

    package static func footprint() -> UInt64 {
        let info = TaskInfo(TASK_VM_INFO, size: MemoryLayout<task_vm_info_data_t>.size)
        return info.value(at: MemoryLayout<task_vm_info_data_t>.offset(of: \.phys_footprint))
    }

    public static func footprintKB() -> Double {
        Double(footprint()) / 1024
    }

    package static func power() -> (gpu: UInt64, interrupts: UInt64, idleWakeups: UInt64) {
        let info = TaskInfo(TASK_POWER_INFO_V2, size: MemoryLayout<task_power_info_v2>.size)
        return (info.value(at: MemoryLayout<task_power_info_v2>.offset(of: \.gpu_energy.task_gpu_utilisation)),
                info.value(at: MemoryLayout<task_power_info_v2>.offset(of: \.cpu_energy.task_interrupt_wakeups)),
                info.value(at: MemoryLayout<task_power_info_v2>.offset(of: \.cpu_energy.task_platform_idle_wakeups)))
    }

    public static let unavailableReason: String? = {
        #if DEBUG || LOOM_BENCH
        return nil
        #else
        return "instruction counters are compiled only into Debug builds and LOOM_BENCH=1 builds"
        #endif
    }()

    package static func processInstructions() -> UInt64 { process()?.instructions ?? 0 }

    public static func process() -> LoomProcessCounters? {
        #if DEBUG || LOOM_BENCH
        return DarwinCounters.process()
        #else
        return nil
        #endif
    }

    public static func counters() -> (instructions: UInt64, cycles: UInt64)? {
        #if DEBUG || LOOM_BENCH
        return DarwinCounters.thread()
        #else
        return nil
        #endif
    }
}
