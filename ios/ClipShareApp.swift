import SwiftUI

@main
struct ClipShareApp: App {
    @StateObject private var vm = ClipShareViewModel()

    var body: some Scene {
        WindowGroup {
            MainView(vm: vm)
        }
    }
}
