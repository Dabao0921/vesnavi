import XCTest
import MapKit
import NavCore

final class AppleRouteGeometryTests: XCTestCase {
    // Public, synthetic geometry; these are not the rider's coordinates or a captured route.
    private let positions = [
        CLLocationCoordinate2D(latitude: 39.90, longitude: 116.40),
        CLLocationCoordinate2D(latitude: 39.901, longitude: 116.40),
        CLLocationCoordinate2D(latitude: 39.901, longitude: 116.402),
    ]

    func testRetainsOriginalOverlayAndPointOrderWithoutMutatingIt() throws {
        let original = MKPolyline(coordinates: positions, count: positions.count)
        let before = (0..<original.pointCount).map { original.points()[$0] }
        let geometry = try AppleRouteGeometry(original)
        XCTAssertTrue(geometry.polyline === original, "Do not recreate the native overlay from coordinates")
        XCTAssertEqual(geometry.coordinates.count, positions.count)
        for index in positions.indices {
            XCTAssertEqual(geometry.coordinates[index].latitude, positions[index].latitude, accuracy: 0.0000001)
            XCTAssertEqual(geometry.coordinates[index].longitude, positions[index].longitude, accuracy: 0.0000001)
            XCTAssertEqual(original.points()[index].x, before[index].x)
            XCTAssertEqual(original.points()[index].y, before[index].y)
        }
    }

    func testUsesSDKCoordinateAccessorRatherThanRawProjectionDecode() throws {
        let original = DecoderFixturePolyline(coordinates: positions)
        let geometry = try AppleRouteGeometry(original)
        XCTAssertTrue(geometry.polyline === original)
        XCTAssertEqual(original.coordinateReads, 1)
        XCTAssertGreaterThan(geometry.decoderDifferenceMeters, 500)
        for index in positions.indices {
            XCTAssertEqual(geometry.coordinates[index].latitude, positions[index].latitude)
            XCTAssertEqual(geometry.coordinates[index].longitude, positions[index].longitude)
        }
        // The synthetic difference is logged only; it must never be added to the decoded values.
        XCTAssertEqual(original.points()[0].coordinate.latitude, positions[0].latitude + 0.01, accuracy: 0.0000001)
    }

    func testNavigationUsesSameDecodedCoordinatesAsLocationFixes() throws {
        let geometry = try AppleRouteGeometry(DecoderFixturePolyline(coordinates: positions))
        let route = Route(polyline: geometry.coordinates, steps: [
            RouteStep(maneuver: .depart, streetName: nil, pointIndex: 0),
            RouteStep(maneuver: .right, streetName: nil, pointIndex: 1),
            RouteStep(maneuver: .arrive, streetName: nil, pointIndex: 2),
        ], distance: 280, duration: 60, provider: "synthetic")
        let engine = NavigationEngine(route: route)
        let here = Coordinate(latitude: positions[0].latitude, longitude: positions[0].longitude)
        for _ in 0..<3 {
            let state = engine.update(location: here, accuracy: 5)
            XCTAssertFalse(state.isOffRoute)
            XCTAssertEqual(state.maneuver, .right)
            XCTAssertEqual(state.distanceToManeuver, 111, accuracy: 2)
        }
    }

    func testRejectsEmptyAndInvalidCoordinateGeometry() {
        XCTAssertThrowsError(try AppleRouteGeometry(DecoderFixturePolyline(coordinates: [])))
        XCTAssertThrowsError(try AppleRouteGeometry(DecoderFixturePolyline(coordinates: [positions[0]])))
        XCTAssertThrowsError(try AppleRouteGeometry(DecoderFixturePolyline(coordinates: [
            positions[0], CLLocationCoordinate2D(latitude: 91, longitude: 116),
        ])))
    }

    func testStepReadsPreserveZeroAndSinglePointShapes() {
        XCTAssertEqual(AppleRouteGeometry.coordinates(in: DecoderFixturePolyline(coordinates: [])).count, 0)
        let result = AppleRouteGeometry.coordinates(in: DecoderFixturePolyline(coordinates: [positions[0]]))
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.latitude, positions[0].latitude)
    }
}

/// Synthetic SDK boundary: raw projected points deliberately differ from the coordinate accessor.
/// This does NOT model/claim Apple's real mainland datum behavior or implement GCJ conversion.
private final class DecoderFixturePolyline: MKPolyline {
    private let values: [CLLocationCoordinate2D]
    private let storage: UnsafeMutablePointer<MKMapPoint>
    private(set) var coordinateReads = 0

    init(coordinates: [CLLocationCoordinate2D]) {
        values = coordinates
        storage = .allocate(capacity: max(1, coordinates.count))
        for (index, coordinate) in coordinates.enumerated() {
            // A deliberately different frame for testing the accessor contract, not a real offset.
            storage.advanced(by: index).initialize(to: MKMapPoint(CLLocationCoordinate2D(
                latitude: min(85, coordinate.latitude + 0.01), longitude: coordinate.longitude + 0.02)))
        }
        super.init()
    }

    override var pointCount: Int { values.count }
    override func points() -> UnsafeMutablePointer<MKMapPoint> { storage }
    override func getCoordinates(_ coords: UnsafeMutablePointer<CLLocationCoordinate2D>, range: NSRange) {
        coordinateReads += 1
        for index in 0..<range.length { coords[index] = values[range.location + index] }
    }

    deinit {
        storage.deinitialize(count: values.count)
        storage.deallocate()
    }
}
