import SwiftUI

@main
struct OpenMyGateApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    @StateObject private var store = AlertStore.shared
    @StateObject private var monitor = ArrivalMonitor.shared
    @StateObject private var notifications = NotificationService.shared
    @StateObject private var router = ActionRouter.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(monitor)
                .environmentObject(notifications)
                .environmentObject(router)
        }
    }
}
