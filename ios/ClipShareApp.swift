import SwiftUI

@main
struct ClipShareApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var vm = ClipShareViewModel()

    var body: some Scene {
        WindowGroup {
            MainView(vm: vm)
                .onOpenURL { url in
                    vm.handleDeepLink(url)
                }
        }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .active: vm.handleAppDidBecomeActive()
            case .background: vm.handleAppDidEnterBackground()
            case .inactive: break
            @unknown default: break
            }
        }
    }
}
