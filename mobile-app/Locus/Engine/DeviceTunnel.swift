import Foundation

enum TunnelConfig {
    static let defaultIP = "10.7.0.1"
    private static let defaultsKey = "locus.targetDeviceIP"

    static func isPrivateAddress(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        let octets = parts.compactMap { UInt8($0) }
        guard octets.count == 4, octets.map(String.init).joined(separator: ".") == value else { return false }
        return octets[0] == 10 || (octets[0] == 172 && (16...31).contains(octets[1]))
            || (octets[0] == 192 && octets[1] == 168)
    }

    static var targetIP: String {
        guard let value = UserDefaults.standard.string(forKey: defaultsKey),
              isPrivateAddress(value) else { return defaultIP }
        return value
    }

    static func setTargetIP(_ value: String) -> Bool {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isPrivateAddress(value) else { return false }
        UserDefaults.standard.set(value, forKey: defaultsKey)
        return true
    }
}
