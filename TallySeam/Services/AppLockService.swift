import Foundation
import LocalAuthentication
import Observation

/// Abstraction over LocalAuthentication so the lock logic can be unit-tested.
protocol DeviceAuthenticating: Sendable {
    /// True when Face ID, Touch ID or a device passcode is set up.
    func canAuthenticate() -> Bool
    /// Asks for Face ID / Touch ID, falling back to the device passcode.
    func authenticate(reason: String) async -> Bool
    var biometryName: String { get }
}

struct LocalDeviceAuthenticator: DeviceAuthenticating {
    func canAuthenticate() -> Bool {
        var error: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
    }

    func authenticate(reason: String) async -> Bool {
        let context = LAContext()
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            return false
        }
    }

    var biometryName: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return "Passcode"
        }
    }
}

/// What the store says about the app lock. A read that fails is never taken for "off": the person may have turned it on.
enum AppLockPreference: Equatable, Sendable {
    /// Turned off, or a new installation that has no settings yet.
    case off
    case on
    /// The settings couldn't be read, so nothing is shown until they can be.
    case unreadable

    init(reading settings: () throws -> AppSettings?) {
        do { self = try settings()?.requireBiometricUnlock == true ? .on : .off } catch { self = .unreadable }
    }
}

/// App lock state. When enabled, the app starts locked and locks again whenever it goes to the background.
/// The decision to require unlock is stored in `AppSettings.requireBiometricUnlock`.
@MainActor
@Observable
final class AppLockController {
    private(set) var isLocked: Bool
    private(set) var isAuthenticating = false
    /// TallySeam couldn't read whether the lock is on. It stays closed, and Face ID can't open it: only reading the
    /// settings can.
    private(set) var isPreferenceUnreadable = false
    private let authenticator: any DeviceAuthenticating

    convenience init(isEnabled: Bool, authenticator: any DeviceAuthenticating = LocalDeviceAuthenticator()) {
        self.init(preference: isEnabled ? .on : .off, authenticator: authenticator)
    }

    init(preference: AppLockPreference, authenticator: any DeviceAuthenticating = LocalDeviceAuthenticator()) {
        self.authenticator = authenticator
        isPreferenceUnreadable = preference == .unreadable
        // If the device passcode was removed, iOS can no longer verify the owner, so the lock can't be
        // enforced. Locking anyway would shut the user out of their own data, so it is not applied.
        isLocked = preference == .unreadable || (preference == .on && authenticator.canAuthenticate())
    }

    var biometryName: String { authenticator.biometryName }
    var isAvailable: Bool { authenticator.canAuthenticate() }

    func lockIfEnabled(_ isEnabled: Bool) { follow(isEnabled ? .on : .off) }

    /// Locks when the preference asks for it or can't be read. Once it can be read again the lock goes by what it says:
    /// open when it is off, Face ID or the passcode when it is on. An ordinary lock is never opened here.
    func follow(_ preference: AppLockPreference) {
        let wasUnreadable = isPreferenceUnreadable
        isPreferenceUnreadable = preference == .unreadable
        switch preference {
        case .unreadable: isLocked = true
        case .on where authenticator.canAuthenticate(): isLocked = true
        case .on, .off: if wasUnreadable { isLocked = false }
        }
    }

    func unlock() async {
        guard isLocked, !isPreferenceUnreadable, !isAuthenticating else { return }
        isAuthenticating = true
        defer { isAuthenticating = false }
        if await authenticator.authenticate(reason: "Unlock your financial data") {
            // The preference may have become unreadable while Face ID was asking.
            if !isPreferenceUnreadable { isLocked = false }
        } else {
            DiagnosticsService.shared.log(.authenticationFailed)
        }
    }

    /// Turning the lock on or off requires the owner to authenticate first.
    func confirmChange() async -> Bool {
        guard authenticator.canAuthenticate() else { return false }
        return await authenticator.authenticate(reason: "Confirm it's you to change the app lock")
    }
}
