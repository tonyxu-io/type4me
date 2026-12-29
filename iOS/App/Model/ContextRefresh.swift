import BackgroundTasks
import Foundation

/// Lets iOS wake the app to update the context file and sync through iCloud
/// while it isn't running.
/// iOS decides when, and never does after the user swipes the app away or
/// turns off Background App Refresh; the keyboard still checks by itself.
enum ContextRefresh {
    /// Also in Info.plist, under BGTaskSchedulerPermittedIdentifiers.
    static let identifier = (Bundle.main.bundleIdentifier ?? "") + ".context-refresh"

    /// Replaces the request made before, if there is one.
    static func schedule() {
        guard ContextSync.shared.snapshot != nil || CloudSync.isWanted else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
            return
        }
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: ContextSync.interval)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            SharedLog.add(L("没能安排后台更新：\(error)", "Couldn't schedule the background update: \(error)"))
        }
    }

    static func run() async {
        // Each request wakes the app only once.
        schedule()
        await ContextSync.shared.refreshIfDue()
        await CloudSync.shared.sync()
    }
}
