import XCTest
@testable import NavCore

final class PMP3PairingRegressionTests: XCTestCase {
    private let id: [UInt8] = [1,2,3,4,5,6,7,8]
    private let key: [UInt8] = [0xAA,0xBB,1,2,3,4,5,6]
    private let on: [UInt8] = [0x45,0,0,0,1]
    private func session(_ stored: PMP3Pairing? = nil) -> PMP3Session {
        PMP3Session(pairing: stored, phoneName: "iPhone", makeKey: { self.key })
    }
    @discardableResult private func submitted(_ s: PMP3Session, _ b: [UInt8]) -> PMP3Session.Output {
        let out = s.handle(b)
        out.writes.forEach { s.markWriteSubmitted($0) }
        return out
    }
    private func paired() -> PMP3Session {
        let s = session(); _ = s.start(); submitted(s, [0,0,0,0x0F])
        _ = s.handle([0,0,0,0x4F]); initialize(s); _ = s.handle(on); return s
    }
    private func initialize(_ s: PMP3Session) {
        submitted(s, [0x44,0x34,0])
        submitted(s, [0x44,0x38,2,60])
        _ = s.handle([0x44,0x39,2,0])
    }
    func testRecordedMainlandRejectionForTwoIdentities() {
        // Private trace lengths, synthetic IDs. No successful pairing is implied.
        for millis in [UInt64(1), UInt64(2)] {
            let s = PMP3Session(pairing: nil, phoneName: "iPhone", millis: millis)
            XCTAssertEqual(s.start().writes.first?.count, 8)
            XCTAssertEqual(submitted(s, [0,0,0,0x0E] + Array(repeating: 0, count: 12)).writes,
                           [[0,0x0E,0x69,0x50,0x68,0x6F,0x6E,0x65]])
            let status: [UInt8] = [0,1] + Array(repeating: 0, count: 17)
            let out = s.handle(status)
            XCTAssertTrue(out.events.contains(.authStatus(status)))
            XCTAssertTrue(out.writes.isEmpty); XCTAssertEqual(s.phase, .failed)
            XCTAssertNil(s.pairing.key)
            _ = s.handle(on); _ = s.handle([0,0,0,0x0F]); _ = s.handle([0,0,0,0x4F])
            XCTAssertFalse(s.isAuthenticated); XCTAssertFalse(s.canSendNavigation)
        }
    }
    func testReportedReadyWithoutKeyCannotSendNavigation() {
        // Latest export: key=nil, Ready, repeated C6, no handshake.
        // Ignition input below is synthetic coverage of the original Ready defect.
        let s = session(); _ = s.start(); _ = s.handle(on)
        XCTAssertTrue(s.isDashboardOn); XCTAssertNil(s.pairing.key)
        XCTAssertFalse(s.isReady); XCTAssertFalse(s.canSendNavigation)
    }
    func testStoredCandidateKeyAndIgnitionAreNotAuthentication() {
        let s = session(PMP3Pairing(deviceID: id, key: key)); _ = s.start(); _ = s.handle(on)
        XCTAssertFalse(s.isAuthenticated); XCTAssertFalse(s.canSendNavigation)
    }
    func testNewPairingRequiresSubmittedKeyAndMatchingAcceptance() {
        let s = session(); _ = s.start()
        XCTAssertEqual(submitted(s, [0,0,0,0x0F]).writes, [[0,1] + key])
        _ = s.handle(on); XCTAssertFalse(s.canSendNavigation)
        _ = s.handle([0,0,0,0x4F]); XCTAssertTrue(s.isAuthenticated)
        XCTAssertFalse(s.canSendNavigation, "Earlier ignition does not authorize TX")
        initialize(s)
        _ = s.handle(on); XCTAssertTrue(s.canSendNavigation)
    }
    func testQueuedButUnsubmittedKeyCannotAuthenticate() {
        let s = session(); _ = s.start(); _ = s.handle([0,0,0,0x0F])
        _ = s.handle([0,0,0,0x4F]); XCTAssertEqual(s.phase, .failed)
    }
    func testSavedKeyReconnectUsesNonzeroProofResult() {
        let s = session(PMP3Pairing(deviceID: id, key: key)); _ = s.start()
        XCTAssertEqual(submitted(s, [0,0,0x11,0x22,0x33,0x44]).writes,
                       [[0,1] + PMP3.authResponse(key: key, challenge: [0x11,0x22,0x33,0x44])])
        _ = s.handle([0,1,1] + Array(repeating: 0, count: 16))
        XCTAssertTrue(s.isAuthenticated); XCTAssertFalse(s.canSendNavigation)
        initialize(s)
        _ = s.handle(on); XCTAssertTrue(s.canSendNavigation)
    }
    func testUnsubmittedOrWrongProofCannotAuthorizeResult() {
        for wrong in [false, true] {
            let s = session(PMP3Pairing(deviceID: id, key: key)); _ = s.start()
            _ = s.handle([0,0,0x11,0x22,0x33,0x44])
            if wrong { s.markWriteSubmitted([0,1] + key) }
            _ = s.handle([0,1,1]); XCTAssertFalse(s.isAuthenticated)
            XCTAssertEqual(s.phase, .failed)
        }
    }
    func testBothReferenceSuccessFormsRequireAnActualExchange() {
        for response in [[UInt8](arrayLiteral: 0,1,1), [0,0,0,0x4F]] {
            let fresh = session(); _ = fresh.start(); submitted(fresh, [0,0,0,0x0F])
            _ = fresh.handle(response); XCTAssertTrue(fresh.isAuthenticated)
            let known = session(PMP3Pairing(deviceID: id, key: key)); _ = known.start()
            submitted(known, [0,0,0x11,0x22,0x33,0x44])
            _ = known.handle(response); XCTAssertTrue(known.isAuthenticated)
        }
    }
    func testUnsolicitedSuccessAndMissingKeyFailClosed() {
        for b in [[UInt8](arrayLiteral: 0,1,1), [0,0,0,0x4F], [0,0,0x11,0x22,0x33,0x44]] {
            let s = session(); _ = s.start(); XCTAssertTrue(s.handle(b).writes.isEmpty)
            XCTAssertEqual(s.phase, .failed); XCTAssertFalse(s.canSendNavigation)
        }
    }
    func testPowerOffRevokesNavigationButRetainsAuthentication() {
        let s = paired(); XCTAssertTrue(s.canSendNavigation)
        _ = s.handle([0x45,0,0,0,0])
        XCTAssertTrue(s.isAuthenticated); XCTAssertFalse(s.isDashboardOn)
        XCTAssertFalse(s.canSendNavigation)
    }
    func testRejectionAfterReadyRevokesAndIgnoresLateReady() {
        let s = paired(); _ = s.handle([0,1,0]); _ = s.handle(on)
        _ = s.handle([0,0,0,0x4F]); XCTAssertEqual(s.phase, .failed)
        XCTAssertFalse(s.canSendNavigation)
    }
    func testAbortAndRestartRequireNewProof() {
        let s = paired(); _ = s.abort("GATT write failed"); _ = s.handle(on)
        XCTAssertFalse(s.canSendNavigation); _ = s.start(); _ = s.handle(on)
        XCTAssertFalse(s.isAuthenticated); XCTAssertFalse(s.canSendNavigation)
    }
    func testInvalidStoredAndTruncatedPacketsFailClosed() {
        for stored in [PMP3Pairing(deviceID: [1]), PMP3Pairing(deviceID: id, key: [1])] {
            let s = session(stored); XCTAssertTrue(s.start().writes.isEmpty)
            XCTAssertEqual(s.phase, .failed)
        }
        for b in [[UInt8](arrayLiteral: 0,1), [0x45], [0x45,0,0,0]] {
            let s = session(); _ = s.start(); _ = s.handle(b)
            XCTAssertEqual(s.phase, .failed)
        }
    }
    func testNonzeroPaddingCannotForgeControlMessage() {
        let s = session(); _ = s.start()
        XCTAssertTrue(s.handle([0,0,0,0x0F,0x99]).writes.isEmpty)
        submitted(s, [0,0,0,0x0F])
        _ = s.handle([0,0,0,0x4F,0x99]); XCTAssertFalse(s.isAuthenticated)
        _ = s.handle([0,0,0,0x4F] + Array(repeating: 0, count: 12))
        XCTAssertTrue(s.isAuthenticated)
    }
    func testPhoneNameAndIdentityWireRulesRemainUnchanged() {
        XCTAssertEqual(PMP3.makeDeviceID(millis: 0x19A_2B3C_4D5E), [0,0,0x19,0xA2,0xB3,0xC4,0xD5,0x0E])
        let s = PMP3Session(pairing: nil, phoneName: "é中🙂" + String(repeating: "x", count: 30))
        _ = s.start(); let name = s.handle([0,0,0,0x0E]).writes[0]
        XCTAssertEqual(name.count, 22); XCTAssertEqual(name[2], 0x65)
    }
    func testAuthenticationAndPowerStillNeedInitialization() {
        let s = session(); _ = s.start(); submitted(s, [0,0,0,0x0F])
        _ = s.handle([0,0,0,0x4F]); _ = s.handle(on)
        XCTAssertFalse(s.isInitialized); XCTAssertFalse(s.canSendNavigation)
        initialize(s); XCTAssertTrue(s.canSendNavigation)
    }
    func testUnsolicitedHardwareCannotCompleteInitialization() {
        let s = session(); _ = s.start(); _ = s.handle([0x44,0x39,2,0])
        XCTAssertFalse(s.isInitialized); XCTAssertFalse(s.canSendNavigation)
    }
}
