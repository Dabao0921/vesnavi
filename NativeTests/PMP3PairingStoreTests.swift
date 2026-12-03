import Foundation
import XCTest
import NavCore

final class PMP3PairingStoreTests: XCTestCase {
    func testMigratesTheSameIdentityAndRestoresItsKeyAfterDefaultsDisappear() throws {
        let id = UUID()
        let other = UUID()
        let legacy = "vespaPairing.\(id.uuidString)"
        defer { try? PMP3PairingStore.forget(id) }
        let initial = PMP3Pairing(deviceID: Array(1...8))
        UserDefaults.standard.set(try JSONEncoder().encode(initial), forKey: legacy)
        XCTAssertEqual(try PMP3PairingStore.load(id), initial)
        let keyed = PMP3Pairing(deviceID: initial.deviceID, key: Array(11...18))
        try PMP3PairingStore.save(keyed, for: id)
        UserDefaults.standard.removeObject(forKey: legacy)
        XCTAssertEqual(try PMP3PairingStore.load(id), keyed)
        XCTAssertNil(try PMP3PairingStore.load(other))
        try PMP3PairingStore.forget(id)
        XCTAssertNil(try PMP3PairingStore.load(id))
    }

    func testMalformedLegacyRecordIsRetained() {
        let id = UUID()
        let legacy = "vespaPairing.\(id.uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: legacy) }
        UserDefaults.standard.set(Data([0]), forKey: legacy)
        XCTAssertThrowsError(try PMP3PairingStore.load(id))
        XCTAssertEqual(UserDefaults.standard.data(forKey: legacy), Data([0]))
    }
}
