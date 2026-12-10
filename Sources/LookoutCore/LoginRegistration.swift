import Observation
import ServiceManagement

@MainActor @Observable
public final class LoginRegistration {
    public private(set) var status: SMAppService.Status
    public private(set) var message: String?
    private let read: () -> SMAppService.Status
    private let register: () throws -> Void
    private let unregister: () throws -> Void

    public convenience init() {
        let service = SMAppService.mainApp
        self.init(read: { service.status }, register: service.register, unregister: { try service.unregister() })
    }

    init(read: @escaping () -> SMAppService.Status, register: @escaping () throws -> Void,
         unregister: @escaping () throws -> Void) {
        self.read = read
        self.register = register
        self.unregister = unregister
        status = read()
    }

    public var isRegistered: Bool { status == .enabled || status == .requiresApproval }
    public var needsApproval: Bool { status == .requiresApproval }

    public func refresh() { status = read() }

    public func setEnabled(_ enabled: Bool) {
        refresh()
        guard enabled != isRegistered else { return }
        message = nil
        do {
            if enabled { try register() } else { try unregister() }
        } catch {
            message = enabled
                ? "macOS could not register Lookout. Move Lookout to Applications and check Login Items in System Settings."
                : "macOS could not remove Lookout. Check Login Items in System Settings."
        }
        refresh()
    }

    public func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
}
