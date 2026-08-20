import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        // toView is intentionally a menu-bar utility. Library and settings
        // windows are opened on demand, without adding a persistent Dock icon.
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

@main
struct ToViewApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store: ReadingListStore
    @StateObject private var safariExtensionService: SafariExtensionService
    @StateObject private var chromeIntegrationService: ChromeIntegrationService
    @StateObject private var updateService: GitHubUpdateService
    private let bridgeServer: LocalBridgeServer?

    init() {
        let store = ReadingListStore.live()
        _store = StateObject(wrappedValue: store)
        _safariExtensionService = StateObject(wrappedValue: SafariExtensionService())
        _chromeIntegrationService = StateObject(wrappedValue: ChromeIntegrationService())
        _updateService = StateObject(wrappedValue: GitHubUpdateService())

        Task { @MainActor [weak store] in
            await store?.reload()
        }

        let bridgeServer = LocalBridgeServer { [weak store] request in
            guard let store else {
                return .failure("toView 主程序尚未就绪")
            }
            return try await store.handleBridgeRequest(request)
        }

        do {
            try bridgeServer.start()
            self.bridgeServer = bridgeServer
        } catch {
            store.reportBridgeStartupError(error)
            self.bridgeServer = nil
        }
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarPanelView(
                safariExtensionService: safariExtensionService,
                chromeIntegrationService: chromeIntegrationService
            )
                .environmentObject(store)
        } label: {
            Label {
                Text("toView \(store.pendingCount)")
            } icon: {
                Image(systemName: store.pendingCount == 0 ? "tray" : "tray.full")
            }
            .accessibilityLabel("toView，\(store.pendingCount) 个待看网页")
        }
        .menuBarExtraStyle(.window)

        Window("toView 资料库", id: "library") {
            LibraryView()
                .environmentObject(store)
        }
        .defaultSize(width: 980, height: 640)
        .windowResizability(.contentMinSize)

        Settings {
            SettingsView(
                safariExtensionService: safariExtensionService,
                chromeIntegrationService: chromeIntegrationService,
                updateService: updateService
            )
                .environmentObject(store)
        }
    }
}
