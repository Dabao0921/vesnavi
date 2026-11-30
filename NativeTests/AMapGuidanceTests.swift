import XCTest
import NavCore

final class AMapGuidanceTests: XCTestCase {
    func testVendorTurnEnumIsMappedWithoutChangingWireProtocol() {
        let expected: [(Int, Maneuver)] = [(1,.depart), (2,.left), (3,.right), (4,.slightLeft),
            (5,.slightRight), (6,.sharpLeft), (7,.sharpRight), (8,.uTurnLeft), (9,.straight),
            (15,.arrive), (19,.uTurnRight), (65,.slightLeft), (66,.slightRight)]
        for (icon, turn) in expected { XCTAssertEqual(AMapGuidance.maneuver(icon: icon), turn) }
    }

    func testUnknownOrWalkingOnlyIconNeverInventsTurn() {
        for icon in [-1, 0, 29, 50, 999] {
            XCTAssertNil(AMapGuidance.state(icon: icon, currentRoad: "", nextRoad: "", distance: 10,
                remaining: 500, seconds: 60, arrived: false, language: .en))
        }
    }

    func testLiveSDKDistancesAndRoadNamesReachExistingNavigationState() throws {
        let state = try XCTUnwrap(AMapGuidance.state(icon: 2, currentRoad: "Road A", nextRoad: "Road B",
            distance: 125, remaining: 2400, seconds: 330, arrived: false, language: .en))
        XCTAssertEqual(state.currentStreetName, "Road A")
        XCTAssertEqual(state.streetName, "Road B")
        XCTAssertEqual(state.distanceToManeuver, 125)
        XCTAssertEqual(state.remainingDistance, 2400)
        XCTAssertEqual(state.remainingDuration, 330)
        XCTAssertNil(state.speedLimit)
        XCTAssertFalse(state.hasArrived)
    }

    func testZeroDistanceIsNotAuthenticationOrArrivalEvidence() throws {
        let state = try XCTUnwrap(AMapGuidance.state(icon: 2, currentRoad: "", nextRoad: "",
            distance: 0, remaining: 0, seconds: 0, arrived: false, language: .en))
        XCTAssertFalse(state.hasArrived)
        XCTAssertEqual(state.maneuver, .left)
    }

    func testArrivalRequiresExplicitSDKArrivalAndClearsRemainingDistance() throws {
        let state = try XCTUnwrap(AMapGuidance.state(icon: 15, currentRoad: "", nextRoad: "",
            distance: 8, remaining: 10, seconds: 2, arrived: true, language: .en))
        XCTAssertTrue(state.hasArrived)
        XCTAssertEqual(state.maneuver, .arrive)
        XCTAssertEqual(state.remainingDistance, 0)
        XCTAssertEqual(state.remainingDuration, 0)
    }

    func testNegativeMeasurementsAreRejected() {
        for values in [(-1,20,10), (10,-1,10), (10,20,-1)] {
            XCTAssertNil(AMapGuidance.state(icon: 2, currentRoad: "", nextRoad: "",
                distance: values.0, remaining: values.1, seconds: values.2, arrived: false, language: .en))
        }
    }

    func testMiniRoundaboutDirectionsUseVendorMeaning() {
        for (icon, angle) in [(21,-90.0),(22,90.0),(23,0.0),(24,180.0),(25,-90.0),(26,90.0)] {
            let state = AMapGuidance.state(icon: icon, currentRoad: "", nextRoad: "",
                distance: 100, remaining: 500, seconds: 60, arrived: false, language: .en)
            XCTAssertEqual(state?.roundaboutTurnDegrees, angle)
        }
    }
}
