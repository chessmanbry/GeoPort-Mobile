import SwiftUI
import MapKit
#if !ROUTES_ONLY
import NetworkExtension
#endif

private struct RouteRequest: Equatable {
    let start: SavedPlace
    let end: SavedPlace
    let mode: TravelMode
    let direct: Bool
    let attempt: Int
}

private enum Endpoint: String, Identifiable {
    case origin = "起點", destination = "終點"
    var id: String { rawValue }
}

struct RootView: View {
    @EnvironmentObject private var session: SpoofSession
    @Environment(\.scenePhase) private var phase
    #if !ROUTES_ONLY
    @EnvironmentObject private var pairing: PairingStore
    @EnvironmentObject private var maintenance: Maintenance
    @AppStorage("geoport.backgroundRoutes") private var backgroundRoutes = true
    @State private var showSettings = false
    @State private var routeMode = false
    #else
    @State private var routeMode = true
    #endif
    @State private var start: SavedPlace?
    @State private var end: SavedPlace?
    @State private var selecting = Endpoint.origin
    @State private var browsing: Endpoint?
    @State private var saving: SavedPlace?
    @State private var name = ""
    @State private var camera: MapCameraPosition = .region(.init(
        center: .init(latitude: 25.033, longitude: 121.5654),
        latitudinalMeters: 1600, longitudinalMeters: 1600))
    @State private var satellite = false
    @State private var direct = false
    @State private var retry = 0
    @State private var resultFor: RouteRequest?
    @State private var resolvedPlan: RoutePlan?
    @State private var planningError: String?
    @State private var showPrivacy = false

    private var request: RouteRequest? {
        guard routeMode, let start, let end else { return nil }
        return RouteRequest(start: start, end: end, mode: session.travelMode, direct: direct, attempt: retry)
    }

    private var plan: RoutePlan? {
        guard let request, resultFor == request else { return nil }
        return resolvedPlan
    }

    private var locked: Bool { (session.isSpoofing && routeMode) || session.isBusy }

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 14).padding(.vertical, 6)
            #if !ROUTES_ONLY
            Button { showSettings = true } label: {
                TimelineView(.periodic(from: .now, by: 300)) { context in
                    HStack(spacing: 6) {
                        Label(maintenance.window.label(at: context.date), systemImage: "calendar.badge.clock")
                            .foregroundStyle(maintenance.window.due(at: context.date) ? Color.orange : .secondary)
                        Spacer()
                        Text(maintenance.update.map { "新版 \($0.version)" } ?? "續簽與更新")
                        Image(systemName: "chevron.right")
                    }.font(.caption.weight(.semibold))
                }
            }.padding(.horizontal, 18).padding(.bottom, 7)
            #endif
            map.frame(minHeight: 120)
            ViewThatFits(in: .vertical) {
                panel.fixedSize(horizontal: false, vertical: true)
                ScrollView { panel }.frame(maxHeight: 245)
            }
        }
        .tint(.indigo)
        .task(id: request) { await calculate(request) }
        .onChange(of: session.favorites) { old, new in
            if let place = new.first(where: { $0.id == start?.id }), !old.contains(place) {
                start = place
            }
            if let place = new.first(where: { $0.id == end?.id }), !old.contains(place) {
                end = place
            }
        }
        .onChange(of: phase) { _, next in
            if next == .active || next == .background { session.setBackground(next == .background) }
        }
        .sheet(item: $browsing) { endpoint in
            PlacesView(title: routeMode ? "選擇\(endpoint.rawValue)" : "選擇地點") { place in
                select(place, for: endpoint, focus: true)
            }
        }
        #if !ROUTES_ONLY
        .sheet(isPresented: $showSettings) { SettingsView() }
        #endif
        .alert("儲存常用地點", isPresented: Binding(
            get: { saving != nil }, set: { if !$0 { saving = nil } }
        ), presenting: saving) { place in
            TextField("例如宿舍、電資院", text: $name)
            Button("取消", role: .cancel) {}
            Button("儲存") {
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                let title = trimmed.isEmpty ? place.label : trimmed
                session.addFavorite(name: title, coordinate: place.coordinate)
            }
        }
        .alert("無法完成操作", isPresented: Binding(
            get: { session.lastError != nil }, set: { if !$0 { session.lastError = nil } }
        )) { Button("好", role: .cancel) {} } message: { Text(session.lastError ?? "") }
        .alert("關於路線預覽", isPresented: $showPrivacy) {
            Button("好", role: .cancel) {}
        } message: {
            Text("只在 App 內演練，不會變更手機定位。地圖、搜尋與道路規劃使用 Apple 地圖。常用與最近地點只存放在本機，可在地點清單左滑刪除。")
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button { browsing = selecting } label: {
                Label(routeMode ? "搜尋\(selecting.rawValue)或常用地點" : "搜尋、座標或常用地點",
                      systemImage: "magnifyingglass")
                    .lineLimit(1).minimumScaleFactor(0.72)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).frame(height: 44)
                    .background(.quaternary, in: Capsule())
            }
            .disabled(locked)
            Button { satellite.toggle() } label: {
                Image(systemName: satellite ? "map.fill" : "square.2.layers.3d")
                    .frame(width: 36, height: 44)
            }.accessibilityLabel("切換衛星地圖")
            #if ROUTES_ONLY
            Button { showPrivacy = true } label: {
                Image(systemName: "info.circle").frame(width: 36, height: 44)
            }.accessibilityLabel("隱私說明")
            #else
            Button { showSettings = true } label: {
                Image(systemName: "gearshape").frame(width: 36, height: 44)
            }.accessibilityLabel("設定")
            #endif
        }
    }

    private var map: some View {
        MapReader { proxy in
            Map(position: $camera) {
                if let plan {
                    MapPolyline(coordinates: plan.points)
                        .stroke(.indigo, style: .init(lineWidth: 5, lineCap: .round,
                                                      lineJoin: .round, dash: direct ? [7, 6] : []))
                }
                if let start {
                    Marker(routeMode ? "起點" : start.label, coordinate: start.coordinate).tint(.teal)
                }
                if routeMode, let end {
                    Marker("終點", coordinate: end.coordinate).tint(.pink)
                }
                if let point = session.simulated {
                    Annotation("目前進度", coordinate: point) {
                        Image(systemName: routeMode ? session.travelMode.icon : "location.fill")
                            .font(.headline).foregroundStyle(.white).padding(9)
                            .background(.indigo, in: Circle())
                            .overlay(Circle().stroke(.white, lineWidth: 3)).shadow(radius: 3)
                    }.annotationTitles(.hidden)
                }
            }
            .mapStyle(satellite ? .hybrid : .standard)
            .onTapGesture { point in
                guard !locked, let c = proxy.convert(point, from: .local) else { return }
                select(.init(name: "", latitude: c.latitude, longitude: c.longitude), for: selecting)
            }
            .overlay(alignment: .topTrailing) {
                if start != nil {
                    Button { fit() } label: {
                        Image(systemName: "viewfinder").font(.title3).frame(width: 44, height: 44)
                            .background(.regularMaterial, in: Circle())
                    }.padding(10).accessibilityLabel("顯示完整路線")
                }
            }
        }
    }

    private var panel: some View {
        VStack(spacing: 8) {
            #if !ROUTES_ONLY
            StatusBarView()
            #else
            Label("僅在地圖內預覽", systemImage: "map").font(.caption).foregroundStyle(.secondary)
            #endif
            if !session.isSpoofing {
                Picker("模式", selection: $routeMode) {
                    Text("定點").tag(false)
                    Text("兩點移動").tag(true)
                }.pickerStyle(.segmented)
                .onChange(of: routeMode) {
                    selecting = routeMode && start != nil && end == nil ? .destination : .origin
                }
            }
            if !locked {
                HStack(spacing: 6) {
                    VStack(spacing: 2) {
                        row(.origin, place: start)
                        if routeMode { row(.destination, place: end) }
                    }
                    if routeMode {
                        Button {
                            let previous = start
                            start = end
                            end = previous
                            selecting = start == nil ? .origin : .destination
                        } label: {
                            Image(systemName: "arrow.up.arrow.down").frame(width: 38, height: 50)
                        }.accessibilityLabel("交換起點和終點")
                    }
                }
                if routeMode {
                    HStack {
                        Picker("移動速度", selection: $session.travelMode) {
                            Text("步行 5 km/h").tag(TravelMode.walk)
                            Text("單車 15 km/h").tag(TravelMode.cycle)
                        }.pickerStyle(.segmented)
                        Menu {
                            Picker("路徑", selection: $direct) {
                                Text("沿道路").tag(false)
                                Text("直線").tag(true)
                            }
                        } label: {
                            Label(direct ? "直線" : "道路", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                                .font(.subheadline)
                        }
                    }
                    #if !ROUTES_ONLY
                    if #available(iOS 26.0, *) {
                        Toggle(isOn: $backgroundRoutes) {
                            Label("切換 App 後繼續移動", systemImage: "arrow.triangle.2.circlepath")
                                .font(.subheadline)
                        }
                    } else {
                        Text("背景移動需要 iOS 26 或以上版本。").font(.caption).foregroundStyle(.secondary)
                    }
                    #endif
                }
            }
            if routeMode { routeDetails }
            actions
        }.padding(.horizontal, 16).padding(.vertical, 10)
    }

    private func row(_ endpoint: Endpoint, place: SavedPlace?) -> some View {
        HStack(spacing: 4) {
            Button {
                selecting = endpoint
            } label: {
                HStack(spacing: 8) {
                    Circle().fill(endpoint == .origin ? Color.teal : .pink).frame(width: 9)
                    Text(routeMode ? endpoint.rawValue : "位置").font(.subheadline.bold())
                    Text(place?.label ?? "點地圖選擇").foregroundStyle(Color(uiColor: .label)).lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 10).frame(height: 44)
                .background(selecting == endpoint ? Color.indigo.opacity(0.1) : .clear,
                            in: RoundedRectangle(cornerRadius: 12))
            }
            Button { browsing = endpoint } label: {
                Image(systemName: "bookmark").frame(width: 40, height: 44)
            }.accessibilityLabel("從常用地點選擇\(endpoint.rawValue)")
            Button {
                guard let place else { return }
                name = session.favorites.first { $0.id == place.id }?.name ?? place.name
                saving = place
            } label: {
                Image(systemName: session.favorites.contains { $0.id == place?.id } ? "star.fill" : "star")
                    .frame(width: 40, height: 44)
            }.disabled(place == nil).accessibilityLabel("儲存\(endpoint.rawValue)")
        }.font(.subheadline)
    }

    @ViewBuilder private var routeDetails: some View {
        if let plan {
            let remaining = max(0, plan.length - session.travelled)
            let seconds = Int(ceil(remaining / session.travelMode.baseSpeed))
            if session.isSpoofing {
                ProgressView(value: min(1, session.travelled / plan.length))
                if !session.arrived && !session.isBusy && !session.status.isDropped {
                    Group {
                        switch session.backgroundStatus {
                        case .foregroundOnly:
                            Text("切到背景會暫停移動").foregroundStyle(.secondary)
                        case .requesting:
                            Text("正在申請背景執行，請稍候…")
                        case .active:
                            if session.status == .active {
                                Label("背景移動已啟用，可切換 App", systemImage: "checkmark.circle.fill")
                                    .foregroundStyle(.teal)
                            } else {
                                Text("正在連接定位通道，請稍候…")
                            }
                        case .unavailable:
                            Text("iOS 未允許背景執行，本次請保持在前景。").foregroundStyle(.orange)
                        }
                    }.font(.caption.weight(.medium))
                }
                Text(session.arrived ? "已抵達終點，停留至按下停止" : "\(start?.label ?? "") → \(end?.label ?? "")")
                    .lineLimit(1).font(.subheadline.bold())
            }
            HStack {
                Text("\(direct ? "直線" : "沿道路") · \(session.travelMode.title)")
                Spacer()
                Text("\(Int(remaining.rounded())) 公尺 · \(seconds / 60) 分 \(seconds % 60) 秒")
                    .monospacedDigit()
            }.font(.caption).foregroundStyle(.secondary)
        } else if request != nil {
            if resultFor == request, let planningError {
                HStack {
                    Text(planningError)
                    if !direct && start?.id != end?.id {
                        Button("重試") { retry += 1 }
                        Button("改用直線") { direct = true }
                    }
                }.font(.footnote)
            } else {
                ProgressView("規劃路線中…").controlSize(.small)
            }
        }
    }

    private var actions: some View {
        HStack {
            if session.isSpoofing {
                Button { session.stop() } label: {
                    Label(session.isBusy ? "停止中…" : "停止", systemImage: "stop.fill")
                        .frame(maxWidth: .infinity)
                }.tint(.red).disabled(session.isBusy)
                if !routeMode && session.status == .active {
                    Button("更新定點") {
                        if let start { session.updatePoint(start) }
                    }.disabled(session.isBusy)
                }
            } else {
                Button {
                    guard let start else { return }
                    var background: RouteBackground?
                    #if ROUTES_ONLY
                    let output: LocationOutput? = nil
                    #else
                    guard let output = pairing.output else { showSettings = true; return }
                    if #available(iOS 26.0, *), backgroundRoutes, routeMode {
                        background = DeviceRouteBackground()
                    }
                    #endif
                    session.start(at: start, plan: plan, end: routeMode ? end : nil,
                                  output: output, background: background)
                } label: {
                    #if ROUTES_ONLY
                    Label("開始預覽", systemImage: "play.fill").frame(maxWidth: .infinity)
                    #else
                    Label(routeMode ? "開始模擬移動" : "開始模擬 GPS", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                    #endif
                }.disabled(start == nil || (routeMode && plan == nil))
            }
        }.font(.headline).buttonStyle(.borderedProminent).controlSize(.large)
    }

    private func select(_ place: SavedPlace, for endpoint: Endpoint, focus: Bool = false) {
        guard !locked, CLLocationCoordinate2DIsValid(place.coordinate) else { return }
        if endpoint == .origin { start = place } else { end = place }
        selecting = routeMode && end == nil ? .destination : (start == nil ? .origin : endpoint)
        if focus { center(place) }
    }

    private func center(_ place: SavedPlace) {
        camera = .region(.init(center: place.coordinate, latitudinalMeters: 900, longitudinalMeters: 900))
    }

    private func fit() {
        if let plan {
            let bounds = MKPolyline(coordinates: plan.points, count: plan.points.count).boundingMapRect
            let minimum = MKMapPointsPerMeterAtLatitude(plan.points[0].latitude) * 75
            camera = .rect(bounds.insetBy(dx: -max(minimum, bounds.width * 0.22),
                                          dy: -max(minimum, bounds.height * 0.30)))
        } else if let start { center(start) }
    }

    private func calculate(_ current: RouteRequest?) async {
        resultFor = nil
        resolvedPlan = nil
        planningError = nil
        guard let current else { return }
        let a = current.start.coordinate, b = current.end.coordinate
        guard current.start.id != current.end.id else {
            planningError = "請選擇不同的起點和終點。"
            resultFor = current
            return
        }
        do {
            try await Task.sleep(for: .milliseconds(250))
            let points = current.direct ? [a,b] : try await RouteBuilder.roadRoute(from: a, to: b, mode: current.mode)
            guard !Task.isCancelled, current == request else { return }
            resolvedPlan = RoutePlan(points)
            if resolvedPlan == nil { planningError = "無法使用這條路線。" }
        } catch {
            guard !Task.isCancelled, current == request else { return }
            planningError = "查無\(current.mode.title)路線"
        }
        resultFor = current
        fit()
    }
}

struct PlacesView: View {
    @EnvironmentObject private var session: SpoofSession
    let title: String
    let onSelect: (SavedPlace) -> Void
    @State private var query = ""
    @State private var results: [SavedPlace] = []
    @State private var message = ""
    @State private var searching = false
    @State private var activeSearch: MKLocalSearch?
    @State private var searchID = UUID()
    @State private var confirmClear = false
    @Environment(\.dismiss) private var dismiss

    @State private var placeToRename: SavedPlace?
    @State private var renameText = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("地名、地址或緯度, 經度", text: $query)
                            .submitLabel(.search)
                            .autocorrectionDisabled()
                            .onSubmit { search() }
                            .onChange(of: query) {
                                searchID = UUID()
                                activeSearch?.cancel()
                                results = []
                                message = ""
                                searching = false
                            }
                        Button("搜尋") { search() }
                            .buttonStyle(.borderless)
                            .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    if searching { ProgressView("搜尋中…") }
                    if !message.isEmpty { Text(message).font(.footnote) }
                    ForEach(results) { place in placeButton(place) }
                } footer: {
                    Text("經緯度可直接輸入，例如 25.033, 121.5654。地名搜尋與道路規劃使用 Apple 地圖。")
                }
                Section("常用地點") {
                    if session.favorites.isEmpty {
                        Text("在地圖選點後即可加入收藏。")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(session.favorites) { place in
                        placeButton(place)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    session.removeFavorite(place)
                                } label: {
                                    Label("刪除", systemImage: "trash.fill")
                                }
                                Button {
                                    placeToRename = place
                                    renameText = place.name
                                } label: {
                                    Label("重新命名", systemImage: "pencil")
                                }
                                .tint(.gray)
                            }
                    }
                }

                Section("最近使用") {
                    if session.recents.isEmpty {
                        Text("使用過的模擬位置會顯示在這裡。")
                            .foregroundStyle(.secondary)
                    }
                    if !session.recents.isEmpty {
                        Button("清除最近使用", role: .destructive) { confirmClear = true }
                    }
                    ForEach(session.recents) { place in
                        placeButton(place)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    session.removeRecent(place)
                                } label: {
                                    Label("刪除", systemImage: "trash.fill")
                                }
                            }
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .onDisappear { searchID = UUID(); activeSearch?.cancel() }
            .confirmationDialog("清除最近使用的地點？", isPresented: $confirmClear) {
                Button("清除最近使用", role: .destructive) { session.clearRecents() }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .alert("重新命名收藏", isPresented: Binding(
                get: { placeToRename != nil },
                set: { if !$0 { placeToRename = nil } }
            )) {
                TextField("名稱", text: $renameText)
                Button("取消", role: .cancel) {
                    placeToRename = nil
                }
                Button("儲存") {
                    if let place = placeToRename {
                        session.renameFavorite(place, to: renameText)
                    }
                    placeToRename = nil
                }
            } message: {
                Text("輸入方便辨識的地點名稱。")
            }
        }
    }

    private func placeButton(_ place: SavedPlace) -> some View {
        Button {
            onSelect(place)
            dismiss()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(place.label).foregroundStyle(.primary)
                Text(String(format: "%.5f, %.5f", place.latitude, place.longitude))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func search() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if let place = SavedPlace.parse(text) {
            onSelect(place)
            dismiss()
            return
        }
        if text.allSatisfy({ "0123456789,，.+- ".contains($0) }) && (text.contains(",") || text.contains("，")) {
            message = "緯度須在 -90 到 90，經度須在 -180 到 180。"
            return
        }
        activeSearch?.cancel()
        let id = UUID()
        searchID = id
        searching = true
        results = []
        message = ""
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        let search = MKLocalSearch(request: request)
        activeSearch = search
        Task {
            do {
                let response = try await search.start()
                guard searchID == id else { return }
                var seen = Set<String>()
                results = response.mapItems.compactMap { item in
                    let point: CLLocationCoordinate2D
                    if #available(iOS 26, *) { point = item.location.coordinate }
                    else { point = item.placemark.coordinate }
                    guard CLLocationCoordinate2DIsValid(point) else { return nil }
                    let place = SavedPlace(name: item.name ?? "搜尋結果",
                                           latitude: point.latitude, longitude: point.longitude)
                    return seen.insert(place.id).inserted ? place : nil
                }
                if results.isEmpty { message = "找不到地點，請加上城市或國家。" }
            } catch {
                guard searchID == id else { return }
                message = "搜尋失敗，請檢查網路或改用經緯度。"
            }
            searching = false
            activeSearch = nil
        }
    }
}

#if !ROUTES_ONLY
struct StatusBarView: View {
    @EnvironmentObject private var session: SpoofSession
    @Environment(\.scenePhase) private var scenePhase

    @State private var tunnelConnected = LocalDevVPN.isConnected

    private enum Display {
        case notSpoofing
        case connectVPN
        case status(String)
    }

    private var display: Display {
        switch session.status {
        case .idle:
            return tunnelConnected ? .notSpoofing : .connectVPN
        case .connecting:
            return .status("連接中…")
        case .active:
            return .status("正在模擬定位")
        case .reconnecting:
            return .status("重新連接中…")
        case .dropped(let reason):
            return .status(reason.isEmpty ? "已中斷連線" : "連線中斷， \(reason)")
        }
    }

    private var color: Color {
        switch display {
        case .notSpoofing:
            return Color.primary.opacity(0.55)
        case .connectVPN:
            return LocusTheme.statusWarn
        case .status:
            switch session.status {
            case .active: return LocusTheme.statusGood
            case .connecting, .reconnecting: return LocusTheme.statusWarn
            case .dropped: return LocusTheme.statusBad
            case .idle: return Color.primary.opacity(0.55)
            }
        }
    }

    private var title: String {
        switch display {
        case .notSpoofing: return "尚未模擬定位"
        case .connectVPN: return "連接 LocalDevVPN"
        case .status(let text): return text
        }
    }

    var body: some View {
        Group {
            if case .connectVPN = display {
                Button(action: LocalDevVPN.openOrInstall) {
                    statusContent
                }
                .buttonStyle(.plain)
            } else {
                statusContent
            }
        }
        .onAppear { refreshTunnel() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshTunnel() }
        }
        .onChange(of: session.status) { _, _ in
            refreshTunnel()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NEVPNStatusDidChange)) { _ in
            // LocalDevVPN connection changes show up here even though we don’t own the VPN.
            refreshTunnel()
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                refreshTunnel()
            }
        }
    }

    private var statusContent: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .shadow(color: color.opacity(0.7), radius: 4)

            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)

            Spacer(minLength: 8)

            if case .connectVPN = display {
                Image(systemName: "lock.shield.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(LocusTheme.accent)
            } else if case .active = session.status, let sim = session.simulated {
                Text(String(format: "%.4f, %.4f", sim.latitude, sim.longitude))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .locusGlass(.clear, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func refreshTunnel() {
        tunnelConnected = LocalDevVPN.isConnected
    }
}

struct BottomControlsView: View {
    @EnvironmentObject private var session: SpoofSession
    @EnvironmentObject private var pairing: PairingStore
    @Binding var showSettings: Bool
    @Binding var showPlaces: Bool

    private let trayShape = RoundedRectangle(cornerRadius: 28, style: .continuous)

    var body: some View {
        VStack(spacing: 12) {
            if session.joystickActive {
                JoystickPad { vector in
                    session.updateJoystick(vector: vector)
                }
                .frame(width: 148, height: 148)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }

            HStack(spacing: 8) {
                ForEach(TravelMode.allCases) { mode in
                    let selected = session.travelMode == mode
                    Button {
                        session.travelMode = mode
                    } label: {
                        Image(systemName: mode.icon)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(selected ? .black : .primary)
                            .frame(width: 44, height: 40)
                            .background(
                                Capsule().fill(selected ? LocusTheme.accent : Color.primary.opacity(0.08))
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 10) {
                trayIcon("gearshape.fill") { showSettings = true }
                trayIcon("star.fill") { showPlaces = true }

                Button {
                    if session.joystickActive {
                        session.stopJoystick()
                    } else {
                        session.startJoystick(pairing: pairing)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "dot.circle.and.hand.point.up.left.fill")
                        Text(session.joystickActive ? "On" : "Joy")
                            .lineLimit(1)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(session.joystickActive ? .black : .primary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(
                        Capsule().fill(session.joystickActive ? LocusTheme.accentSecondary : Color.primary.opacity(0.08))
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)

                if session.isSpoofing {
                    Button {
                        session.stop(pairing: pairing)
                    } label: {
                        Text("Stop")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(minWidth: 72)
                            .padding(.vertical, 12)
                            .padding(.horizontal, 8)
                            .background(Capsule().fill(LocusTheme.danger))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        guard let pin = session.pin else {
                            session.lastError = "Tap the map to drop a pin first."
                            return
                        }
                        session.teleport(to: pin, pairing: pairing)
                    } label: {
                        Text("Teleport")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.black)
                            .frame(minWidth: 96)
                            .padding(.vertical, 12)
                            .padding(.horizontal, 10)
                            .background(Capsule().fill(LocusTheme.accent))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(session.isBusy)
                }
            }
        }
        .padding(14)
        .locusGlass(.regular, in: trayShape)
        // Whole tray absorbs taps so near-misses don't fall through to the map.
        .contentShape(trayShape)
    }

    private func trayIcon(_ systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.body.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Color.primary.opacity(0.08)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

struct IconButton: View {
    let systemName: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .locusGlass(.interactive, in: Circle())
        .foregroundStyle(.primary)
    }
}

#endif
