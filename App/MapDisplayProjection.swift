import Foundation
import NavCore

/// Display only. CoreLocation fixes, route steps, distances and BLE payload builders must not
/// consume the projected values. Country gating avoids treating Vietnam/nearby countries as China.
enum MapDisplayProjection {
    static func applies(countryCode: String?, enabled: Bool) -> Bool {
        enabled && countryCode?.uppercased() == "CN"
    }

    static func coordinate(_ wgs84: Coordinate, countryCode: String?, enabled: Bool) -> Coordinate {
        guard applies(countryCode: countryCode, enabled: enabled),
              wgs84.latitude.isFinite, wgs84.longitude.isFinite,
              (0.8293...55.8271).contains(wgs84.latitude),
              (72.004...137.8347).contains(wgs84.longitude) else { return wgs84 }
        let delta = offset(latitude: wgs84.latitude, longitude: wgs84.longitude)
        return Coordinate(latitude: wgs84.latitude + delta.latitude, longitude: wgs84.longitude + delta.longitude)
    }

    // Adapted from googollee/eviltransform (BSD-2-Clause); attribution and full license are
    // distributed in ThirdPartyNotices.txt. This is a published approximation, not Apple's API
    // contract or a replacement for verifying alignment on the actual mainland map provider.
    private static func offset(latitude: Double, longitude: Double) -> (latitude: Double, longitude: Double) {
        let x = longitude - 105, y = latitude - 35
        let xy = x * y, root = sqrt(abs(x))
        let xp = x * Double.pi, yp = y * Double.pi
        let common = 20 * sin(6 * xp) + 20 * sin(2 * xp)
        var dLat = common + 20 * sin(yp) + 40 * sin(yp / 3)
        var dLon = common + 20 * sin(xp) + 40 * sin(xp / 3)
        dLat += 160 * sin(yp / 12) + 320 * sin(yp / 30)
        dLon += 150 * sin(xp / 12) + 300 * sin(xp / 30)
        dLat = dLat * 2 / 3 - 100 + 2 * x + 3 * y + 0.2 * y * y + 0.1 * xy + 0.2 * root
        dLon = dLon * 2 / 3 + 300 + x + 2 * y + 0.1 * x * x + 0.1 * xy + 0.1 * root
        let eccentricity = 0.00669342162296594323, radius = 6_378_137.0
        let radians = latitude * Double.pi / 180
        let magic = 1 - eccentricity * pow(sin(radians), 2)
        let squareRoot = sqrt(magic)
        return (dLat * 180 / ((radius * (1 - eccentricity)) / (magic * squareRoot) * Double.pi),
                dLon * 180 / (radius / squareRoot * cos(radians) * Double.pi))
    }
}
