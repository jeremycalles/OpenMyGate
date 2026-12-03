import Foundation
import CoreMotion

/// Uses the motion coprocessor's activity history to tell whether the user
/// was in a car just before arriving. Querying history works in the background,
/// so no continuous motion updates are needed.
enum DrivingDetector {
    /// How far back a car trip still counts as "arriving by car".
    static let recentWindow: TimeInterval = 10 * 60

    static var isAvailable: Bool { CMMotionActivityManager.isActivityAvailable() }

    static var authorizationStatus: CMAuthorizationStatus { CMMotionActivityManager.authorizationStatus() }

    static func wasRecentlyDriving(within window: TimeInterval = recentWindow) async -> Bool {
        guard isAvailable else { return false }
        let now = Date()
        let windowStart = now.addingTimeInterval(-window)
        // Look further back than the window: a long drive may have a single
        // "automotive" entry that started well before it.
        let activities = await history(from: now.addingTimeInterval(-2 * 3600), to: now)
            .sorted { $0.startDate < $1.startDate }

        for (index, activity) in activities.enumerated()
        where activity.automotive && activity.confidence != .low {
            let end = index + 1 < activities.count ? activities[index + 1].startDate : now
            if end >= windowStart { return true }
        }
        return false
    }

    /// Triggers the Motion & Fitness permission prompt (a history query is enough).
    @discardableResult
    static func requestAuthorization() async -> Bool {
        guard isAvailable else { return false }
        let now = Date()
        _ = await history(from: now.addingTimeInterval(-60), to: now)
        return authorizationStatus == .authorized
    }

    private static func history(from start: Date, to end: Date) async -> [CMMotionActivity] {
        let manager = CMMotionActivityManager()
        return await withCheckedContinuation { continuation in
            manager.queryActivityStarting(from: start, to: end, to: .main) { activities, _ in
                withExtendedLifetime(manager) {}
                continuation.resume(returning: activities ?? [])
            }
        }
    }
}
