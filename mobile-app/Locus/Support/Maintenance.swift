import SwiftUI
import AppIntents
import UniformTypeIdentifiers
import UserNotifications

@MainActor
final class Maintenance: ObservableObject {
    static weak var runningSession: SpoofSession?
    static let shared = Maintenance()
    @Published private(set) var window = SigningWindow.installed()
    @Published private(set) var reminders = UserDefaults.standard.bool(forKey: "geoport.expirationReminders")
    @Published private(set) var update: MobileRelease?
    @Published private(set) var checking = false
    @Published private(set) var message = ""
    @Published var reminderError: String?
    private var lastAttempt: Date?
    private let center = UNUserNotificationCenter.current()
    private let expiryIDs = ["geoport.expiry.1", "geoport.expiry.2"]
    private let pendingID = "geoport.refresh.pending"
    private let previousKey = "geoport.refresh.previous"

    func foreground() async {
        await readProfile()
        guard UserDefaults.standard.object(forKey: "geoport.checkUpdates") as? Bool ?? true else { return }
        if let lastAttempt, Date().timeIntervalSince(lastAttempt) < 86_400 { return }
        await check()
    }

    func check() async {
        guard !checking else { return }
        checking = true
        lastAttempt = Date()
        defer { checking = false }
        do {
            let release = try await MobileRelease.latest()
            update = release.isNewer(than: MobileRelease.current) ? release : nil
            message = update == nil ? "目前已是最新版本" : "有新版本 \(release.version)"
        } catch {
            update = nil
            if error is CancellationError || (error as? URLError)?.code == .cancelled {
                lastAttempt = nil
                return
            }
            message = (error as? DistributionError)?.localizedDescription ?? "暫時無法連接 GitHub，請稍後再試。"
        }
    }

    func setReminders(_ enabled: Bool) async {
        reminderError = nil
        if enabled {
            do {
                guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                    reminderError = "請到 iPhone「設定 → 通知 → GeoPort Mobile」允許通知。"
                    return
                }
            } catch {
                reminderError = "無法取得通知權限，請檢查系統設定。"
                return
            }
        }
        reminders = enabled
        UserDefaults.standard.set(enabled, forKey: "geoport.expirationReminders")
        if !enabled { removePendingCheck() }
        await readProfile()
    }

    private func schedule(_ id: String, date: Date, body: String) async {
        let content = UNMutableNotificationContent()
        content.title = "GeoPort 簽署提醒"
        content.body = body
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)
        do { try await center.add(.init(identifier: id, content: content, trigger: trigger)) }
        catch { reminderError = "排程提醒失敗，請在 SideStore 確認效期。" }
    }

    func readProfile() async {
        window = .installed()
        let defaults = UserDefaults.standard
        if let previous = defaults.object(forKey: previousKey) as? Date,
           let current = window.expiration, current > previous {
            removePendingCheck()
        }
        center.removePendingNotificationRequests(withIdentifiers: expiryIDs)
        guard reminders else { return }
        for (id, date) in zip(expiryIDs, window.reminders(at: Date())) {
            await schedule(id, date: date, body: "上次讀取的效期將至，請在 SideStore 確認是否已續簽。")
        }
    }

    private func removePendingCheck() {
        UserDefaults.standard.removeObject(forKey: previousKey)
        center.removePendingNotificationRequests(withIdentifiers: [pendingID])
        center.removeDeliveredNotifications(withIdentifiers: [pendingID])
    }

    func needsRenewal() async throws -> Bool {
        guard Self.runningSession?.isSpoofing != true else { throw DistributionError.busy }
        await readProfile()
        guard window.due(at: Date()) else { return false }
        // If the next shortcut action fails, Shortcuts may not call the final verification action.
        UserDefaults.standard.set(window.expiration ?? Date.distantPast, forKey: previousKey)
        if reminders {
            await schedule(pendingID, date: Date().addingTimeInterval(15 * 60),
                           body: "尚未確認續簽結果，請到 SideStore → My Apps 檢查，必要時手動重新整理。")
        }
        return true
    }

    func confirm() async throws {
        let previous = UserDefaults.standard.object(forKey: previousKey) as? Date
        await readProfile()
        guard let expiration = window.expiration, expiration > Date(),
              previous.map({ expiration > $0 }) ?? !window.due(at: Date()) else {
            throw DistributionError.unconfirmed
        }
        removePendingCheck()
    }
}

struct RenewalNeededIntent: AppIntent {
    static var title: LocalizedStringResource = "檢查 GeoPort 是否需要續簽"
    static var description = IntentDescription("剩餘不超過 72 小時或無法讀取效期時回傳是，供 SideStore 自動化判斷。")
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        let due = try await Maintenance.shared.needsRenewal()
        return .result(value: due)
    }
}

struct ConfirmRenewalIntent: AppIntent {
    static var title: LocalizedStringResource = "確認 GeoPort 續簽結果"
    @MainActor func perform() async throws -> some IntentResult {
        try await Maintenance.shared.confirm()
        return .result()
    }
}

struct CheckUpdateIntent: AppIntent {
    static var title: LocalizedStringResource = "檢查 GeoPort 是否有新版"
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        guard Maintenance.runningSession?.isSpoofing != true else { throw DistributionError.busy }
        let release = try await MobileRelease.latest()
        return .result(value: release.isNewer(than: MobileRelease.current))
    }
}

struct DownloadUpdateIntent: AppIntent {
    static var title: LocalizedStringResource = "取得 GeoPort 新版 IPA"
    static var description = IntentDescription("從專案 GitHub Release 下載並檢查大小和 SHA-256，再交給 SideStore 安裝。")
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        guard Maintenance.runningSession?.isSpoofing != true else { throw DistributionError.busy }
        let release = try await MobileRelease.latest()
        let bytes = try await release.ipa()
        guard Maintenance.runningSession?.isSpoofing != true else { throw DistributionError.busy }
        let file = IntentFile(data: bytes, filename: release.downloadURL.lastPathComponent, type: .data)
        return .result(value: file)
    }
}

struct MaintenanceSection: View {
    @EnvironmentObject private var session: SpoofSession
    @EnvironmentObject private var maintenance: Maintenance
    @AppStorage("geoport.checkUpdates") private var autoCheck = true
    @Environment(\.openURL) private var openURL
    @State private var launchError = false
    @State private var copied = false

    var body: some View {
        Section {
            if let date = maintenance.window.expiration {
                LabeledContent("描述檔到期", value: date.formatted(date: .abbreviated, time: .shortened))
            } else {
                Text("無法讀取描述檔，請在 SideStore → My Apps 查看。")
            }
            Toggle("到期與續簽未確認提醒", isOn: Binding(
                get: { maintenance.reminders },
                set: { enabled in Task { await maintenance.setReminders(enabled) } }
            ))
            if let error = maintenance.reminderError {
                Text(error).font(.footnote).foregroundStyle(.orange)
            }
            Toggle("開啟時自動檢查 GitHub 新版", isOn: $autoCheck)
            Button {
                Task { await maintenance.check() }
            } label: {
                HStack {
                    Text("檢查更新")
                    Spacer()
                    if maintenance.checking { ProgressView() }
                }
            }.disabled(maintenance.checking)
            if !maintenance.message.isEmpty { Text(maintenance.message).font(.footnote) }
            if let release = maintenance.update {
                Button("用 SideStore 安裝 \(release.version)") { open(release) }
                    .disabled(session.isSpoofing)
            }
            Button("加入 GeoPort 更新來源") { open(nil) }.disabled(session.isSpoofing)
            Button(copied ? "已複製來源網址" : "複製來源網址") {
                UIPasteboard.general.string = MobileRelease.source.absoluteString
                copied = true
            }
            if launchError { Text("未能開啟 SideStore。請先安裝，或複製網址手動加入來源。").font(.footnote) }
            Link("首次設定與每日捷徑教學", destination: MobileRelease.guide)
        } header: {
            Text("SideStore 續簽與更新")
        } footer: {
            Text("開啟提醒後會依上次讀到的效期，在到期前 3 天及 1 天通知。請另設捷徑執行續簽及更新。檢查新版會連線到 GitHub，不會送出座標、配對檔或 Apple 帳號。")
        }
    }

    private func open(_ release: MobileRelease?) {
        openURL(MobileRelease.sideStoreURL(install: release)) { success in launchError = !success }
    }
}
