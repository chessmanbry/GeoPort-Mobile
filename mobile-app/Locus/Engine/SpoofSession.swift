import CoreLocation
import Foundation
import Combine

enum SpoofStatus: Equatable {
    case idle
    case connecting
    case active
    case reconnecting
    case dropped(String)

    var label: String {
        switch self {
        case .idle: return "尚未模擬定位"
        case .connecting: return "正在連接…"
        case .active: return "正在模擬定位"
        case .reconnecting: return "重新連接中…"
        case .dropped: return "連線中斷"
        }
    }

    var isDropped: Bool {
        if case .dropped = self { return true }
        return false
    }
}

/// A nil destination is a map-only rehearsal. Device builds supply both operations.
struct LocationOutput {
    let send: (CLLocationCoordinate2D) async throws -> Void
    let clear: () async throws -> Void
}

enum RouteBackgroundStatus: Equatable {
    case foregroundOnly, requesting, active, unavailable
}

enum RouteBackgroundEvent {
    case granted, denied, expired
}

/// A single user-started route. The preview target has no system scheduler.
@MainActor
protocol RouteBackground: AnyObject {
    func begin(mode: TravelMode, length: Double, event: @escaping @MainActor (RouteBackgroundEvent) -> Void)
    func update(distance: Double)
    func finish(success: Bool)
}

@MainActor
final class SpoofSession: ObservableObject {
    @Published private(set) var status: SpoofStatus = .idle
    @Published private(set) var simulated: CLLocationCoordinate2D?
    @Published private(set) var travelled = 0.0
    @Published private(set) var arrived = false
    @Published private(set) var isBusy = false
    @Published var travelMode: TravelMode = .walk
    @Published var lastError: String?
    @Published private(set) var favorites: [SavedPlace] = []
    @Published private(set) var recents: [SavedPlace] = []
    private var unavailable: Set<PlaceStorage.List> = []
    private let storage: PlaceStorage
    private var playback: Task<Void, Never>?
    private var destination: LocationOutput?
    @Published private(set) var backgroundStatus: RouteBackgroundStatus = .foregroundOnly
    private var backgroundRoute: RouteBackground?
    private var inBackground = false
    private var suspended: Bool { inBackground && backgroundStatus != .active }
    private var resumed = false

    init(storage: PlaceStorage = PlaceStorage()) {
        self.storage = storage
        do { favorites = try storage.read(.favorites) }
        catch {
            unavailable.insert(.favorites)
            lastError = "無法讀取常用地點。請解鎖後重新開啟。"
        }
        do { recents = try storage.read(.recents) }
        catch {
            unavailable.insert(.recents)
            lastError = "無法讀取最近使用的地點。"
        }
    }

    var isSpoofing: Bool { status != .idle }

    func setBackground(_ value: Bool) {
        if suspended && !value { resumed = true }
        inBackground = value
    }

    private func requestBackground(_ route: RouteBackground, length: Double) {
        backgroundRoute = route
        backgroundStatus = .requesting
        route.begin(mode: travelMode, length: length) { [weak self, weak route] event in
            guard let self, let route, self.backgroundRoute === route, !self.isBusy else { return }
            switch event {
            case .granted:
                guard self.backgroundStatus == .requesting else { return }
                if self.suspended { self.resumed = true }
                self.backgroundStatus = .active
                route.update(distance: self.travelled)
            case .denied:
                guard self.backgroundStatus == .requesting else { return }
                self.finishBackground(success: false)
                self.backgroundStatus = .unavailable
            case .expired:
                // The OS also sends expiration when the user cancels in the Live Activity.
                self.lastError = "背景移動已取消或被 iOS 中止，正在清除模擬定位。"
                self.stop()
            }
        }
    }

    private func finishBackground(success: Bool) {
        let route = backgroundRoute
        backgroundRoute = nil
        backgroundStatus = .foregroundOnly
        route?.finish(success: success)
    }

    func start(at start: SavedPlace, plan: RoutePlan?, end: SavedPlace?, output: LocationOutput?,
               background: RouteBackground? = nil) {
        guard !isSpoofing, !isBusy, CLLocationCoordinate2DIsValid(start.coordinate) else { return }
        #if !ROUTES_ONLY
        guard output != nil else { lastError = "請先在設定匯入配對檔。"; return }
        #endif
        resumed = false
        destination = output
        status = .connecting
        travelled = 0
        arrived = false
        lastError = nil
        let speed = travelMode.baseSpeed
        playback = Task { [weak self] in
            guard let self else { return }
            do {
                try await send(start.coordinate)
                pushNamedRecent(name: start.label, coordinate: start.coordinate)
                if let plan {
                    let clock = ContinuousClock()
                    var last = clock.now
                    while travelled < plan.length {
                        try await Task.sleep(for: .seconds(min(1, (plan.length - travelled) / speed)))
                        try Task.checkCancellation()
                        let now = clock.now
                        let elapsed = (now - last).components
                        last = now
                        if suspended || resumed { resumed = false; continue }
                        // A suspended app must not jump minutes ahead on its next fix.
                        let seconds = min(2, Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18)
                        let distance = min(plan.length, travelled + speed * seconds)
                        try await send(plan.position(at: distance))
                        travelled = distance
                        if backgroundStatus == .active { backgroundRoute?.update(distance: distance) }
                    }
                    arrived = true
                    if let end { pushNamedRecent(name: end.label, coordinate: end.coordinate) }
                    finishBackground(success: true)
                }
                // The finite background job ends at arrival. Only refresh a held fix in the foreground.
                while output != nil {
                    try await Task.sleep(for: .seconds(8))
                    if !inBackground, !isBusy, let current = simulated { try await send(current) }
                }
            } catch {
                guard !Task.isCancelled else { return }
                finishBackground(success: false)
                lastError = error.localizedDescription
                status = simulated == nil ? .idle : .dropped("連線中斷，請重試停止")
            }
        }
        if let plan, let background, output != nil, !inBackground {
            requestBackground(background, length: plan.length)
        }
    }

    private func send(_ coordinate: CLLocationCoordinate2D) async throws {
        try Task.checkCancellation()
        try await destination?.send(coordinate)
        try Task.checkCancellation()
        simulated = coordinate
        status = .active
    }

    func updatePoint(_ place: SavedPlace) {
        guard status == .active, !isBusy, CLLocationCoordinate2DIsValid(place.coordinate) else { return }
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                try await send(place.coordinate)
                pushNamedRecent(name: place.label, coordinate: place.coordinate)
            } catch {
                playback?.cancel()
                status = .dropped("連線中斷，請重試停止")
                lastError = error.localizedDescription
            }
        }
    }

    func stop() {
        guard isSpoofing, !isBusy else { return }
        #if !ROUTES_ONLY
        stopJoystick()
        #endif
        isBusy = true
        let pending = playback
        playback = nil
        pending?.cancel()
        Task {
            // Wait for an in-flight native call before clearing. No late fix after Stop.
            await pending?.value
            defer {
                finishBackground(success: false)
                isBusy = false
            }
            do {
                try await destination?.clear()
                destination = nil
                simulated = nil
                travelled = 0
                arrived = false
                status = .idle
            } catch {
                lastError = error.localizedDescription
                status = .dropped("尚未清除，請重試停止")
            }
        }
    }

    private func save(_ places: [SavedPlace], to list: PlaceStorage.List) {
        guard !unavailable.contains(list) else {
            lastError = "原有資料無法讀取，已保留原檔。請解鎖後重新開啟。"
            return
        }
        do {
            try storage.write(places, to: list)
            switch list {
            case .favorites: favorites = places
            case .recents: recents = places
            }
        } catch {
            lastError = "未能儲存地點。請解鎖手機並檢查可用空間。"
        }
    }

    func clearRecents() { save([], to: .recents) }

    func addFavorite(name: String, coordinate: CLLocationCoordinate2D) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let place = SavedPlace(
            name: trimmed.isEmpty ? Self.coordinateLabel(coordinate) : trimmed,
            latitude: coordinate.latitude,
            longitude: coordinate.longitude
        )
        // Don't let a generic star overwrite a named favorite for the same spot.
        if let existing = favorites.first(where: { $0.id == place.id }),
           Self.isGenericFavoriteName(place.name),
           !Self.isGenericFavoriteName(existing.name) {
            return
        }
        save([place] + favorites.filter { $0.id != place.id }, to: .favorites)
    }

    func renameFavorite(_ place: SavedPlace, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = favorites.firstIndex(where: { $0.id == place.id }) else { return }
        var updated = favorites
        updated[index].name = trimmed
        save(updated, to: .favorites)
    }

    func removeFavorite(_ place: SavedPlace) {
        save(favorites.filter { $0.id != place.id }, to: .favorites)
    }

    func removeRecent(_ place: SavedPlace) {
        save(recents.filter { $0.id != place.id }, to: .recents)
    }

    /// Best display name for starring the current pin (search title, matching recent, etc.).
    func suggestedFavoriteName(for coordinate: CLLocationCoordinate2D, fallback: String? = nil) -> String {
        if let fallback, !fallback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return fallback.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let favorite = favorites.first(where: { $0.id == SavedPlace(name: "", latitude: coordinate.latitude, longitude: coordinate.longitude).id }),
           !Self.isGenericFavoriteName(favorite.name) {
            return favorite.name
        }
        if let recent = recents.first(where: {
            abs($0.latitude - coordinate.latitude) < 0.00015 && abs($0.longitude - coordinate.longitude) < 0.00015
        }), !Self.isGenericFavoriteName(recent.name) {
            return recent.name
        }
        return Self.coordinateLabel(coordinate)
    }

    private static func coordinateLabel(_ coordinate: CLLocationCoordinate2D) -> String {
        String(format: "%.5f, %.5f", coordinate.latitude, coordinate.longitude)
    }

    private static func isGenericFavoriteName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "Favorite" { return true }
        // Coordinate-looking labels from older teleports.
        let parts = trimmed.split(separator: ",")
        if parts.count == 2,
           Double(parts[0].trimmingCharacters(in: .whitespaces)) != nil,
           Double(parts[1].trimmingCharacters(in: .whitespaces)) != nil {
            return true
        }
        return false
    }

    func pushNamedRecent(name: String, coordinate: CLLocationCoordinate2D) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let place = SavedPlace(
            name: trimmed.isEmpty ? Self.coordinateLabel(coordinate) : trimmed,
            latitude: coordinate.latitude,
            longitude: coordinate.longitude
        )
        let updated = [place] + recents.filter { $0.id != place.id }
        save(Array(updated.prefix(20)), to: .recents)
    }

    #if !ROUTES_ONLY
    // Compatibility for the original map and joystick.
    @Published var pin: CLLocationCoordinate2D?
    @Published var mapStyleIndex = 0
    @Published var joystickActive = false
    private var joystickTimer: Timer?
    private var joystickVector: CGVector = .zero

    func followRoute(_ coordinates: [CLLocationCoordinate2D], pairing: PairingStore) {
        guard let plan = RoutePlan(coordinates), let first = coordinates.first else { return }
        start(at: SavedPlace(name: "", latitude: first.latitude, longitude: first.longitude),
              plan: plan, end: nil, output: pairing.output)
    }

    func teleport(to coordinate: CLLocationCoordinate2D, pairing: PairingStore) {
        start(at: SavedPlace(name: "", latitude: coordinate.latitude, longitude: coordinate.longitude),
              plan: nil, end: nil, output: pairing.output)
    }

    func stop(pairing: PairingStore) { stop() }

    func startJoystick(pairing: PairingStore) {
        guard pairing.hasPairingFile else {
            lastError = "請先匯入配對檔。"
            return
        }
        let start = simulated ?? pin
        guard let start else {
            lastError = "請先選擇位置。"
            return
        }
        if simulated == nil {
            teleport(to: start, pairing: pairing)
        }
        joystickActive = true
        joystickTimer?.invalidate()
        joystickTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tickJoystick(pairing: pairing)
            }
        }
    }

    func updateJoystick(vector: CGVector) {
        joystickVector = vector
    }

    func stopJoystick() {
        joystickActive = false
        joystickVector = .zero
        joystickTimer?.invalidate()
        joystickTimer = nil
    }

    private func tickJoystick(pairing: PairingStore) {
        guard joystickActive, let current = simulated else { return }
        let magnitude = hypot(joystickVector.dx, joystickVector.dy)
        guard magnitude > 0.08 else { return }
        let nx = joystickVector.dx / magnitude
        let ny = -joystickVector.dy / magnitude
        let speed = travelMode.baseSpeed * min(1.0, magnitude) * Double.random(in: 0.9...1.1)
        let dt = 0.25
        let meters = speed * dt
        let next = offset(coordinate: current, eastMeters: nx * meters, northMeters: ny * meters)
        guard !isBusy else { return }
        isBusy = true
        Task {
            defer { isBusy = false }
            do { try await send(next) } catch { lastError = error.localizedDescription }
        }
    }

    private func offset(coordinate: CLLocationCoordinate2D, eastMeters: Double, northMeters: Double) -> CLLocationCoordinate2D {
        let earth = 6378137.0
        let dLat = northMeters / earth * (180 / .pi)
        let dLon = eastMeters / (earth * cos(coordinate.latitude * .pi / 180)) * (180 / .pi)
        return CLLocationCoordinate2D(latitude: coordinate.latitude + dLat, longitude: coordinate.longitude + dLon)
    }
    #endif
}
