import Foundation

/// A precise-location permission does not make a cached or coarse fix usable for guidance.
public enum LocationFixPolicy {
    public static func isUsable(accuracy: Double, age: TimeInterval) -> Bool {
        accuracy.isFinite && age.isFinite && accuracy >= 0 && accuracy <= 50 && age >= -1 && age <= 5
    }
}
