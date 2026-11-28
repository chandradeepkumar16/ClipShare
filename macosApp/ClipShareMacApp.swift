import AppKit
import SwiftUI

final class ClipShareAppDelegate: NSObject, NSApplicationDelegate {
    weak var vm: ClipShareMacViewModel?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !(vm?.keepRunningInMenuBar ?? true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            NSApp.windows.first?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        vm?.stopAllServices()
    }
}

@main
struct ClipShareMacApp: App {
    @NSApplicationDelegateAdaptor(ClipShareAppDelegate.self) private var appDelegate
    @StateObject private var vm = ClipShareMacViewModel()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        WindowGroup("ClipShare", id: "main") {
            MainDashboardView(vm: vm)
                .frame(minWidth: 820, minHeight: 620)
                .onAppear {
                    appDelegate.vm = vm
                }
        }
        .defaultSize(width: 940, height: 700)
        .commands {
            CommandGroup(after: .newItem) {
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

        MenuBarExtra("ClipShare", systemImage: "paperplane.circle.fill") {
            MenuBarPopoverView(vm: vm) {
                NSApp.activate(ignoringOtherApps: true)
                if let win = NSApp.windows.first(where: { $0.identifier?.rawValue.contains("main") == true || $0.title == "ClipShare" }) {
                    win.makeKeyAndOrderFront(nil)
                } else {
                    openWindow(id: "main")
                }
            }
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(vm: vm)
        }
    }
}
