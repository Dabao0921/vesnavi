import XCTest
@testable import NavCore

final class AppleNavigationTests: XCTestCase {
    func testStepMappingDoesNotMistakeRevisitedJunctionForDeparture() {
        let points = [Fixtures.p0, Fixtures.p1, Fixtures.p2, Fixtures.p0, Fixtures.p4]
        let cumulative = Geo.cumulativeDistances(points)
        XCTAssertEqual(RouteAnnotator.stepIndex(at: Fixtures.p0, polyline: points, minimumIndex: 0, expectedDistance: 0), 0)
        XCTAssertEqual(RouteAnnotator.stepIndex(at: Fixtures.p0, polyline: points, minimumIndex: 0, expectedDistance: cumulative[3]), 3)
        XCTAssertEqual(RouteAnnotator.stepIndex(at: Fixtures.p0, polyline: points, minimumIndex: 1, expectedDistance: 0), 3)
    }

    func testStepMappingRejectsUnrelatedGeometryOrInvalidCursor() {
        XCTAssertNil(RouteAnnotator.stepIndex(at: Fixtures.p4, polyline: [Fixtures.p0, Fixtures.p1], minimumIndex: 0, expectedDistance: 0))
        XCTAssertNil(RouteAnnotator.stepIndex(at: Fixtures.p0, polyline: [], minimumIndex: 0, expectedDistance: 0))
        XCTAssertNil(RouteAnnotator.stepIndex(at: Fixtures.p0, polyline: [Fixtures.p0], minimumIndex: -1, expectedDistance: 0))
    }

    func testFreshFixBoundaries() {
        XCTAssertTrue(LocationFixPolicy.isUsable(accuracy: 5, age: 0))
        XCTAssertTrue(LocationFixPolicy.isUsable(accuracy: 50, age: 5))
        for (accuracy, age) in [(100.0, 0.0), (5, 30), (-1, 0), (5, -2), (.nan, 0), (5, .infinity)] {
            XCTAssertFalse(LocationFixPolicy.isUsable(accuracy: accuracy, age: age))
        }
    }

    func testAppleWrittenTurnsAndRoadNames() {
        let cases: [(String, Double, Maneuver)] = [
            ("向左转，进入示例路", 0, .left),
            ("向右急转", 0, .sharpRight),
            ("靠右行驶", 0, .keepRight),
            ("Turn right onto Left Road", 0, .right),
            ("Bear left onto Test Road", 0, .slightLeft),
            ("Make a U-turn", -170, .uTurnLeft),
            ("掉头", 170, .uTurnRight),
            ("在环岛处驶出", 0, .roundabout(exit: nil)),
            ("At the roundabout, take the second exit", 0, .roundabout(exit: nil)),
            ("右转进入环岛路", 90, .right),
            ("Rẽ phải vào đường thử", 0, .right),
            ("Other language", -90, .left),
            ("Continue", 0, .straight),
        ]
        for (text, angle, expected) in cases {
            XCTAssertEqual(TurnInstruction.maneuver(text, turnDegrees: angle), expected, text)
        }
    }

    func testNativeInstructionPreservedWithoutPretendingItIsAStreetName() {
        var route = Fixtures.lRoute
        route.steps[1].instruction = "向右转，进入示例路"
        route.steps[1].streetName = nil
        let state = NavigationEngine(route: route).update(location: Fixtures.p0)
        XCTAssertEqual(state.instruction, "向右转，进入示例路")
        XCTAssertNil(state.streetName)
        XCTAssertEqual(state.maneuver, .right)
        XCTAssertEqual(state.distanceToManeuver, 222, accuracy: 3)
    }

    func testOffRouteFixKeepsLastProjectionInsteadOfJumpingBackToSegmentStart() {
        let engine = NavigationEngine(route: Fixtures.lRoute)
        let good = engine.update(location: Coordinate(latitude: 10.7718, longitude: 106.7000))
        let bad = engine.update(location: Coordinate(latitude: 10.7718, longitude: 106.7050))
        XCTAssertEqual(bad.remainingDistance, good.remainingDistance, accuracy: 0.1)
        XCTAssertNil(bad.snappedPosition)
    }

    func testOffRouteAtShortRouteDoesNotFalselyArriveBeforeThirdFix() {
        let start = Fixtures.p0
        let end = Coordinate(latitude: start.latitude + 0.0001, longitude: start.longitude)
        let route = Route(polyline: [start, end], steps: [RouteStep(maneuver: .arrive, streetName: nil, pointIndex: 1)],
                          distance: 11, duration: 10, provider: "fixture")
        let state = NavigationEngine(route: route).update(location: Fixtures.p4)
        XCTAssertFalse(state.hasArrived)
        XCTAssertNil(state.snappedPosition)
    }
}
