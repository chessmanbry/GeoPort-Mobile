import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var pairing: PairingStore
    @EnvironmentObject private var session: SpoofSession
    @Environment(\.dismiss) private var dismiss

    @State private var confirmRemove = false
    @State private var settingsError: String?
    @State private var showImporter = false
    @State private var showPairOnDevice = false
    @State private var showNameEasterEgg = false
    @State private var tunnelIP = TunnelConfig.targetIP
    @State private var localDevVPNInstalled = LocalDevVPN.isInstalled
    @Environment(\.scenePhase) private var scenePhase

    private var supportsOnDevicePairing: Bool {
        if #available(iOS 27.0, *) { return true }
        return false
    }

    private var appVersion: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        return build.isEmpty ? short : "\(short) (\(build))"
    }

    var body: some View {
        NavigationStack {
            List {
                MaintenanceSection()
                Section {
                    Label {
                        Text(pairing.hasPairingFile ? "已匯入 RPPairing 配對檔" : "尚未匯入配對檔")
                    } icon: {
                        Image(systemName: pairing.hasPairingFile ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(pairing.hasPairingFile ? LocusTheme.statusGood : LocusTheme.statusWarn)
                    }

                    if supportsOnDevicePairing {
                        Button {
                            showPairOnDevice = true
                        } label: {
                            Label("在這部 iPhone 上配對", systemImage: "iphone.gen3.radiowaves.left.and.right")
                        }
                    }

                    Button("匯入 RPPairing 配對檔…") { showImporter = true }
                    if pairing.hasPairingFile {
                        Button("移除配對檔", role: .destructive) { confirmRemove = true }
                    }
                } header: {
                    Text("開發者配對")
                } footer: {
                    Text(supportsOnDevicePairing
                         ? "iOS 27 可使用手機配對，請在開發者模式確認六位數配對碼。較早版本請匯入 idevice_pair 產生的 RPPairing 檔。"
                         : "請匯入 idevice_pair 產生的 RPPairing 檔。請勿將配對檔或私鑰傳給他人。")
                }

                .disabled(session.isSpoofing)

                Section {
                    TextField("裝置通道 IP", text: $tunnelIP)
                        .disabled(session.isSpoofing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit {
                            _ = saveIP()
                        }
                    LabeledContent("狀態") {
                        Text(LocalDevVPN.isConnected ? "已連接" : "尚未連接")
                            .foregroundStyle(LocalDevVPN.isConnected ? LocusTheme.statusGood : LocusTheme.statusWarn)
                    }
                    Button("儲存通道 IP") {
                        _ = saveIP()
                    }.disabled(session.isSpoofing)
                    Button {
                        if localDevVPNInstalled {
                            LocalDevVPN.openInstalled()
                        } else {
                            LocalDevVPN.openAppStore()
                        }
                    } label: {
                        Label(
                            localDevVPNInstalled ? "開啟 LocalDevVPN" : "安裝 LocalDevVPN（App Store）",
                            systemImage: localDevVPNInstalled ? "lock.shield.fill" : "arrow.down.app.fill"
                        )
                    }
                } header: {
                    Text("定位通道")
                } footer: {
                    Text("模擬定位前請先連接 LocalDevVPN。預設通道 IP 為 10.7.0.1，首次請在 Wi-Fi 下測試。")
                }

                Section("隱私") {
                    Text("收藏與最近使用地點儲存在手機內。地圖、搜尋與道路規劃使用 Apple 服務。iOS 26 以上可申請背景移動。系統會顯示進度，取消背景任務會停止模擬。若系統資源不足，移動可能中止。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("關於") {
                    LabeledContent("版本", value: appVersion)
                    LabeledContent("定位引擎", value: "idevice DVT 定位模擬")
                    Text("GeoPort 以 Locus 開源專案（MIT）為基礎，透過 idevice FFI 提供定位功能。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section {
                    Button {
                        showNameEasterEgg = true
                    } label: {
                        Text("locus, n. — a place. From the Latin for where you are.")
                            .font(.footnote.italic())
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
            }
            .navigationTitle("設定")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") {
                        if session.isSpoofing || saveIP() { dismiss() }
                    }
                }
            }
            .confirmationDialog("移除後須重新配對，確定移除？", isPresented: $confirmRemove) {
                Button("移除配對檔", role: .destructive) {
                    do { try pairing.removePairing() }
                    catch { settingsError = "無法移除配對檔。" }
                }
            }
            .alert("設定未完成", isPresented: Binding(
                get: { settingsError != nil }, set: { if !$0 { settingsError = nil } }
            )) { Button("好", role: .cancel) {} } message: { Text(settingsError ?? "") }
            .sheet(isPresented: $showImporter) {
            PairingDocumentPicker(
                onPick: { url in
                    showImporter = false
                    do {
                        try pairing.importPairing(from: url)
                    } catch {
                        settingsError = error.localizedDescription
                    }
                },
                onCancel: { showImporter = false }
            )
            .ignoresSafeArea()
        }
            .sheet(isPresented: $showPairOnDevice) {
                PairOnDeviceView()
                    .environmentObject(pairing)
            }
            .fullScreenCover(isPresented: $showNameEasterEgg) {
                LocusEasterEggView()
            }
            .onAppear {
                localDevVPNInstalled = LocalDevVPN.isInstalled
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    localDevVPNInstalled = LocalDevVPN.isInstalled
                }
            }
        }
    }

    private func saveIP() -> Bool {
        guard TunnelConfig.setTargetIP(tunnelIP) else {
            settingsError = "請使用私人網路的 IPv4 位址，預設為 10.7.0.1。"
            return false
        }
        return true
    }
}
