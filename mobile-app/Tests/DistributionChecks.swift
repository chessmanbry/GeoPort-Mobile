import Foundation
import CryptoKit

@main
struct DistributionChecks {
    static func main() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let deadline = now.addingTimeInterval(7 * SigningWindow.day)
        var bytes = Data([0x30, 0x82, 0x00, 0x01])
        bytes += try PropertyListSerialization.data(fromPropertyList: ["ExpirationDate": deadline],
                                                   format: .xml, options: 0)
        bytes += Data([255, 0, 32])
        let window = SigningWindow(expiration: SigningWindow.expiration(in: bytes))
        precondition(window.expiration == deadline && !window.due(at: now))
        precondition(window.due(at: now.addingTimeInterval(4 * SigningWindow.day)))
        precondition(!window.due(at: now.addingTimeInterval(4 * SigningWindow.day - 1)))
        precondition(window.reminders(at: now).count == 2 && window.reminders(at: deadline).isEmpty)
        precondition(window.label(at: deadline) == "描述檔已到期")
        precondition(SigningWindow.expiration(in: Data("<plist>bad".utf8)) == nil)
        precondition(SigningWindow(expiration: nil).due(at: now))

        if let file = ProcessInfo.processInfo.environment["TEST_PROFILE"] {
            let bytes = try Data(contentsOf: URL(fileURLWithPath: file))
            precondition(SigningWindow.expiration(in: bytes) != nil)
            print("PASS • local provisioning deadline")
        }

        let payload = Data("dummy".utf8)
        let digest = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let url = "\(MobileRelease.repo)/releases/download/v1.10.0/GeoPort-Mobile-1.10.0.ipa"
        let item: [String: Any] = ["version": "1.10.0", "downloadURL": url, "minOSVersion": "18.0",
                                   "size": payload.count, "sha256": digest]
        func decode(_ changes: [String: Any], id: String = MobileRelease.originalID) throws -> MobileRelease {
            let release = item.merging(changes, uniquingKeysWith: { _, new in new })
            let json: [String: Any] = ["apps": [["bundleIdentifier": id, "versions": [release]]]]
            return try MobileRelease.decode(JSONSerialization.data(withJSONObject: json))
        }
        let release = try decode([:])
        precondition(release.isNewer(than: "1.2.0"))
        precondition(!release.isNewer(than: "1.10.0") && !release.isNewer(than: "2.0.0"))
        precondition((try? decode([:], id: "other.app")) == nil)
        precondition((try? decode(["downloadURL": url + "?redirect=bad"])) == nil)
        precondition((try? decode(["downloadURL": "https://example.org/file.ipa"])) == nil)
        precondition((try? decode(["version": "../."])) == nil)
        precondition((try? decode(["size": 999_999_999])) == nil)
        precondition((try? decode(["sha256": "x"])) == nil)
        try release.verify(payload)
        precondition((try? release.verify(Data("wrong".utf8))) == nil)
        precondition((try? release.verify(Data())) == nil)
        let source = MobileRelease.sideStoreURL()
        precondition(source.host == "source" && MobileRelease.sideStoreURL(install: release).host == "install")
        precondition(URLComponents(url: source, resolvingAgainstBaseURL: false)?.queryItems?.first?.value == MobileRelease.source.absoluteString)
        print("PASS • expiration profile, threshold, reminder schedule, version order, trusted URLs, size, checksum")
        if CommandLine.arguments.count == 3 {
            let directory = URL(fileURLWithPath: CommandLine.arguments[2])
            let actual = try MobileRelease.decode(Data(contentsOf: directory.appending(path: "source.json")))
            try actual.verify(Data(contentsOf: directory.appending(path: actual.downloadURL.lastPathComponent)))
            print("PASS • local source and IPA", actual.version)
            if CommandLine.arguments[1] == "--published" {
                let live = try await MobileRelease.latest()
                precondition(live.version == actual.version && live.sha256 == actual.sha256 && live.size == actual.size)
                let (file, _) = try await URLSession.shared.download(from: live.downloadURL)
                try live.verify(Data(contentsOf: file))
                print("PASS • published source and downloaded IPA", live.version)
            }
        }
    }
}
