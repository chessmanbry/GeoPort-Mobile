import Foundation
import CryptoKit

/// Read only the local provisioning deadline for display. iOS handles trust and installation.
struct SigningWindow {
    let expiration: Date?
    static let day = 86_400.0

    static func installed(bundle: Bundle = .main) -> Self {
        guard let url = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
              let bytes = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            return Self(expiration: nil)
        }
        return Self(expiration: expiration(in: bytes))
    }

    static func expiration(in bytes: Data) -> Date? {
        guard bytes.count <= 8 * 1024 * 1024,
              let start = bytes.range(of: Data("<plist".utf8))?.lowerBound,
              let end = bytes.range(of: Data("</plist>".utf8), in: start..<bytes.endIndex)?.upperBound,
              let plist = try? PropertyListSerialization.propertyList(from: bytes.subdata(in: start..<end),
                                                                      format: nil) as? [String: Any] else { return nil }
        return plist["ExpirationDate"] as? Date
    }

    func due(at now: Date) -> Bool {
        guard let expiration else { return true }
        return expiration.timeIntervalSince(now) <= 3 * Self.day
    }

    func label(at now: Date) -> String {
        guard let expiration else { return "效期請見 SideStore" }
        let seconds = expiration.timeIntervalSince(now)
        if seconds <= 0 { return "描述檔已到期" }
        if seconds < 3600 { return "剩不到 1 小時" }
        if seconds < Self.day { return "剩 \(Int(seconds / 3600)) 小時" }
        return "剩 \(Int(seconds / Self.day)) 天 \(Int(seconds / 3600) % 24) 小時"
    }

    func reminders(at now: Date) -> [Date] {
        guard let expiration else { return [] }
        return [3.0, 1.0].map { expiration.addingTimeInterval(-$0 * Self.day) }.filter { $0 > now }
    }
}

enum DistributionError: LocalizedError {
    case invalid, unsupported, notNewer, busy, unconfirmed

    var errorDescription: String? {
        switch self {
        case .invalid: return "來源、版本或檔案檢查失敗，已停止更新。"
        case .unsupported: return "此版本需要較新的 iOS。"
        case .notNewer: return "目前沒有需要安裝的新版。"
        case .busy: return "請先停止定位模擬，再續簽或更新。"
        case .unconfirmed: return "尚未確認續簽，請在 SideStore 的 My Apps 查看剩餘效期。"
        }
    }
}

struct MobileRelease: Decodable {
    static let repo = "https://github.com/chessmanbry/GeoPort-Mobile"
    static let source = URL(string: repo + "/releases/latest/download/source.json")!
    static let guide = URL(string: repo + "/blob/main/mobile-app/SIDESTORE.md")!
    static let originalID = "org.geoport.mobile.preview"
    static let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    static let maximumSize = 80 * 1024 * 1024
    let version: String
    let downloadURL: URL
    let minOSVersion: String
    let size: Int
    let sha256: String

    private struct Feed: Decodable {
        struct Entry: Decodable {
            let bundleIdentifier: String
            let versions: [MobileRelease]
        }
        let apps: [Entry]
    }

    static func sideStoreURL(install release: Self? = nil) -> URL {
        var parts = URLComponents()
        parts.scheme = "sidestore"
        parts.host = release == nil ? "source" : "install"
        parts.queryItems = [URLQueryItem(name: "url", value: (release?.downloadURL ?? source).absoluteString)]
        return parts.url!
    }

    static func decode(_ data: Data) throws -> Self {
        // SideStore may change the installed bundle ID. Match the original distribution ID.
        guard data.count <= 256 * 1024,
              let feed = try? JSONDecoder().decode(Feed.self, from: data),
              let app = feed.apps.first(where: { $0.bundleIdentifier == originalID }),
              let release = app.versions.first,
              validVersion(release.version),
              release.minOSVersion.wholeMatch(of: #/[0-9]{1,3}(\.[0-9]{1,3}){0,2}/#) != nil,
              release.downloadURL.absoluteString == "\(repo)/releases/download/v\(release.version)/GeoPort-Mobile-\(release.version).ipa",
              (1...maximumSize).contains(release.size),
              release.sha256.wholeMatch(of: #/[0-9a-f]{64}/#) != nil else { throw DistributionError.invalid }
        return release
    }

    private static func validVersion(_ text: String) -> Bool {
        text.wholeMatch(of: #/[0-9]{1,5}\.[0-9]{1,5}\.[0-9]{1,5}/#) != nil
    }

    func isNewer(than installed: String) -> Bool {
        Self.validVersion(installed) && version.compare(installed, options: .numeric) == .orderedDescending
    }

    func verify(_ data: Data) throws {
        guard data.count == size,
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == sha256 else {
            throw DistributionError.invalid
        }
    }

    static func latest() async throws -> Self {
        let release = try decode(try await fetch(source, limit: 256 * 1024))
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let system = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        guard system.compare(release.minOSVersion, options: .numeric) != .orderedAscending else {
            throw DistributionError.unsupported
        }
        return release
    }

    func ipa() async throws -> Data {
        guard isNewer(than: Self.current) else { throw DistributionError.notNewer }
        let data = try await Self.fetch(downloadURL, limit: size)
        try verify(data)
        return data
    }

    private static func fetch(_ url: URL, limit: Int) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.timeoutIntervalForResource = 55
        config.timeoutIntervalForRequest = 15
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let (file, response) = try await session.download(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.scheme == "https", let host = http.url?.host,
              ["github.com", "release-assets.githubusercontent.com", "objects.githubusercontent.com"].contains(host),
              let bytes = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes <= limit else {
            throw DistributionError.invalid
        }
        return try Data(contentsOf: file)
    }
}
