package com.nxnson.vesnavi.navcore

import kotlin.test.*

class PMP3PairingRegressionTest {
    private val id = listOf(1,2,3,4,5,6,7,8)
    private val key = listOf(0xAA,0xBB,1,2,3,4,5,6)
    private fun session(stored: PMP3Pairing? = null, millis: Long = 1) =
        PMP3Session(stored, "iPhone", millis) { key }

    @Test fun reportedMainlandRejectionForTwoIdentities() {
        // Reported sequence; payload length is synthetic, not a captured transcript.
        for (millis in listOf(1L, 2L)) {
            val s = session(millis = millis)
            assertEquals(8, s.start().writes.first().size)
            assertEquals(listOf(listOf(0,0x0E,0x69,0x50,0x68,0x6F,0x6E,0x65)), s.handle(listOf(0,0,0,0x0E) + List(12) { 0 }).writes)
            val out = s.handle(listOf(0,1) + List(8) { 0 })
            assertEquals(PMP3Session.Phase.FAILED, s.phase)
            assertTrue(PMP3Session.Event.AuthResult(false) in out.events)
            assertTrue(out.events.any { it is PMP3Session.Event.Failed })
            assertNull(s.pairing.key); assertFalse(s.isAuthenticated); assertFalse(s.isReady)
            assertTrue(s.handle(listOf(0,0,0,0x0F)).writes.isEmpty())
            assertTrue(s.handle(listOf(0x45,0,0,0,1)).events.isEmpty())
        }
    }
    @Test fun readyAndNonzeroCannotAuthenticate() {
        val s = session(); s.start()
        s.handle(listOf(0x45,0,0,0,1)); s.handle(listOf(0,1,1))
        assertFalse(s.isReady); assertFalse(s.isAuthenticated)
        s.handle(listOf(0,0,0,0x4F)); assertEquals(PMP3Session.Phase.FAILED, s.phase)
    }
    @Test fun missingKeyDoesNotSendZeroProof() {
        val s = session(); s.start()
        assertTrue(s.handle(listOf(0,0,0x11,0x22,0x33,0x44)).writes.isEmpty())
        assertEquals(PMP3Session.Phase.FAILED, s.phase)
    }
    @Test fun pairingRequiresExplicitAcceptance() {
        val s = session(); s.start()
        val first = s.handle(listOf(0,0,0,0x0F))
        assertEquals(10, first.writes.first().size)
        assertEquals(first.writes, s.handle(listOf(0,0,0,0x0F)).writes)
        s.handle(listOf(0,1,1)); s.handle(listOf(0x45,0,0,0,1)); assertFalse(s.isReady)
        s.handle(listOf(0,0,0,0x4F)); assertTrue(s.isAuthenticated)
        s.handle(listOf(0x45,0,0,0,1)); assertTrue(s.isReady)
        s.handle(listOf(0x45,0,0,0,0)); assertFalse(s.isReady)
    }
    @Test fun reconnectAndRestartAfterRejection() {
        val stored = PMP3Pairing(id, key)
        val s = session(stored); s.start(); s.handle(listOf(0,1,0))
        assertEquals(PMP3Session.Phase.FAILED, s.phase); assertEquals(stored, s.pairing)
        assertEquals(listOf(id), s.start().writes)
        assertEquals(10, s.handle(listOf(0,0,0x11,0x22,0x33,0x44)).writes.first().size)
        s.handle(listOf(0,0,0,0x4F)); s.handle(listOf(0x45,0,0,0,1)); assertTrue(s.isReady)
    }
    @Test fun invalidPairingLengthsNeverWrite() {
        for (stored in listOf(PMP3Pairing(listOf(1)), PMP3Pairing(id, listOf(1)))) {
            val s = session(stored); assertTrue(s.start().writes.isEmpty())
            assertEquals(PMP3Session.Phase.FAILED, s.phase)
        }
    }
    @Test fun truncatedPacketsFailClosed() {
        for (b in listOf(listOf(0,1), listOf(0x45), listOf(0x45,0,0,0))) {
            val s = session(); s.start(); s.handle(b)
            assertEquals(PMP3Session.Phase.FAILED, s.phase); assertFalse(s.isReady)
        }
    }
    @Test fun identityAndNameWireRulesUnchanged() {
        assertEquals(listOf(0,0,0x19,0xA2,0xB3,0xC4,0xD5,0x0E), PMP3.makeDeviceID(0x19A_2B3C_4D5E))
        val s = PMP3Session(null, "é中🙂" + "x".repeat(30)); s.start()
        val name = s.handle(listOf(0,0,0,0x0E)).writes.first()
        assertEquals(22, name.size); assertEquals(0x65, name[2])
        assertTrue(name.drop(2).all { it in 0x20 until 0x7F })
    }
    @Test fun idleSessionIgnoresNotifications() {
        val s = session(); assertTrue(s.handle(listOf(0,0,0,0x0F)).writes.isEmpty()); assertFalse(s.isReady)
    }
}
