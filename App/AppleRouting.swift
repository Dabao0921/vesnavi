import MapKit
import NavCore

/// Keep search, directions and the displayed geometry in MapKit. No guessed coordinate offsets
/// and no silent fallback to an unrelated routing service if Apple directions fails.
@MainActor
enum AppleRouting {
    static func route(from: Coordinate, to destination: MKMapItem) async throws -> Route {
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: from.clCoordinate))
        request.destination = destination
        request.transportType = .automobile
        request.highwayPreference = .avoid
        request.tollPreference = .avoid
        request.requestsAlternateRoutes = false
        request.departureDate = Date()
        let directions = MKDirections(request: request)
        let response = try await withTaskCancellationHandler {
            try await directions.calculate()
        } onCancel: {
            directions.cancel()
        }
        try Task.checkCancellation()
        guard let result = response.routes.first else { throw RoutingError.noRoute }
        let points = coordinates(result.polyline)
        guard points.count >= 2 else { throw RoutingError.invalidResponse }

        var steps = [RouteStep(maneuver: .depart, streetName: nil, pointIndex: 0)]
        var cursor = 0
        for step in result.steps {
            guard let start = coordinates(step.polyline).first else { continue }
            // Ordered lookup matters when a route visits an intersection more than once.
            let index = (cursor..<points.count).min {
                Geo.distance(points[$0], start) < Geo.distance(points[$1], start)
            } ?? cursor
            guard Geo.distance(points[index], start) <= 10 else { throw RoutingError.invalidResponse }
            cursor = index
            guard index > 0, index < points.count - 1, !step.instructions.isEmpty else { continue }
            let before = probe(points, at: index, forward: false)
            let after = probe(points, at: index, forward: true)
            let turn = Geo.turn(from: Geo.bearing(before, points[index]),
                                to: Geo.bearing(points[index], after))
            steps.append(RouteStep(maneuver: TurnInstruction.maneuver(step.instructions, turnDegrees: turn),
                                   streetName: nil, pointIndex: index, instruction: step.instructions))
        }
        steps.append(RouteStep(maneuver: .arrive, streetName: nil, pointIndex: points.count - 1))
        return RouteAnnotator.annotateRoundabouts(Route(polyline: points, steps: steps,
            distance: result.distance, duration: result.expectedTravelTime, provider: "Apple Maps"))
    }

    private static func coordinates(_ line: MKPolyline) -> [Coordinate] {
        let points = line.points()
        return (0..<line.pointCount).map { Coordinate(points[$0].coordinate) }
    }

    private static func probe(_ points: [Coordinate], at index: Int, forward: Bool) -> Coordinate {
        var i = index
        var distance = 0.0
        while forward ? i < points.count - 1 : i > 0 {
            let next = forward ? i + 1 : i - 1
            distance += Geo.distance(points[i], points[next])
            i = next
            if distance >= 15 { break }
        }
        return points[i]
    }
}
