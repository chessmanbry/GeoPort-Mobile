import Foundation
import UniformTypeIdentifiers
import Combine
import idevice

@MainActor
final class PairingStore: ObservableObject {
    @Published private(set) var hasPairingFile = false
    @Published var lastError: String?
    static let supportedTypes: [UTType] = [.data, .propertyList, .xml]
    private static let limit = 64 * 1024
    private let directory = URL.applicationSupportDirectory.appending(path: "Pairing", directoryHint: .isDirectory)
    private var pairingURL: URL { directory.appending(path: "rp_pairing_file.plist") }

    init() { refresh() }

    func refresh() {
        hasPairingFile = false
        guard FileManager.default.fileExists(atPath: pairingURL.path) else { return }
        do {
            try protectDirectory()
            try FileManager.default.setAttributes([
                .protectionKey: FileProtectionType.complete, .posixPermissions: 0o600
            ], ofItemAtPath: pairingURL.path)
            try validate(read(pairingURL))
            hasPairingFile = true
            lastError = nil
        } catch { lastError = "無法讀取配對資料，請解鎖手機或重新匯入。" }
    }

    private func protectDirectory() throws {
        var folder = directory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try folder.setResourceValues(flags)
        try FileManager.default.setAttributes([
            .protectionKey: FileProtectionType.complete, .posixPermissions: 0o700
        ], ofItemAtPath: folder.path)
    }

    private func read(_ url: URL) throws -> Data {
        guard url.isFileURL else { throw PairingImportError() }
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true,
              let size = info.fileSize, (1...Self.limit).contains(size) else { throw PairingImportError() }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let data = try file.read(upToCount: Self.limit + 1), data.count == size else {
            throw PairingImportError()
        }
        return data
    }

    private func validate(_ data: Data) throws {
        guard (1...Self.limit).contains(data.count),
              let object = try? PropertyListSerialization.propertyList(from: data, format: nil),
              object is [String: Any] else { throw PairingImportError() }
        // Require the same RPPairing schema that the device transport will consume.
        var handle: OpaquePointer?
        let error = data.withUnsafeBytes { bytes in
            rp_pairing_file_from_bytes(bytes.bindMemory(to: UInt8.self).baseAddress, UInt(bytes.count), &handle)
        }
        if let error {
            idevice_error_free(error)
            throw PairingImportError()
        }
        guard let handle else { throw PairingImportError() }
        rp_pairing_file_free(handle)
    }

    func importPairing(from sourceURL: URL) throws {
        let accessing = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessing { sourceURL.stopAccessingSecurityScopedResource() } }
        try installPairingData(read(sourceURL))
    }

    func installPairingData(_ data: Data) throws {
        try validate(data)
        try protectDirectory()
        try data.write(to: pairingURL, options: [.atomic, .completeFileProtection])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: pairingURL.path)
        hasPairingFile = true
        lastError = nil
    }

    func removePairing() throws {
        if FileManager.default.fileExists(atPath: pairingURL.path) {
            try FileManager.default.removeItem(at: pairingURL)
        }
        hasPairingFile = false
    }

    var output: LocationOutput? {
        guard hasPairingFile else { return nil }
        let path = pairingURL.path, ip = TunnelConfig.targetIP
        return LocationOutput(send: { point in
            try await Task.detached(priority: .userInitiated) {
                try LocationEngine.set(latitude: point.latitude, longitude: point.longitude,
                                       pairingPath: path, deviceIP: ip).get()
            }.value
        }, clear: {
            try await Task.detached(priority: .userInitiated) {
                try LocationEngine.clear(pairingPath: path, deviceIP: ip).get()
            }.value
        })
    }
}

struct PairingImportError: LocalizedError {
    var errorDescription: String? { "無效的配對檔。請選擇完整的 RPPairing plist（上限 64 KB）。" }
}
