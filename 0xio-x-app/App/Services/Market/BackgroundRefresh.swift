import BackgroundTasks
import Foundation
import XKit

enum BackgroundRefresh {
    nonisolated static var id: String { SignalRefresh.id(bundle: Bundle.main.bundleIdentifier ?? "") }

    nonisolated static func schedule() {
        let r = BGAppRefreshTaskRequest(identifier: id)
        r.earliestBeginDate = SignalRefresh.next(after: Date())
        try? BGTaskScheduler.shared.submit(r)
    }
}
