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
    @Test fun recordedPreExchangeStatusForTwoIdentities() {
        for (millis in listOf(1L, 2L)) {
            val s = PMP3Session(null, "iPhone", millis)
            assertEquals(8, s.start().writes.first().size)
            assertEquals(listOf(listOf(0,0x0E,0x69,0x50,0x68,0x6F,0x6E,0x65)),
                submitted(s, listOf(0,0,0,0x0E) + List(12) { 0 }).writes)
            val status = listOf(0,1) + List(17) { 0 }; val out = s.handle(status)
            assertEquals(listOf<PMP3Session.Event>(PMP3Session.Event.AuthStatus(status)), out.events)
            assertTrue(out.writes.isEmpty()); assertEquals(PMP3Session.Phase.AWAITING_PAIRING, s.phase)
            assertNull(s.pairing.key); s.handle(on)
            assertFalse(s.isAuthenticated); assertFalse(s.canSendNavigation)
            s.abort("Handshake deadline")
            assertTrue(s.handle(listOf(0,0,0,0x0F)).writes.isEmpty())
        }
    }

    @Test fun reportedReadyWithoutKeyCannotSendNavigation() {
        // Latest export: key=nil, Ready, C6 only. Ignition input is synthetic regression coverage.
        val s = session(); s.start(); s.handle(on)
        assertTrue(s.dashboardStatusActive); assertNull(s.pairing.key)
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
        assertTrue(s.canSendNavigation)
        initialize(s)
        s.handle(on); assertTrue(s.canSendNavigation)
    }
    @Test fun queuedButUnsubmittedKeyCannotAuthenticate() {
        val s = session(); s.start(); s.handle(listOf(0,0,0,0x0F))
        s.handle(listOf(0,0,0,0x4F)); assertFalse(s.isAuthenticated)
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
            assertFalse(s.isAuthenticated); assertFalse(s.canSendNavigation)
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
    @Test fun unsolicitedSuccessCannotAuthorizeAndMissingKeyCannotProve() {
        for (b in listOf(listOf(0,1,1), listOf(0,0,0,0x4F), listOf(0,0,0x11,0x22,0x33,0x44))) {
            val s = session(); s.start(); assertTrue(s.handle(b).writes.isEmpty())
            assertFalse(s.isAuthenticated); assertFalse(s.canSendNavigation)
        }
    }

    @Test fun powerOffRevokesNavigationButRetainsAuthentication() {
        val s = paired(); assertTrue(s.canSendNavigation); s.handle(listOf(0x45,0,0,0,0))
        assertTrue(s.isAuthenticated); assertFalse(s.dashboardStatusActive); assertFalse(s.canSendNavigation)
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
    @Test fun upstreamIOSPrefixMatchingPreservesUnknownTrailers() {
        val s = session(); s.start()
        assertEquals(listOf(listOf(0,0x0E) + "iPhone".map { it.code }), s.handle(listOf(0,0,0,0x0E,0x99)).writes)
        val pair = s.handle(listOf(0,0,0,0x0F,0x99))
        assertEquals(listOf(listOf(0,1) + key), pair.writes)
        s.handle(listOf(0,0,0,0x4F,0x99)); assertFalse(s.isAuthenticated)
        pair.writes.forEach { s.markWriteSubmitted(it) }
        s.handle(listOf(0,0,0,0x4F,0x99)); assertTrue(s.isAuthenticated)
    }

    @Test fun phoneNameAndIdentityWireRulesRemainUnchanged() {
        assertEquals(listOf(0,0,0x19,0xA2,0xB3,0xC4,0xD5,0x0E), PMP3.makeDeviceID(0x19A_2B3C_4D5E))
        val s = PMP3Session(null, "é中🙂" + "x".repeat(30)); s.start()
        val name = s.handle(listOf(0,0,0,0x0E)).writes.first()
        assertEquals(22, name.size); assertEquals(0x65, name[2])
    }
    @Test fun upstreamIOSDoesNotRequireFirmwareBeforeNavigation() {
        val s = session(); s.start(); submitted(s, listOf(0,0,0,0x0F))
        s.handle(listOf(0,0,0,0x4F)); s.handle(on)
        assertFalse(s.hasFirmwareInfo); assertTrue(s.canSendNavigation)
        initialize(s); assertTrue(s.canSendNavigation)
    }

    @Test fun hardwareInformationAloneCannotAuthorize() {
        val s = session(); s.start(); s.handle(listOf(0x44,0x39,2,0))
        assertFalse(s.hasFirmwareInfo); assertFalse(s.canSendNavigation)
    }
    @Test fun realPairingRequestCanFollowPreExchangeStatus() {
        // Synthetic continuation, not an observed successful mainland pairing.
        val s = session(); s.start(); s.handle(listOf(0,0,0,0x0E))
        s.handle(listOf(0,1) + List(17) { 0 })
        assertEquals(listOf(listOf(0,1) + key), submitted(s, listOf(0,0,0,0x0F)).writes)
        s.handle(listOf(0,0,0,0x4F)); s.handle(on); assertTrue(s.canSendNavigation)
    }
    @Test fun iOSBaselineNavigationPacketVectors() {
        val right = PMP3.dashPacket(6, 50, 1550, 5, "Lê Lợi")
        assertEquals("55 01 05 C6 01 06 00 00 00 FF FF FF 00 03 00 05 00 06 0E 00 00 32 00 04 4C 65 20 4C 6F 69 00", Hex.encode(right))
        val left = PMP3.dashPacket(11, 200, 1700, 5, "Lê Lợi")
        assertEquals("55 01 05 C6 01 0B 00 00 00 FF FF FF 00 03 00 05 00 06 A4 00 00 C8 00 04 4C 65 20 4C 6F 69 00", Hex.encode(left))
    }

}
