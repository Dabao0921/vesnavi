package com.nxnson.vesnavi.navcore

object LocationFixPolicy {
    fun isUsable(accuracy: Double, age: Double): Boolean =
        accuracy.isFinite() && age.isFinite() && accuracy >= 0 && accuracy <= 50 && age >= -1 && age <= 5
}
