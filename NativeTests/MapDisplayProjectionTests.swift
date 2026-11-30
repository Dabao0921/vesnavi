import XCTest
import MapKit
import NavCore

final class MapDisplayProjectionTests: XCTestCase {
    private let source = Coordinate(latitude: 39.9, longitude: 116.4)

    func testPublishedForwardConversionVector() {
        // Generated independently with googollee/eviltransform Python at
        // 03ba58d92dfda57f8a1635f3805483c8fc10bd77; public city reference, not rider data.
        let display = MapDisplayProjection.coordinate(source, countryCode: "CN", enabled: true)
        XCTAssertEqual(display.latitude, 39.901403553615154, accuracy: 0.00000001)
        XCTAssertEqual(display.longitude, 116.40624289061928, accuracy: 0.00000001)
        XCTAssertGreaterThan(Geo.distance(source, display), 400)
    }

    func testCountryGateOptOutAndInvalidOrOutsideCoordinates() {
        for country in [nil, "VN", "HK", "MO", "TW", "US"] as [String?] {
            XCTAssertEqual(MapDisplayProjection.coordinate(source, countryCode: country, enabled: true), source)
        }
        XCTAssertEqual(MapDisplayProjection.coordinate(source, countryCode: "CN", enabled: false), source)
        let outside = Coordinate(latitude: -33.8688, longitude: 151.2093)
        XCTAssertEqual(MapDisplayProjection.coordinate(outside, countryCode: "CN", enabled: true), outside)
        let invalid = Coordinate(latitude: .nan, longitude: 116.4)
        XCTAssertTrue(MapDisplayProjection.coordinate(invalid, countryCode: "CN", enabled: true).latitude.isNaN)
    }

    func testDisplayOverlayChangesWithoutChangingOriginalOrCalculationCoordinates() throws {
        let values = [CLLocationCoordinate2D(latitude: 39.9, longitude: 116.4),
                      CLLocationCoordinate2D(latitude: 39.901, longitude: 116.4)]
        let native = MKPolyline(coordinates: values, count: values.count)
        let geometry = try AppleRouteGeometry(native)
        let original = geometry.coordinates
        let projected = geometry.displayPolyline(countryCode: "CN", alignMainland: true)
        XCTAssertFalse(projected === native)
        XCTAssertEqual(projected.pointCount, native.pointCount)
        XCTAssertEqual(geometry.coordinates, original)
        XCTAssertEqual(AppleRouteGeometry.coordinates(in: native), original)
        let expected = MapDisplayProjection.coordinate(source, countryCode: "CN", enabled: true)
        XCTAssertEqual(projected.points()[0].coordinate.latitude, expected.latitude, accuracy: 0.00000001)
        XCTAssertEqual(projected.points()[0].coordinate.longitude, expected.longitude, accuracy: 0.00000001)
        XCTAssertTrue(geometry.displayPolyline(countryCode: "VN", alignMainland: true) === native)
        XCTAssertTrue(geometry.displayPolyline(countryCode: "CN", alignMainland: false) === native)
    }

    func testRepeatedDisplayBuildsDoNotApplyTheOffsetTwice() throws {
        let values = [CLLocationCoordinate2D(latitude: 39.9, longitude: 116.4),
                      CLLocationCoordinate2D(latitude: 39.901, longitude: 116.4)]
        let geometry = try AppleRouteGeometry(MKPolyline(coordinates: values, count: values.count))
        let first = geometry.displayPolyline(countryCode: "CN", alignMainland: true)
        _ = geometry.displayPolyline(countryCode: "CN", alignMainland: false)
        let second = geometry.displayPolyline(countryCode: "CN", alignMainland: true)
        for index in 0..<first.pointCount {
            XCTAssertEqual(first.points()[index].x, second.points()[index].x)
            XCTAssertEqual(first.points()[index].y, second.points()[index].y)
        }
    }

    func testGPSAndGuidanceRemainInCalculationSpaceAfterDisplayProjection() throws {
        let values = [CLLocationCoordinate2D(latitude: 39.9, longitude: 116.4),
                      CLLocationCoordinate2D(latitude: 39.901, longitude: 116.4),
                      CLLocationCoordinate2D(latitude: 39.901, longitude: 116.402)]
        let geometry = try AppleRouteGeometry(MKPolyline(coordinates: values, count: values.count))
        _ = geometry.displayPolyline(countryCode: "CN", alignMainland: true)
        let route = Route(polyline: geometry.coordinates, steps: [
            RouteStep(maneuver: .depart, streetName: nil, pointIndex: 0),
            RouteStep(maneuver: .right, streetName: nil, pointIndex: 1),
            RouteStep(maneuver: .arrive, streetName: nil, pointIndex: 2),
        ], distance: 280, duration: 60, provider: "synthetic")
        let engine = NavigationEngine(route: route)
        for _ in 0..<3 {
            let state = engine.update(location: source, accuracy: 5)
            XCTAssertFalse(state.isOffRoute)
            XCTAssertEqual(state.maneuver, .right)
            XCTAssertEqual(state.distanceToManeuver, 111, accuracy: 2)
        }
    }
}
