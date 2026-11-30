import Foundation

/// MapKit exposes written instructions, not a public maneuver enum. Recognize explicit turn
/// wording; use the route's geometry for other languages. This does not change any TFT opcode.
public enum TurnInstruction {
    public static func maneuver(_ instruction: String, turnDegrees: Double) -> Maneuver {
        let text = instruction.folding(options: [.caseInsensitive, .diacriticInsensitive],
                                       locale: Locale(identifier: "en_US_POSIX"))
        func contains(_ words: [String]) -> Bool { words.contains { text.contains($0) } }
        let left = contains(["turn left", "bear left", "sharp left", "slight left", "exit left", "左转", "左轉", "左急转", "左急轉", "re trai"])
        let right = contains(["turn right", "bear right", "sharp right", "slight right", "exit right", "右转", "右轉", "右急转", "右急轉", "re phai"])
        if !left && !right && contains(["at the roundabout", "enter the roundabout", "enter the traffic circle", "进入环岛", "在环岛", "進入環島", "進入圓環", "tai vong xuyen", "vao vong xuyen", "tai bung binh"]) {
            return .roundabout(exit: nil)
        }
        if contains(["u-turn", "u turn", "uturn", "掉头", "调头", "調頭", "迴轉", "回转", "quay dau"]) {
            return turnDegrees > 0 ? .uTurnRight : .uTurnLeft
        }
        if contains(["keep left", "stay left", "靠左", "giu ben trai"]) { return .keepLeft }
        if contains(["keep right", "stay right", "靠右", "giu ben phai"]) { return .keepRight }
        if left != right {
            if contains(["sharp", "急", "ngoat"]) { return left ? .sharpLeft : .sharpRight }
            if contains(["slight", "bear", "稍", "chech"]) { return left ? .slightLeft : .slightRight }
            return left ? .left : .right
        }
        let angle = abs(turnDegrees)
        if angle < 20 || !angle.isFinite { return .straight }
        if angle >= 160 { return turnDegrees < 0 ? .uTurnLeft : .uTurnRight }
        if angle >= 120 { return turnDegrees < 0 ? .sharpLeft : .sharpRight }
        if angle <= 45 { return turnDegrees < 0 ? .slightLeft : .slightRight }
        return turnDegrees < 0 ? .left : .right
    }
}
