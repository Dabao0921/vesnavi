package com.nxnson.vesnavi.navcore

import kotlin.test.*

class PMP3PairingRegressionTest {
    private val id = listOf(1,2,3,4,5,6,7,8)
    private val key = listOf(0xAA,0xBB,1,2,3,4,5,6)
    private val on = listOf(0x45,0,0,0,1)
    private fun session(stored: PMP3Pairing? = null) = PMP3Session(stored, "iPhone") { key }
    private fun submitted(s: PMP3Session, b: Bytes): PMP3Session.Output =
        s.handle(b).also { out -> out.writes.forEach { s.markWriteSubmitted(it) } }
    private fun paired(): PMP3Session {
        val s = session(); s.start(); submitted(s, listOf(0,0,0,0x0F))
        s.handle(listOf(0,0,0,0x4F)); initialize(s); s.handle(on); return s
    }
    private fun initialize(s: PMP3Session) {
        submitted(s, listOf(0x44,0x34,0)); submitted(s, listOf(0x44,0x38,2,60))
        s.handle(listOf(0x44,0x39,2,0))
    }
    @Test fun recordedMainlandRejectionForTwoIdentities() {
        // Observed lengths; synthetic IDs. No successful pairing is implied.
        for (millis in listOf(1L, 2L)) {
            val s = PMP3Session(null, "iPhone", millis)
            assertEquals(8, s.start().writes.first().size)
            assertEquals(listOf(listOf(0,0x0E,0x69,0x50,0x68,0x6F,0x6E,0x65)),
                submitted(s, listOf(0,0,0,0x0E) + List(12) { 0 }).writes)
            val status = listOf(0,1) + List(17) { 0 }; val out = s.handle(status)
            assertTrue(PMP3Session.Event.AuthStatus(status) in out.events)
            assertTrue(out.writes.isEmpty()); assertEquals(PMP3Session.Phase.FAILED, s.phase)
            assertNull(s.pairing.key)
            s.handle(on); s.handle(listOf(0,0,0,0x0F)); s.handle(listOf(0,0,0,0x4F))
            assertFalse(s.isAuthenticated); assertFalse(s.canSendNavigation)
        }
    }
    @Test fun reportedReadyWithoutKeyCannotSendNavigation() {
        // Latest export: key=nil, Ready, C6 only. Ignition input is synthetic regression coverage.
        val s = session(); s.start(); s.handle(on)
        assertTrue(s.isDashboardOn); assertNull(s.pairing.key)
        assertFalse(s.isReady); assertFalse(s.canSendNavigation)
    }
    @Test fun storedCandidateKeyAndIgnitionAreNotAuthentication() {
        val s = session(PMP3Pairing(id, key)); s.start(); s.handle(on)
        assertFalse(s.isAuthenticated); assertFalse(s.canSendNavigation)
    }
    @Test fun newPairingRequiresSubmittedKeyAndMatchingAcceptance() {
        val s = session(); s.start()
        assertEquals(listOf(listOf(0,1) + key), submitted(s, listOf(0,0,0,0x0F)).writes)
        s.handle(on); assertFalse(s.canSendNavigation)
        s.handle(listOf(0,0,0,0x4F)); assertTrue(s.isAuthenticated)
        assertFalse(s.canSendNavigation)
        initialize(s)
        s.handle(on); assertTrue(s.canSendNavigation)
    }
    @Test fun queuedButUnsubmittedKeyCannotAuthenticate() {
        val s = session(); s.start(); s.handle(listOf(0,0,0,0x0F))
        s.handle(listOf(0,0,0,0x4F)); assertEquals(PMP3Session.Phase.FAILED, s.phase)
    }
    @Test fun savedKeyReconnectUsesNonzeroProofResult() {
        val s = session(PMP3Pairing(id, key)); s.start()
        assertEquals(listOf(listOf(0,1) + PMP3.authResponse(key, listOf(0x11,0x22,0x33,0x44))),
            submitted(s, listOf(0,0,0x11,0x22,0x33,0x44)).writes)
        s.handle(listOf(0,1,1) + List(16) { 0 })
        assertTrue(s.isAuthenticated); assertFalse(s.canSendNavigation)
        initialize(s)
        s.handle(on); assertTrue(s.canSendNavigation)
    }
    @Test fun unsubmittedOrWrongProofCannotAuthorizeResult() {
        for (wrong in listOf(false, true)) {
            val s = session(PMP3Pairing(id, key)); s.start()
            s.handle(listOf(0,0,0x11,0x22,0x33,0x44))
            if (wrong) s.markWriteSubmitted(listOf(0,1) + key)
            s.handle(listOf(0,1,1))
            assertFalse(s.isAuthenticated); assertEquals(PMP3Session.Phase.FAILED, s.phase)
        }
    }
    @Test fun bothReferenceSuccessFormsRequireAnActualExchange() {
        for (response in listOf(listOf(0,1,1), listOf(0,0,0,0x4F))) {
            val fresh = session(); fresh.start(); submitted(fresh, listOf(0,0,0,0x0F))
            fresh.handle(response); assertTrue(fresh.isAuthenticated)
            val known = session(PMP3Pairing(id, key)); known.start()
            submitted(known, listOf(0,0,0x11,0x22,0x33,0x44))
            known.handle(response); assertTrue(known.isAuthenticated)
        }
    }
    @Test fun unsolicitedSuccessAndMissingKeyFailClosed() {
        for (b in listOf(listOf(0,1,1), listOf(0,0,0,0x4F), listOf(0,0,0x11,0x22,0x33,0x44))) {
            val s = session(); s.start(); assertTrue(s.handle(b).writes.isEmpty())
            assertEquals(PMP3Session.Phase.FAILED, s.phase); assertFalse(s.canSendNavigation)
        }
    }
    @Test fun powerOffRevokesNavigationButRetainsAuthentication() {
        val s = paired(); assertTrue(s.canSendNavigation); s.handle(listOf(0x45,0,0,0,0))
        assertTrue(s.isAuthenticated); assertFalse(s.isDashboardOn); assertFalse(s.canSendNavigation)
    }
    @Test fun rejectionAfterReadyRevokesAndIgnoresLateReady() {
        val s = paired(); s.handle(listOf(0,1,0)); s.handle(on); s.handle(listOf(0,0,0,0x4F))
        assertEquals(PMP3Session.Phase.FAILED, s.phase); assertFalse(s.canSendNavigation)
    }
    @Test fun abortAndRestartRequireNewProof() {
        val s = paired(); s.abort("GATT write failed"); s.handle(on)
        assertFalse(s.canSendNavigation); s.start(); s.handle(on)
        assertFalse(s.isAuthenticated); assertFalse(s.canSendNavigation)
    }
    @Test fun invalidStoredAndTruncatedPacketsFailClosed() {
        for (stored in listOf(PMP3Pairing(listOf(1)), PMP3Pairing(id, listOf(1)))) {
            val s = session(stored); assertTrue(s.start().writes.isEmpty())
            assertEquals(PMP3Session.Phase.FAILED, s.phase)
        }
        for (b in listOf(listOf(0,1), listOf(0x45), listOf(0x45,0,0,0))) {
            val s = session(); s.start(); s.handle(b); assertEquals(PMP3Session.Phase.FAILED, s.phase)
        }
    }
    @Test fun nonzeroPaddingCannotForgeControlMessage() {
        val s = session(); s.start()
        assertTrue(s.handle(listOf(0,0,0,0x0F,0x99)).writes.isEmpty())
        submitted(s, listOf(0,0,0,0x0F))
        s.handle(listOf(0,0,0,0x4F,0x99)); assertFalse(s.isAuthenticated)
        s.handle(listOf(0,0,0,0x4F) + List(12) { 0 }); assertTrue(s.isAuthenticated)
    }
    @Test fun phoneNameAndIdentityWireRulesRemainUnchanged() {
        assertEquals(listOf(0,0,0x19,0xA2,0xB3,0xC4,0xD5,0x0E), PMP3.makeDeviceID(0x19A_2B3C_4D5E))
        val s = PMP3Session(null, "é中🙂" + "x".repeat(30)); s.start()
        val name = s.handle(listOf(0,0,0,0x0E)).writes.first()
        assertEquals(22, name.size); assertEquals(0x65, name[2])
    }
    @Test fun authenticationAndPowerStillNeedInitialization() {
        val s = session(); s.start(); submitted(s, listOf(0,0,0,0x0F))
        s.handle(listOf(0,0,0,0x4F)); s.handle(on)
        assertFalse(s.isInitialized); assertFalse(s.canSendNavigation)
        initialize(s); assertTrue(s.canSendNavigation)
    }
    @Test fun unsolicitedHardwareCannotCompleteInitialization() {
        val s = session(); s.start(); s.handle(listOf(0x44,0x39,2,0))
        assertFalse(s.isInitialized); assertFalse(s.canSendNavigation)
    }
}
