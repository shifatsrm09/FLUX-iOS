import SwiftUI

extension Color {
    /// FLUX desktop brand accent (#5865F2).
    static let fluxAccent = Color(red: 88 / 255, green: 101 / 255, blue: 242 / 255)
}

extension String {
    /// Strips common video/media file extensions for cleaner card and player titles.
    var withoutMediaExtension: String {
        let exts: Set<String> = ["mkv", "mp4", "avi", "mov", "m4v", "webm", "ts", "flv", "wmv", "mpg", "mpeg", "m2ts", "iso"]
        let ns = self as NSString
        let ext = ns.pathExtension.lowercased()
        if !ext.isEmpty && exts.contains(ext) {
            return ns.deletingPathExtension
        }
        return self
    }
}

@main
struct FLUXApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    var body: some Scene {
        WindowGroup {
            HomeView()
                .preferredColorScheme(.dark)
                .tint(.fluxAccent)
                .accentColor(.fluxAccent)
                .onChange(of: scenePhase) { phase in
                    Playback.shared.applicationPhaseChanged(phase)
                }
        }
    }
}
