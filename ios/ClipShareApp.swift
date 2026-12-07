import SwiftUI

@main
struct ClipShareApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var vm = ClipShareViewModel()

    var body: some Scene {
        WindowGroup {
            MainView(vm: vm)
        }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .active: vm.startServices()
            case .background: vm.stopServices()
            case .inactive: break
            @unknown default: break
            }
        }
    }
}
