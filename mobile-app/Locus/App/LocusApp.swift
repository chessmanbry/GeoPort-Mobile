import SwiftUI

#if ROUTES_ONLY
@main
struct RoutesApp: App {
    @StateObject private var session = SpoofSession()
    var body: some Scene {
        WindowGroup { RootView().environmentObject(session) }
    }
}
#else

@main
struct LocusApp: App {
    @StateObject private var maintenance = Maintenance.shared
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var session = SpoofSession()
    @StateObject private var pairing = PairingStore()
    @AppStorage(SetupGate.defaultsKey) private var setupComplete = false

    /// Map when setup finished, or when already paired outside this walkthrough.
    private var showMap: Bool {
        setupComplete || (pairing.hasPairingFile && !SetupGate.isInProgress)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if showMap {
                    RootView()
                } else {
                    SetupFlowView(initialStep: SetupGate.initialStep(hasPairingFile: pairing.hasPairingFile)) {
                        SetupGate.markComplete()
                        setupComplete = true
                    }
                }
            }
            .environmentObject(session)
            .environmentObject(pairing)
            .environmentObject(maintenance)
            .task(id: scenePhase) {
                Maintenance.runningSession = session
                if scenePhase == .active { await maintenance.foreground() }
            }
            .preferredColorScheme(.light)
            .onAppear {
                if !setupComplete, pairing.hasPairingFile, !SetupGate.isInProgress {
                    SetupGate.markComplete()
                    setupComplete = true
                }
            }
        }
    }
}

extension Notification.Name {
    static let locusImportGPX = Notification.Name("locusImportGPX")
}
#endif
