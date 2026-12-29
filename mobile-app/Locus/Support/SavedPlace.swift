import CoreLocation
import Foundation

struct SavedPlace: Identifiable, Codable, Equatable {
    var id: String { String(format: "%.6f,%.6f", latitude, longitude) }
    var name: String
    var latitude: Double
    var longitude: Double

    var coordinate: CLLocationCoordinate2D {
        .init(latitude: latitude, longitude: longitude)
    }

    var label: String {
        name.isEmpty ? String(format: "%.5f, %.5f", latitude, longitude) : name
    }

    static func parse(_ text: String) -> SavedPlace? {
        let parts = text.replacingOccurrences(of: "，", with: ",")
            .split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let lat = Double(parts[0].trimmingCharacters(in: .whitespaces)),
              let lon = Double(parts[1].trimmingCharacters(in: .whitespaces)),
              CLLocationCoordinate2DIsValid(.init(latitude: lat, longitude: lon)) else { return nil }
        return SavedPlace(name: "", latitude: lat, longitude: lon)
    }
}

struct PlaceStorage {
    enum List: String { case favorites = "locus.favorites", recents = "locus.recents" }

    var directory = URL.applicationSupportDirectory.appending(path: "Places", directoryHint: .isDirectory)
    var defaults = UserDefaults.standard

    func read(_ list: List) throws -> [SavedPlace] {
        let file = directory.appending(path: list.rawValue)
        let legacy = !FileManager.default.fileExists(atPath: file.path)
        let data: Data
        if legacy {
            guard let old = defaults.data(forKey: list.rawValue) else { return [] }
            data = old
        } else {
            data = try Data(contentsOf: file)
        }
        var seen = Set<String>()
        let places = try JSONDecoder().decode([SavedPlace].self, from: data).filter {
            CLLocationCoordinate2DIsValid($0.coordinate) && seen.insert($0.id).inserted
        }
        if legacy { try write(places, to: list) }
        return places
    }

    func write(_ places: [SavedPlace], to list: List) throws {
        var folder = directory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #if os(iOS)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        #endif
        let file = folder.appending(path: list.rawValue)
        try JSONEncoder().encode(places).write(to: file, options: [.atomic, .completeFileProtection])
        // Only remove the legacy copy once the protected write has succeeded.
        defaults.removeObject(forKey: list.rawValue)
    }
}
