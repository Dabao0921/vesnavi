import XCTest
@testable import NavCore

final class PMP3PairingRegressionTests: XCTestCase {
    private let id: [UInt8] = [1,2,3,4,5,6,7,8]
    private let key: [UInt8] = [0xAA,0xBB,1,2,3,4,5,6]
    private func session(_ stored: PMP3Pairing? = nil, millis: UInt64 = 1) -> PMP3Session {
        PMP3Session(pairing: stored, phoneName: "iPhone", millis: millis, makeKey: { self.key })
    }
    func testReportedMainlandRejectionForTwoIdentities() {
        // User-reported sequence, NOT a captured transcript. Zero payload length is synthetic.
        for millis in [UInt64(1), UInt64(2)] {
            let s = session(millis: millis)
            XCTAssertEqual(s.start().writes.first?.count, 8)
            XCTAssertEqual(s.handle([0,0,0,0x0E] + Array(repeating: 0, count: 12)).writes, [[0,0x0E,0x69,0x50,0x68,0x6F,0x6E,0x65]])
            let out = s.handle([0,1] + Array(repeating: 0, count: 8))
            XCTAssertEqual(s.phase, .failed)
            XCTAssertTrue(out.events.contains(.authResult(success: false)))
            XCTAssertTrue(out.events.contains { if case .failed = $0 { return true }; return false })
            XCTAssertNil(s.pairing.key)
            XCTAssertFalse(s.isAuthenticated)
            XCTAssertFalse(s.isReady)
            XCTAssertTrue(s.handle([0,0,0,0x0F]).writes.isEmpty)
            XCTAssertTrue(s.handle([0x45,0,0,0,1]).events.isEmpty)
        }
    }
    func testReadyAndNonzeroResultCannotAuthenticate() {
        let s = session(); _ = s.start()
        _ = s.handle([0x45,0,0,0,1])
        _ = s.handle([0,1,1])
        XCTAssertFalse(s.isReady); XCTAssertFalse(s.isAuthenticated)
        _ = s.handle([0,0,0,0x4F])
        XCTAssertEqual(s.phase, .failed)
    }
    func testMissingStoredKeyDoesNotSendZeroKeyProof() {
        let s = session(); _ = s.start()
        XCTAssertTrue(s.handle([0,0,0x11,0x22,0x33,0x44]).writes.isEmpty)
        XCTAssertEqual(s.phase, .failed)
    }
    func testNewPairingRequiresExplicitAcceptance() {
        let s = session(); _ = s.start()
        let first = s.handle([0,0,0,0x0F])
        XCTAssertEqual(first.writes.first?.count, 10)
        XCTAssertEqual(s.handle([0,0,0,0x0F]).writes, first.writes)
        _ = s.handle([0,1,1])
        _ = s.handle([0x45,0,0,0,1]); XCTAssertFalse(s.isReady)
        _ = s.handle([0,0,0,0x4F]); XCTAssertTrue(s.isAuthenticated)
        _ = s.handle([0x45,0,0,0,1]); XCTAssertTrue(s.isReady)
        _ = s.handle([0x45,0,0,0,0]); XCTAssertFalse(s.isReady)
    }
    func testStoredKeyReconnectAndRestartAfterRejection() {
        let stored = PMP3Pairing(deviceID: id, key: key)
        let s = session(stored); _ = s.start()
        _ = s.handle([0,1,0]); XCTAssertEqual(s.phase, .failed)
        XCTAssertEqual(s.pairing, stored)
        XCTAssertEqual(s.start().writes, [id])
        XCTAssertEqual(s.handle([0,0,0x11,0x22,0x33,0x44]).writes.first?.count, 10)
        _ = s.handle([0,0,0,0x4F]); _ = s.handle([0x45,0,0,0,1])
        XCTAssertTrue(s.isReady)
    }
    func testInvalidPersistedLengthsNeverWrite() {
        for stored in [PMP3Pairing(deviceID: [1]), PMP3Pairing(deviceID: id, key: [1])] {
            let s = session(stored)
            XCTAssertTrue(s.start().writes.isEmpty); XCTAssertEqual(s.phase, .failed)
        }
    }
    func testTruncationCannotAuthenticate() {
        for b in [[UInt8](arrayLiteral: 0,1), [0x45], [0x45,0,0,0]] {
            let s = session(); _ = s.start(); _ = s.handle(b)
            XCTAssertEqual(s.phase, .failed); XCTAssertFalse(s.isReady)
        }
    }
    func testPhoneNameAndIdentityWireRulesRemainUnchanged() {
        XCTAssertEqual(PMP3.makeDeviceID(millis: 0x19A_2B3C_4D5E), [0,0,0x19,0xA2,0xB3,0xC4,0xD5,0x0E])
        let s = PMP3Session(pairing: nil, phoneName: "é中🙂" + String(repeating: "x", count: 30))
        _ = s.start()
        let name = s.handle([0,0,0,0x0E]).writes[0]
        XCTAssertEqual(name.count, 22); XCTAssertEqual(name[2], 0x65)
        XCTAssertTrue(name.dropFirst(2).allSatisfy { (0x20..<0x7F).contains($0) })
    }
    func testIdleSessionIgnoresNotifications() {
        let s = session()
        XCTAssertTrue(s.handle([0,0,0,0x0F]).writes.isEmpty)
        XCTAssertFalse(s.isReady)
    }
}
