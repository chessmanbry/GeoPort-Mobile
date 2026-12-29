import CoreLocation
import Foundation
import MapKit

enum TravelMode: String, CaseIterable, Identifiable {
    case walk, run, cycle, drive

    var id: String { rawValue }

    var title: String {
        switch self {
        case .walk: return "步行"
        case .run: return "跑步"
        case .cycle: return "單車"
        case .drive: return "開車"
        }
    }

    var icon: String {
        switch self {
        case .walk: return "figure.walk"
        case .run: return "figure.run"
        case .cycle: return "bicycle"
        case .drive: return "car.fill"
        }
    }

    /// Metres per second.
    var baseSpeed: CLLocationSpeed {
        switch self {
        case .walk: return 5.0 / 3.6
        case .run: return 3.3
        case .cycle: return 15.0 / 3.6
        case .drive: return 13.4
        }
    }

    var mkTransportType: MKDirectionsTransportType {
        switch self {
        case .walk, .run: return .walking
        case .cycle: return .cycling
        case .drive: return .automobile
        }
    }
}

/// Retain the geometry, not one allocated point per second of travel.
struct RoutePlan {
    let points: [CLLocationCoordinate2D]
    private let distances: [Double]
    var length: Double { distances.last ?? 0 }

    init?(_ path: [CLLocationCoordinate2D]) {
        guard let first = path.first, CLLocationCoordinate2DIsValid(first) else { return nil }
        var points = [first]
        var distances = [0.0]
        var last = CLLocation(latitude: first.latitude, longitude: first.longitude)
        for point in path.dropFirst() {
            guard CLLocationCoordinate2DIsValid(point) else { return nil }
            let location = CLLocation(latitude: point.latitude, longitude: point.longitude)
            let metres = location.distance(from: last)
            guard metres.isFinite else { return nil }
            if metres == 0 { continue }
            points.append(point)
            distances.append(distances[distances.count - 1] + metres)
            last = location
        }
        guard points.count > 1 else { return nil }
        self.points = points
        self.distances = distances
    }

    func position(at metres: Double) -> CLLocationCoordinate2D {
        guard metres > 0 else { return points[0] }
        guard metres < length else { return points[points.count - 1] }
        var low = 0, high = points.count - 1
        while high - low > 1 {
            let middle = (low + high) / 2
            if distances[middle] <= metres { low = middle } else { high = middle }
        }
        let fraction = (metres - distances[low]) / (distances[high] - distances[low])
        let a = points[low], b = points[high]
        var delta = b.longitude - a.longitude
        if abs(delta) > 180 { delta += delta > 0 ? -360 : 360 }
        var longitude = a.longitude + fraction * delta
        if abs(longitude) > 180 { longitude += longitude > 0 ? -360 : 360 }
        return .init(latitude: a.latitude + fraction * (b.latitude - a.latitude), longitude: longitude)
    }
}

enum RouteBuilder {
    static func roadRoute(
        from start: CLLocationCoordinate2D,
        to end: CLLocationCoordinate2D,
        mode: TravelMode
    ) async throws -> [CLLocationCoordinate2D] {
        let request = MKDirections.Request()
        if #available(iOS 26, macOS 26, *) {
            request.source = MKMapItem(location: .init(latitude: start.latitude, longitude: start.longitude), address: nil)
            request.destination = MKMapItem(location: .init(latitude: end.latitude, longitude: end.longitude), address: nil)
        } else {
            request.source = MKMapItem(placemark: MKPlacemark(coordinate: start))
            request.destination = MKMapItem(placemark: MKPlacemark(coordinate: end))
        }
        request.transportType = mode.mkTransportType
        request.requestsAlternateRoutes = false

        let directions = MKDirections(request: request)
        let response = try await withTaskCancellationHandler {
            try await directions.calculate()
        } onCancel: {
            directions.cancel()
        }
        try Task.checkCancellation()
        guard let route = response.routes.first, route.polyline.pointCount > 1 else {
            throw MKError(.directionsNotFound)
        }
        var coords = [CLLocationCoordinate2D](repeating: .init(), count: route.polyline.pointCount)
        route.polyline.getCoordinates(&coords, range: NSRange(location: 0, length: coords.count))
        // MapKit can snap to a road. Keep the actual pins as the first and last fixes.
        return [start] + coords + [end]
    }
}

#if !ROUTES_ONLY
enum GPXCodec {
    static func parse(_ url: URL) throws -> [CLLocationCoordinate2D] {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        let text = String(decoding: data, as: UTF8.self)
        var coords: [CLLocationCoordinate2D] = []
        let pattern = #"lat="([^"]+)"[^>]*lon="([^"]+)""#
        let regex = try NSRegularExpression(pattern: pattern)
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        regex.enumerateMatches(in: text, range: range) { match, _, _ in
            guard let match,
                  let latR = Range(match.range(at: 1), in: text),
                  let lonR = Range(match.range(at: 2), in: text),
                  let lat = Double(text[latR]),
                  let lon = Double(text[lonR]) else { return }
            coords.append(CLLocationCoordinate2D(latitude: lat, longitude: lon))
        }
        // Also support lon before lat
        if coords.isEmpty {
            let alt = #"lon="([^"]+)"[^>]*lat="([^"]+)""#
            let altRegex = try NSRegularExpression(pattern: alt)
            altRegex.enumerateMatches(in: text, range: range) { match, _, _ in
                guard let match,
                      let lonR = Range(match.range(at: 1), in: text),
                      let latR = Range(match.range(at: 2), in: text),
                      let lon = Double(text[lonR]),
                      let lat = Double(text[latR]) else { return }
                coords.append(CLLocationCoordinate2D(latitude: lat, longitude: lon))
            }
        }
        guard !coords.isEmpty else {
            throw NSError(domain: "Locus", code: 2, userInfo: [NSLocalizedDescriptionKey: "No track points found in GPX"])
        }
        return coords
    }

    static func export(_ coordinates: [CLLocationCoordinate2D], name: String = "Locus Route") -> String {
        var body = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="Locus" xmlns="http://www.topografix.com/GPX/1/1">
          <trk>
            <name>\(name)</name>
            <trkseg>

        """
        for c in coordinates {
            body += String(format: "      <trkpt lat=\"%.6f\" lon=\"%.6f\"></trkpt>\n", c.latitude, c.longitude)
        }
        body += """
            </trkseg>
          </trk>
        </gpx>
        """
        return body
    }
}

#endif
