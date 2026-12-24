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
    static private(set) var orientationLock: UIInterfaceOrientationMask = .portrait

    // UIKit can query the root host before SwiftUI attaches its full-screen cover.
    // Keep the application and host masks in sync throughout presentation.
    static func setOrientation(_ mask: UIInterfaceOrientationMask, in window: UIWindow? = nil,
                               request: UIInterfaceOrientationMask? = nil) {
        orientationLock = mask
        let activeWindow = window ?? UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?.keyWindow
        var controller = activeWindow?.rootViewController
        while let current = controller {
            current.setNeedsUpdateOfSupportedInterfaceOrientations()
            controller = current.presentedViewController
        }
        if let request, let scene = activeWindow?.windowScene {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: request)) { error in
                NSLog("FLUX rotation request failed: %@", error.localizedDescription)
            }
        }
    }

    static func restorePortrait() {
        setOrientation(.portrait, request: .portrait)
    }

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.orientationLock
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        OfflineLibrary.shared.handleBackgroundEvents(completion: completionHandler)
    }
}

private final class FluxHost<Content: View>: UIHostingController<Content> {
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { AppDelegate.orientationLock }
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
        window.rootViewController = FluxHost(rootView: HomeView()
            .preferredColorScheme(.dark)
            .tint(.fluxAccent)
            .accentColor(.fluxAccent))
        self.window = window
        window.makeKeyAndVisible()
        if let url = connectionOptions.urlContexts.first?.url { DeviceSync.shared.open(url) }
    }

    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        if let url = contexts.first?.url { DeviceSync.shared.open(url) }
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        Playback.shared.applicationPhaseChanged(.active)
        DeviceSync.shared.setActive(true)
    }
    func sceneWillResignActive(_ scene: UIScene) { Playback.shared.applicationPhaseChanged(.inactive) }
    func sceneDidEnterBackground(_ scene: UIScene) {
        Playback.shared.applicationPhaseChanged(.background)
        DeviceSync.shared.setActive(false)
    }
}
