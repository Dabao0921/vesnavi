import MapKit
import NavCore

/// The original overlay and SDK-decoded coordinates have different jobs. Retain the overlay for
/// display; use MKMultiPoint's coordinate accessor for navigation, not a manual projection decode.
struct AppleRouteGeometry {
    let polyline: MKPolyline
    let coordinates: [Coordinate]
    /// Diagnostic only: difference between SDK coordinates and a raw map-point projection decode.
    /// It does not identify a datum, and must never be applied as an automatic correction.
    let decoderDifferenceMeters: Double

    init(_ polyline: MKPolyline) throws {
        let decoded = Self.coordinates(in: polyline)
        guard decoded.count >= 2, decoded.allSatisfy({
            CLLocationCoordinate2DIsValid(CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude))
        }) else { throw RoutingError.invalidResponse }
        self.polyline = polyline
        coordinates = decoded
        let raw = polyline.points()
        let samples = Set([0, decoded.count / 2, decoded.count - 1])
        decoderDifferenceMeters = samples.map { index in
            let coord = CLLocationCoordinate2D(latitude: decoded[index].latitude, longitude: decoded[index].longitude)
            return raw[index].distance(to: MKMapPoint(coord))
        }.max() ?? 0
    }

    static func coordinates(in polyline: MKPolyline) -> [Coordinate] {
        let count = polyline.pointCount
        guard count > 0 else { return [] }
        var values = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: count)
        polyline.getCoordinates(&values, range: NSRange(location: 0, length: count))
        return values.map { Coordinate(latitude: $0.latitude, longitude: $0.longitude) }
    }

    /// Always project from the immutable calculation coordinates, never from a previous display
    /// overlay. This prevents repeated planning/settings changes from adding a second offset.
    func displayPolyline(countryCode: String?, alignMainland: Bool) -> MKPolyline {
        guard MapDisplayProjection.applies(countryCode: countryCode, enabled: alignMainland) else { return polyline }
        let points = coordinates.map { point in
            let display = MapDisplayProjection.coordinate(point, countryCode: countryCode, enabled: alignMainland)
            return MKMapPoint(CLLocationCoordinate2D(latitude: display.latitude, longitude: display.longitude))
        }
        return MKPolyline(points: points, count: points.count)
    }
}
