#if os(Windows) && LOOM_PLATFORM_SERVICES
import CLoomHost
import Foundation
import HostInput
import PlatformServices

enum HostMovieJoin {
    private static let running = HostReplies<Int64>()

    static func start(_ paths: [String], range: Range<Double>?, to path: String, completion: @escaping (Double?) -> Void) -> PlatformObservation {
        let files = ([path] + paths).map { $0.replacingOccurrences(of: "/", with: "\\", options: .literal) }
        let times = [range?.lowerBound ?? 0, range?.upperBound].map { $0.map { Int64((min($0, 1_000_000) * 10_000_000).rounded()) } ?? .max }
        let id = running.add { completion($0 > 0 ? Double($0) / 10_000_000 : nil) }
        guard files.allSatisfy({ !$0.utf8.contains(0) && !$0.utf8.contains(10) }),
              loom_movie_join(id, files.dropFirst().joined(separator: "\n"), files[0], times[0], times[1], { HostMovieJoin.running.answer($0, $1) }) else {
            running.remove(id)
            completion(nil)
            return PlatformBlockObservation {}
        }
        return PlatformBlockObservation { loom_movie_join_stop(id) }
    }
}
#endif
