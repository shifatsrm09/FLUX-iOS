import SwiftUI
import UIKit

extension Color {
    /// FLUX desktop brand accent (#5865F2).
    static let fluxAccent = Color(red: 88 / 255, green: 101 / 255, blue: 242 / 255)
}

extension String {
    /// Strips common video/media file extensions for cleaner card and player titles.
    var withoutMediaExtension: String {
        let ns = self as NSString
        let ext = ns.pathExtension.lowercased()
        if !ext.isEmpty && Catalog.titleExtensions.contains(ext) {
            return ns.deletingPathExtension
        }
        return self
    }
}

@main
@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    static var orientationLock: UIInterfaceOrientationMask = .portrait

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        guard let cover = window?.rootViewController?.presentedViewController,
              !cover.isBeingDismissed else { return .portrait }
        return Self.orientationLock
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        OfflineLibrary.shared.handleBackgroundEvents(completion: completionHandler)
    }
}

// UIKit consults the presenting controller during full-screen dismissal.
// Its supported orientations must stay independent of the player's lock.
private final class PortraitHost<Content: View>: UIHostingController<Content> {
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .portrait }
    override var preferredInterfaceOrientationForPresentation: UIInterfaceOrientation { .portrait }
}

@objc(FluxSceneDelegate)
@MainActor
final class FluxSceneDelegate: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = PortraitHost(rootView: HomeView()
            .preferredColorScheme(.dark)
            .tint(.fluxAccent)
            .accentColor(.fluxAccent))
        self.window = window
        window.makeKeyAndVisible()
    }

    func sceneDidBecomeActive(_ scene: UIScene) { Playback.shared.applicationPhaseChanged(.active) }
    func sceneWillResignActive(_ scene: UIScene) { Playback.shared.applicationPhaseChanged(.inactive) }
    func sceneDidEnterBackground(_ scene: UIScene) { Playback.shared.applicationPhaseChanged(.background) }
}
