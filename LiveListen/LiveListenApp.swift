import SwiftUI

@main
struct LiveListenApp: App {
    @StateObject private var listener = LiveListener()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(listener)
        }
    }
}
