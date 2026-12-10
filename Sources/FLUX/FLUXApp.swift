import SwiftUI

@main
struct FLUXApp: App {
    var body: some Scene {
        WindowGroup {
            HomeView()
                .preferredColorScheme(.dark)
                .tint(.red)
        }
    }
}
