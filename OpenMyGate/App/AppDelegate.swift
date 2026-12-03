import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // The notification delegate must be set before launch finishes so a tap
        // that launched the app is delivered.
        NotificationService.shared.configure()
        // Reopen the region monitor on every launch, including background relaunches
        // that iOS performs to deliver an arrival event.
        ArrivalMonitor.shared.start()
        return true
    }

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        .portrait
    }
}
