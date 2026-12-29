import CoreLocation
import Foundation
import MapKit

@MainActor
private final class TestRouteBackground: RouteBackground {
    private(set) var event: (@MainActor (RouteBackgroundEvent) -> Void)?
    private(set) var distance: [Double] = []
    private(set) var finished: [Bool] = []

    func begin(mode: TravelMode, length: Double, event: @escaping @MainActor (RouteBackgroundEvent) -> Void) {
        precondition(length > 0 && self.event == nil)
        self.event = event
    }
    func update(distance: Double) { self.distance.append(distance) }
    func finish(success: Bool) { finished.append(success) }
}

@main
struct RouteChecks {
    @MainActor
    static func main() async throws {
        let start = SavedPlace.parse("25.033， 121.5654")!
        let end = SavedPlace.parse("25.034, 121.5654")!
        let a = start.coordinate, b = end.coordinate
        let c = CLLocationCoordinate2D(latitude: 25.034, longitude: 121.568)
        let route = RoutePlan([a, a, b, b, c])!
        precondition(route.points.count == 3 && route.length > 350)
        precondition(RoutePlan([a,a]) == nil && RoutePlan([a, .init(latitude: 95, longitude: 0)]) == nil)
        precondition(SavedPlace.parse("nan,0") == nil && SavedPlace.parse("0,181") == nil)
        precondition(route.position(at: -1).latitude == a.latitude)
        precondition(route.position(at: route.length + 1).longitude == c.longitude)
        let leg = RoutePlan([a,b])!
        precondition(abs(route.position(at: leg.length / 2).latitude - 25.0335) < 0.000001)
        precondition(abs(route.position(at: leg.length).longitude - b.longitude) < 0.000001)
        let crossing = RoutePlan([.init(latitude: 0, longitude: 179.9), .init(latitude: 0, longitude: -179.9)])!
        precondition(abs(crossing.position(at: crossing.length/2).longitude) > 179.99)
        precondition(TravelMode.cycle.mkTransportType == .cycling && TravelMode.walk.mkTransportType == .walking)
        precondition(abs(TravelMode.cycle.baseSpeed / TravelMode.walk.baseSpeed - 3) < 1e-9)
        precondition(TunnelConfig.isPrivateAddress("10.7.0.1"))
        for value in ["192.168.0.256", "8.8.8.8", "localhost", "172.32.1.1", "10.07.0.1", "10.0.0.1:80"] {
            precondition(!TunnelConfig.isPrivateAddress(value))
        }
        let suite = "GeoPort.tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let storage = PlaceStorage(directory: directory, defaults: defaults)
        defaults.set(try JSONEncoder().encode([start, start]), forKey: "locus.favorites")
        let session = SpoofSession(storage: storage)
        precondition(session.favorites == [start] && defaults.data(forKey: "locus.favorites") == nil)
        session.addFavorite(name: "宿舍", coordinate: a)
        session.addFavorite(name: "電資院", coordinate: b)
        session.renameFavorite(start, to: "一舍")
        let reopened = SpoofSession(storage: storage)
        precondition(reopened.favorites.map(\.name) == ["電資院", "一舍"])
        reopened.removeFavorite(start)
        let saved = try storage.read(.favorites)
        precondition(saved.count == 1 && saved[0].name == "電資院")
        for index in 0..<22 {
            session.pushNamedRecent(name: "位置", coordinate: .init(latitude: 25, longitude: Double(index)))
        }
        precondition(session.recents.count == 20)
        session.clearRecents()
        precondition(session.recents.isEmpty)

        // Use a fake destination, never a real phone. Test cancellation during a native write.
        var events: [String] = []
        let slow = LocationOutput(send: { _ in
            await Task.detached { try? await Task.sleep(for: .milliseconds(80)) }.value
            events.append("fix")
        }, clear: { events.append("clear") })
        session.start(at: start, plan: leg, end: end, output: slow)
        try await Task.sleep(for: .milliseconds(25))
        session.stop()
        try await Task.sleep(for: .milliseconds(160))
        precondition(events == ["fix", "clear"] && session.simulated == nil && session.status == .idle)
        let shortEnd = SavedPlace.parse("25.033001,121.5654")!
        let short = RoutePlan([a, shortEnd.coordinate])!
        session.start(at: start, plan: short, end: shortEnd, output: nil)
        try await Task.sleep(for: .milliseconds(300))
        precondition(session.arrived && session.simulated?.latitude == shortEnd.latitude)
        precondition(session.travelled == short.length)
        session.stop()
        try await Task.sleep(for: .milliseconds(40))
        precondition(!session.arrived && session.simulated == nil)

        enum Failure: Error { case tunnel }
        var count = 0
        var attempts = 0
        let broken = LocationOutput(send: { _ in
            count += 1
            if count > 1 { throw Failure.tunnel }
        }, clear: {
            attempts += 1
            if attempts == 1 { throw Failure.tunnel }
        })
        session.start(at: start, plan: short, end: shortEnd, output: broken)
        try await Task.sleep(for: .milliseconds(300))
        precondition(session.status.isDropped && !session.arrived && count == 2)
        session.stop()
        try await Task.sleep(for: .milliseconds(40))
        precondition(session.status.isDropped)
        session.stop()
        try await Task.sleep(for: .milliseconds(40))
        precondition(session.status == .idle && attempts == 2)
        print("PASS • distance, coordinates, travel modes, tunnel restrictions, storage, arrival, cancellation, retry")

        // Exercise the real playback loop with controlled grants and a local output.
        var fixes: [Double] = []
        var clears = 0
        let recorder = LocationOutput(send: { fixes.append($0.latitude) }, clear: { clears += 1 })
        let granted = TestRouteBackground()
        session.start(at: start, plan: short, end: shortEnd, output: recorder, background: granted)
        precondition(session.backgroundStatus == .requesting)
        granted.event?(.granted)
        session.setBackground(true)
        try await Task.sleep(for: .milliseconds(320))
        precondition(session.arrived && session.backgroundStatus == .foregroundOnly)
        precondition(granted.finished == [true] && granted.distance.last == short.length)
        precondition(fixes.first == start.latitude && fixes.last == shortEnd.latitude)
        session.setBackground(false)
        session.stop()
        try await Task.sleep(for: .milliseconds(60))
        precondition(clears == 1 && granted.finished == [true])

        let denied = TestRouteBackground()
        session.start(at: start, plan: short, end: shortEnd, output: recorder, background: denied)
        denied.event?(.denied)
        precondition(session.backgroundStatus == .unavailable && denied.finished == [false])
        session.setBackground(true)
        try await Task.sleep(for: .milliseconds(240))
        precondition(!session.arrived && session.travelled == 0)
        session.setBackground(false)
        try await Task.sleep(for: .milliseconds(340))
        precondition(session.arrived)
        session.stop()
        try await Task.sleep(for: .milliseconds(60))

        let cancelled = TestRouteBackground()
        session.start(at: start, plan: leg, end: end, output: recorder, background: cancelled)
        cancelled.event?(.granted)
        session.setBackground(true)
        try await Task.sleep(for: .milliseconds(1300))
        precondition(session.travelled > 0 && session.travelled < leg.length)
        precondition(cancelled.distance.last == session.travelled)
        cancelled.event?(.expired)
        try await Task.sleep(for: .milliseconds(100))
        precondition(session.status == .idle && cancelled.finished == [false] && clears == 3)
        session.setBackground(false)

        let pending = TestRouteBackground()
        session.start(at: start, plan: leg, end: end, output: recorder, background: pending)
        session.stop()
        try await Task.sleep(for: .milliseconds(100))
        precondition(pending.finished == [false])
        let pin = TestRouteBackground()
        session.start(at: start, plan: nil, end: nil, output: recorder, background: pin)
        pending.event?(.granted)
        cancelled.event?(.expired)
        try await Task.sleep(for: .milliseconds(60))
        precondition(session.status == .active && pin.event == nil && session.backgroundStatus == .foregroundOnly)
        session.stop()
        try await Task.sleep(for: .milliseconds(60))

        let preview = TestRouteBackground()
        session.start(at: start, plan: short, end: shortEnd, output: nil, background: preview)
        session.setBackground(true)
        try await Task.sleep(for: .milliseconds(250))
        precondition(preview.event == nil && !session.arrived && session.travelled == 0)
        session.setBackground(false)
        session.stop()
        try await Task.sleep(for: .milliseconds(60))
        print("PASS • background progress, arrival, refusal, resume, expiration, late callbacks, fixed pin and preview")
    }
}
