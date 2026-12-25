#if os(Windows) && LOOM_PLATFORM_SERVICES
import CLoomHost
import Foundation
import HostInput
import PlatformServices
import PlatformWindows

final class HostPasskeys: WindowsPasskeyHost {
    private static let creations = HostReplies<Result<WindowsRegistration, WindowsPasskeyFailure>>()

    let signsIn = false
    private let window: () -> UInt64

    init(window: @escaping () -> UInt64 = { 0 }) {
        self.window = window
    }

    var isSupported: Bool { loom_passkey_supported() }

    func getAssertion(_ query: WindowsAssertionQuery, for window: PlatformWindow, reply: @escaping (WindowsAssertion?) -> Void) -> PlatformObservation {
        reply(nil)
        return PlatformBlockObservation {}
    }

    func makeCredential(_ query: WindowsRegistrationQuery, for window: PlatformWindow,
                        reply: @escaping (Result<WindowsRegistration, WindowsPasskeyFailure>) -> Void) -> PlatformObservation {
        let id = Self.creations.add(reply)
        let user = [UInt8](query.userID)
        let options = LoomPasskeyOptions(user_verification: query.userVerification, attestation: query.attestation, timeout: query.timeoutMilliseconds, resident_key: query.requiresResidentKey)
        let isStarted = loom_passkey_make(id, self.window(), query.relyingParty, user, user.count, query.userName, String(decoding: query.clientDataJSON, as: UTF8.self),
                                          query.hashAlgorithm, query.algorithms, query.algorithms.count, options) { id, status, credential, attestation in
            let result = HostPasskeys.result(id, status, credential, attestation)
            WindowsPlatform.onMain { HostPasskeys.creations.answer(id, result) }
        }
        if !isStarted { WindowsPlatform.onMain { HostPasskeys.creations.answer(id, .failure(.notImplemented)) } }
        return PlatformBlockObservation { loom_passkey_stop(id) }
    }

    private static func result(_ id: UInt32, _ status: Int32, _ credential: Int, _ attestation: Int) -> Result<WindowsRegistration, WindowsPasskeyFailure> {
        var bytes = [UInt8](repeating: 0, count: credential + attestation)
        guard status == 0, loom_passkey_copy(id, &bytes, bytes.count) else { return .failure(WindowsPasskeyFailure(status: status)) }
        return .success(WindowsRegistration(credentialID: Data(bytes.prefix(credential)), attestation: Data(bytes.dropFirst(credential))))
    }
}
#endif