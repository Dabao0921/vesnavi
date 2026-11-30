package com.nxnson.vesnavi.navcore

import kotlin.test.*

class AppleNavigationTest {
    @Test fun stepMappingDoesNotMistakeRevisitedJunctionForDeparture() {
        val points = listOf(Fixtures.p0, Fixtures.p1, Fixtures.p2, Fixtures.p0, Fixtures.p4)
        val cumulative = Geo.cumulativeDistances(points)
        assertEquals(0, RouteAnnotator.stepIndex(Fixtures.p0, points, 0, 0.0))
        assertEquals(3, RouteAnnotator.stepIndex(Fixtures.p0, points, 0, cumulative[3]))
        assertEquals(3, RouteAnnotator.stepIndex(Fixtures.p0, points, 1, 0.0))
    }

    @Test fun stepMappingRejectsUnrelatedGeometryOrInvalidCursor() {
        assertNull(RouteAnnotator.stepIndex(Fixtures.p4, listOf(Fixtures.p0, Fixtures.p1), 0, 0.0))
        assertNull(RouteAnnotator.stepIndex(Fixtures.p0, emptyList(), 0, 0.0))
        assertNull(RouteAnnotator.stepIndex(Fixtures.p0, listOf(Fixtures.p0), -1, 0.0))
    }

    @Test fun freshFixBoundaries() {
        assertTrue(LocationFixPolicy.isUsable(5.0, 0.0))
        assertTrue(LocationFixPolicy.isUsable(50.0, 5.0))
        listOf(100.0 to 0.0, 5.0 to 30.0, -1.0 to 0.0, 5.0 to -2.0,
            Double.NaN to 0.0, 5.0 to Double.POSITIVE_INFINITY).forEach { (accuracy, age) ->
            assertFalse(LocationFixPolicy.isUsable(accuracy, age))
        }
    }

    @Test fun appleWrittenTurnsAndRoadNames() {
        val cases = listOf(
            Triple("向左转，进入示例路", 0.0, Maneuver.Left),
            Triple("向右急转", 0.0, Maneuver.SharpRight),
            Triple("靠右行驶", 0.0, Maneuver.KeepRight),
            Triple("Turn right onto Left Road", 0.0, Maneuver.Right),
            Triple("Bear left onto Test Road", 0.0, Maneuver.SlightLeft),
            Triple("Make a U-turn", -170.0, Maneuver.UTurnLeft),
            Triple("掉头", 170.0, Maneuver.UTurnRight),
            Triple("在环岛处驶出", 0.0, Maneuver.Roundabout(null)),
            Triple("At the roundabout, take the second exit", 0.0, Maneuver.Roundabout(null)),
            Triple("右转进入环岛路", 90.0, Maneuver.Right),
            Triple("Rẽ phải vào đường thử", 0.0, Maneuver.Right),
            Triple("Other language", -90.0, Maneuver.Left),
            Triple("Continue", 0.0, Maneuver.Straight),
        )
        cases.forEach { (text, angle, expected) -> assertEquals(expected, TurnInstruction.maneuver(text, angle), text) }
    }

    @Test fun nativeInstructionPreserved() {
        val steps = Fixtures.lRoute.steps.toMutableList()
        steps[1] = steps[1].copy(streetName = null, instruction = "向右转，进入示例路")
        val state = NavigationEngine(Fixtures.lRoute.copy(steps = steps)).update(Fixtures.p0)
        assertEquals("向右转，进入示例路", state.instruction)
        assertNull(state.streetName)
        assertEquals(Maneuver.Right, state.maneuver)
        assertEquals(222.0, state.distanceToManeuver, 3.0)
    }

    @Test fun offRouteKeepsLastProjection() {
        val engine = NavigationEngine(Fixtures.lRoute)
        val good = engine.update(Coordinate(10.7718, 106.7000))
        val bad = engine.update(Coordinate(10.7718, 106.7050))
        assertEquals(good.remainingDistance, bad.remainingDistance, 0.1)
        assertNull(bad.snappedPosition)
    }

    @Test fun offRouteShortRouteDoesNotFalselyArrive() {
        val start = Fixtures.p0
        val end = Coordinate(start.latitude + 0.0001, start.longitude)
        val route = Route(listOf(start, end), listOf(RouteStep(Maneuver.Arrive, null, 1)), 11.0, 10.0, "fixture")
        val state = NavigationEngine(route).update(Fixtures.p4)
        assertFalse(state.hasArrived)
        assertNull(state.snappedPosition)
    }
}
