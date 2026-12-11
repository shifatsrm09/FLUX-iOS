import SwiftUI

extension Color {
    /// FLUX desktop brand accent (#5865F2).
    static let fluxAccent = Color(red: 88 / 255, green: 101 / 255, blue: 242 / 255)
}

@main
struct FLUXApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    var body: some Scene {
        WindowGroup {
            HomeView()
                .preferredColorScheme(.dark)
                .tint(.fluxAccent)
                .accentColor(.fluxAccent)
        }
    }
}
