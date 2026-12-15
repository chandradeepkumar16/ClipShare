import AppKit
import SwiftUI
import ServiceManagement

final class ClipShareAppDelegate: NSObject, NSApplicationDelegate {
    weak var vm: ClipShareMacViewModel?
    private var backgroundActivity: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if #available(macOS 13.0, *), SMAppService.mainApp.status == .enabled {
            try? SMAppService.mainApp.unregister()
        }
        backgroundActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep],
            reason: "NearBind LAN sync, dynamic notch & background media monitor"
        )
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !(vm?.keepRunningInMenuBar ?? true) && !(vm?.isNotchMode ?? false)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MacNotchWindowController.shared.restoreDashboard()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        MacNotchWindowController.shared.hidePanel()
        vm?.stopAllServices()
        if let backgroundActivity {
            ProcessInfo.processInfo.endActivity(backgroundActivity)
            self.backgroundActivity = nil
        }
    }
}

@main
struct ClipShareMacApp: App {
    @NSApplicationDelegateAdaptor(ClipShareAppDelegate.self) private var appDelegate
    @StateObject private var vm = ClipShareMacViewModel()
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some Scene {
        WindowGroup("NearBind", id: "main") {
            MainDashboardView(vm: vm)
                .frame(minWidth: 820, minHeight: 620)
                .onAppear {
                    appDelegate.vm = vm
                    MacNotchWindowController.shared.attach(
                        viewModel: vm,
                        openMainWindow: { openWindow(id: "main") },
                        openSettings: { openSettings() }
                    )
                }
        }
        .defaultSize(width: 940, height: 700)
        .commands {
            CommandGroup(after: .newItem) {
                Button(vm.isNotchMode ? "Exit Notch Mode" : "Enter Notch Mode") {
                    if vm.isNotchMode {
                        vm.restoreFromNotchMode()
                    } else {
                        vm.enterNotchMode()
                    }
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])

                Button("Scan Wi-Fi Devices") {
                    vm.discoveryManager.triggerImmediateScan()
                }
                .keyboardShortcut("r", modifiers: .command)

                Button("Open Downloads Folder") {
                    vm.openDownloadFolderInFinder()
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])
            }
        }

        MenuBarExtra("NearBind", image: "NearBindMenuIcon") {
            MenuBarPopoverView(vm: vm) {
                MacNotchWindowController.shared.restoreDashboard()
            }
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(vm: vm)
        }
    }
}
