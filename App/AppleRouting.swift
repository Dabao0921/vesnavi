import MapKit
import NavCore

/// Keep search, directions and the displayed geometry in MapKit. No guessed coordinate offsets
/// and no silent fallback to an unrelated routing service if Apple directions fails.
@MainActor
enum AppleRouting {
    /// One snapshot keeps the native display route paired with the navigation calculation route.
    struct Result {
        let native: MKRoute
        let navigation: Route
        let geometry: AppleRouteGeometry
        let countryCode: String?
    }

    static func route(from: Coordinate, to destination: MKMapItem) async throws -> Result {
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
        let geometry = try AppleRouteGeometry(result.polyline)
        let points = geometry.coordinates
        guard result.distance.isFinite, result.distance >= 0,
              result.expectedTravelTime.isFinite, result.expectedTravelTime >= 0 else {
            throw RoutingError.invalidResponse
        }

        var steps = [RouteStep(maneuver: .depart, streetName: nil, pointIndex: 0)]
        var cursor = 0
        var traveled = 0.0
        for step in result.steps {
            guard step.distance.isFinite, step.distance >= 0 else { throw RoutingError.invalidResponse }
            defer { traveled += step.distance }
            guard let start = AppleRouteGeometry.coordinates(in: step.polyline).first else { continue }
            guard let index = RouteAnnotator.stepIndex(at: start, polyline: points, minimumIndex: cursor,
                                                       expectedDistance: traveled) else {
                throw RoutingError.invalidResponse
            }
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
        let navigation = RouteAnnotator.annotateRoundabouts(Route(polyline: points, steps: steps,
            distance: result.distance, duration: result.expectedTravelTime, provider: "Apple Maps"))
        let country = await countryCode(for: destination)
        try Task.checkCancellation()
        return Result(native: result, navigation: navigation, geometry: geometry, countryCode: country)
    }

    private static var cachedCountry: (coordinate: Coordinate, code: String)?

    private static func countryCode(for destination: MKMapItem) async -> String? {
        if let code = destination.placemark.isoCountryCode, !code.isEmpty { return code.uppercased() }
        // Saved places recreate MKMapItems with coordinates only; resolve their country once.
        let coordinate = Coordinate(destination.placemark.coordinate)
        if let cachedCountry, cachedCountry.coordinate == coordinate { return cachedCountry.code }
        let geocoder = CLGeocoder()
        let placemarks = try? await withTaskCancellationHandler {
            try await geocoder.reverseGeocodeLocation(CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude))
        } onCancel: { geocoder.cancelGeocode() }
        guard let code = placemarks?.first?.isoCountryCode?.uppercased(), !code.isEmpty else { return nil }
        cachedCountry = (coordinate, code)
        return code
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
