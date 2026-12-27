import ServiceManagement
import SwiftUI

@main
struct ProtonVPNMenuBar: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @StateObject private var vpn = VPN.shared

    /// Before anything else, so that crashes while starting are reported too.
    init() {
        CrashReports.start(settingsDirectory: AppEnvironment.live.settingsDirectory, version: AppEnvironment.live.version)
    }

    var body: some Scene {
        MenuBarExtra {
            Panel(vpn: vpn)
        } label: {
            Image(nsImage: vpn.icon)
                .accessibilityLabel("Proton VPN, \(vpn.activeState == "Connected" ? "connected to \(vpn.status.country ?? "a server")" : vpn.activeState.lowercased())")
        }
        .menuBarExtraStyle(.window)
    }
}

extension VPN {
    static let shared: VPN = {
        let vpn = VPN(environment: .live)
        vpn.onAlert = vpn.showAlert
        vpn.onUpdateAvailable = vpn.offerUpdate
        vpn.onShortcutChange = { VPN.shared.registerShortcuts() }
        vpn.registerShortcuts()
        vpn.start()
        return vpn
    }()
}

extension AppEnvironment {
    /// The real `protonvpn`, Proton's folders in your home, and the system's network, login items and
    /// administrator prompt.
    static let live: AppEnvironment = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return AppEnvironment(
            vpnPath: findVPN(home: home.path, configured: UserDefaults.standard.string(forKey: "vpnPath"),
                             isExecutable: FileManager.default.isExecutableFile(atPath:)),
            connectionDirectory: home.appendingPathComponent(".cache/Proton/VPN/connection").path,
            settingsDirectory: home.appendingPathComponent(".config/Proton/VPN").path,
            forwardedPortDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("Proton/VPN").path,
            defaults: .standard,
            version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0",
            fetch: { try await URLSession.shared.data(for: $0) },
            loginItem: MainAppLoginItem(),
            runAsAdministrator: { command in
                await withCheckedContinuation { continuation in
                    DispatchQueue.global().async {
                        var error: NSDictionary?
                        let script = "do shell script \"\(command)\" with administrator privileges"
                        let result = NSAppleScript(source: script)?.executeAndReturnError(&error)
                        continuation.resume(returning: (error == nil, result?.stringValue ?? (error?[NSAppleScript.errorMessage] as? String ?? "")))
                    }
                }
            },
            report: { CrashReports.capture($0) })
    }()
}

struct MainAppLoginItem: LoginItem {
    var enabled: Bool { SMAppService.mainApp.status == .enabled }
    func register() throws { try SMAppService.mainApp.register() }
    func unregister() throws { try SMAppService.mainApp.unregister() }
}
