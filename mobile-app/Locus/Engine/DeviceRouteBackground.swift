import BackgroundTasks
import UIKit

/// One finite request per tap on Start. Never used for a fixed pin or a held destination.
@available(iOS 26.0, *)
@MainActor
final class DeviceRouteBackground: RouteBackground {
    private var identifier: String?
    private var task: BGContinuedProcessingTask?
    private var timeout: Task<Void, Never>?
    private var event: (@MainActor (RouteBackgroundEvent) -> Void)?
    private var length = 0.0
    private var cleanup = UIBackgroundTaskIdentifier.invalid

    func begin(mode: TravelMode, length: Double,
               event: @escaping @MainActor (RouteBackgroundEvent) -> Void) {
        guard let bundle = Bundle.main.bundleIdentifier, UIApplication.shared.applicationState == .active else {
            event(.denied)
            return
        }
        // Some signing tools rewrite the bundle ID without updating the permitted task prefix.
        let allowed = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String]
        guard allowed?.contains(bundle + ".route.*") == true else {
            event(.denied)
            return
        }
        let id = bundle + ".route." + UUID().uuidString
        self.identifier = id
        self.length = length
        self.event = event

        // The plist declares the family. Register the actual unique ID once, before submitting it.
        guard BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main, launchHandler: { [weak self] job in
            MainActor.assumeIsolated {
                guard let self, self.identifier == job.identifier, self.task == nil,
                      let task = job as? BGContinuedProcessingTask else {
                    job.setTaskCompleted(success: false)
                    return
                }
                self.activate(task)
            }
        }) else {
            event(.denied)
            return
        }

        let title = "GeoPort · \(mode.title)模擬"
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(12)) } catch { return }
            self?.denyIfPending()
        }
        Task { [weak self] in
            do {
                try await Self.submit(id: id, title: title)
                // A very short route can finish while the request is being submitted.
                if self?.identifier != id { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: id) }
            } catch {
                self?.denyIfPending()
            }
        }
    }

    nonisolated private static func submit(id: String, title: String) async throws {
        let request = BGContinuedProcessingTaskRequest(identifier: id, title: title, subtitle: "兩點移動")
        // Do not start a delayed background job after the user has moved on.
        request.strategy = .fail
        if #available(iOS 27.0, *) {
            try await BGTaskScheduler.shared.submitTaskRequest(request)
        } else {
            try BGTaskScheduler.shared.submit(request)
        }
    }

    private func denyIfPending() {
        guard identifier != nil, task == nil else { return }
        event?(.denied)
    }

    private func activate(_ job: BGContinuedProcessingTask) {
        timeout?.cancel()
        task = job
        job.expirationHandler = { [weak self] in
            Task { @MainActor in self?.expire() }
        }
        // Report distance only. The system UI must not display the user's place names or coordinates.
        job.progress.totalUnitCount = max(1, Int64(ceil(length * 100)))
        event?(.granted)
    }

    func update(distance: Double) {
        guard let progress = task?.progress else { return }
        progress.completedUnitCount = distance >= length ? progress.totalUnitCount : Int64(distance * 100)
    }

    private func expire() {
        guard let job = task else { return }
        // This short assertion only covers the pending device clear, never more route steps.
        cleanup = UIApplication.shared.beginBackgroundTask(withName: "GeoPort.clear") { [weak self] in
            self?.endCleanup()
        }
        task = nil
        identifier = nil
        job.expirationHandler = nil
        event?(.expired)
        job.setTaskCompleted(success: false)
    }

    func finish(success: Bool) {
        timeout?.cancel()
        event = nil
        if let job = task {
            job.expirationHandler = nil
            job.setTaskCompleted(success: success)
        } else if let identifier {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
        }
        task = nil
        identifier = nil
        endCleanup()
    }

    private func endCleanup() {
        guard cleanup != .invalid else { return }
        UIApplication.shared.endBackgroundTask(cleanup)
        cleanup = .invalid
    }
}
