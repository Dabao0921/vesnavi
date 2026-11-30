package com.nxnson.vesnavi.navcore

import java.text.Normalizer
import java.util.Locale
import kotlin.math.abs

object TurnInstruction {
    fun maneuver(instruction: String, turnDegrees: Double): Maneuver {
        val text = Normalizer.normalize(instruction, Normalizer.Form.NFD)
            .replace(Regex("\\p{M}+"), "").replace('đ', 'd').replace('Đ', 'D').lowercase(Locale.ROOT)
        fun contains(vararg words: String) = words.any { text.contains(it) }
        val left = contains("turn left", "bear left", "sharp left", "slight left", "exit left", "左转", "左轉", "左急转", "左急轉", "re trai")
        val right = contains("turn right", "bear right", "sharp right", "slight right", "exit right", "右转", "右轉", "右急转", "右急轉", "re phai")
        if (!left && !right && contains("at the roundabout", "enter the roundabout", "enter the traffic circle", "进入环岛", "在环岛", "進入環島", "進入圓環", "tai vong xuyen", "vao vong xuyen", "tai bung binh")) return Maneuver.Roundabout(null)
        if (contains("u-turn", "u turn", "uturn", "掉头", "调头", "調頭", "迴轉", "回转", "quay dau")) return if (turnDegrees > 0) Maneuver.UTurnRight else Maneuver.UTurnLeft
        if (contains("keep left", "stay left", "靠左", "giu ben trai")) return Maneuver.KeepLeft
        if (contains("keep right", "stay right", "靠右", "giu ben phai")) return Maneuver.KeepRight
        if (left != right) {
            if (contains("sharp", "急", "ngoat")) return if (left) Maneuver.SharpLeft else Maneuver.SharpRight
            if (contains("slight", "bear", "稍", "chech")) return if (left) Maneuver.SlightLeft else Maneuver.SlightRight
            return if (left) Maneuver.Left else Maneuver.Right
        }
        val angle = abs(turnDegrees)
        return when {
            angle < 20 || !angle.isFinite() -> Maneuver.Straight
            angle >= 160 -> if (turnDegrees < 0) Maneuver.UTurnLeft else Maneuver.UTurnRight
            angle >= 120 -> if (turnDegrees < 0) Maneuver.SharpLeft else Maneuver.SharpRight
            angle <= 45 -> if (turnDegrees < 0) Maneuver.SlightLeft else Maneuver.SlightRight
            else -> if (turnDegrees < 0) Maneuver.Left else Maneuver.Right
        }
    }
}
