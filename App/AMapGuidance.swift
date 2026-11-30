import Foundation
import NavCore

/// Public AMapNaviIconType values from the official 11.3.300 header. These are SDK values,
/// not scooter opcodes; the existing DashboardSink performs the unchanged wire encoding.
enum AMapGuidance {
    static func maneuver(icon: Int) -> Maneuver? {
        switch icon {
        case 1: return .depart
        case 2: return .left
        case 3: return .right
        case 4: return .slightLeft
        case 5: return .slightRight
        case 6: return .sharpLeft
        case 7: return .sharpRight
        case 65: return .slightLeft
        case 66: return .slightRight
        case 8: return .uTurnLeft
        case 9, 10, 12, 13, 14, 16, 18, 20: return .straight
        case 11, 17, 21...28: return .roundabout(exit: nil)
        case 15: return .arrive
        case 19: return .uTurnRight
        default: return nil // Unsupported SDK guidance never becomes an invented turn.
        }
    }

    static func state(icon: Int, currentRoad: String, nextRoad: String, distance: Int,
                      remaining: Int, seconds: Int, arrived: Bool, language: Language) -> NavigationState? {
        guard distance >= 0, remaining >= 0, seconds >= 0,
              let maneuver = arrived ? Maneuver.arrive : maneuver(icon: icon) else { return nil }
        let street = nextRoad.isEmpty ? nil : nextRoad
        var state = NavigationState(maneuver: maneuver, streetName: street,
            instruction: InstructionFormatter.text(for: maneuver, street: street, language: language),
            distanceToManeuver: arrived ? 0 : Double(distance),
            remainingDistance: arrived ? 0 : Double(remaining),
            remainingDuration: arrived ? 0 : Double(seconds), isOffRoute: false,
            hasArrived: arrived, snappedPosition: nil)
        state.currentStreetName = currentRoad.isEmpty ? nil : currentRoad
        // Mini-roundabouts expose an exit direction directly in the vendor enum.
        switch icon {
        case 21, 25: state.roundaboutTurnDegrees = -90
        case 22, 26: state.roundaboutTurnDegrees = 90
        case 23, 27: state.roundaboutTurnDegrees = 0
        case 24, 28: state.roundaboutTurnDegrees = 180
        default: break
        }
        return state
    }
}
