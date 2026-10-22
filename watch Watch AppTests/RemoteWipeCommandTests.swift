import XCTest
@testable import watch_Watch_App

final class RemoteWipeCommandTests: XCTestCase {
    private let now: TimeInterval = 2_000_000_000
    private let ownerA = String(repeating: "a", count: 64)
    private let ownerB = String(repeating: "b", count: 64)

    private func command(id: UUID = UUID(), owner: String? = nil,
                         issuedAt: TimeInterval? = nil) -> RemoteWipeCommand {
        let message: [String: Any] = [
            "type": "wipeAllData",
            "commandID": id.uuidString,
            "ownerToken": owner ?? ownerA,
            "issuedAt": issuedAt ?? (now - 10)
        ]
        return RemoteWipeCommand(message: message)!
    }

    func testWireParserRejectsLegacyUnscopedWipe() {
        XCTAssertNil(RemoteWipeCommand(message: [
            "type": "wipeAllData",
            "timestamp": now
        ]))
    }

    func testWireParserRejectsRawOrMalformedOwnerIdentifier() {
        XCTAssertNil(RemoteWipeCommand(message: [
            "type": "wipeAllData",
            "commandID": UUID().uuidString,
            "ownerToken": "raw-apple-user-identifier",
            "issuedAt": now
        ]))
    }

    func testCurrentOwnerCommandIsAccepted() {
        let result = RemoteWipeAcceptance.evaluate(
            command: command(),
            currentOwnerToken: ownerA,
            ownerActivatedAt: now - 100,
            lastProcessedAt: 0,
            processedCommandIDs: [],
            now: now
        )
        XCTAssertEqual(result, .accept)
    }

    func testSendMessageAndUserInfoDuplicateIsRejected() {
        let id = UUID()
        let result = RemoteWipeAcceptance.evaluate(
            command: command(id: id),
            currentOwnerToken: ownerA,
            ownerActivatedAt: now - 100,
            lastProcessedAt: 0,
            processedCommandIDs: [id],
            now: now
        )
        XCTAssertEqual(result, .duplicate)
    }

    func testOlderCommandIsRejectedAfterNewerWipe() {
        let result = RemoteWipeAcceptance.evaluate(
            command: command(issuedAt: now - 20),
            currentOwnerToken: nil,
            ownerActivatedAt: 0,
            lastProcessedAt: now - 10,
            processedCommandIDs: [],
            now: now
        )
        XCTAssertEqual(result, .stale)
    }

    func testDelayedOldOwnerWipeCannotDeleteNewOwnerData() {
        let result = RemoteWipeAcceptance.evaluate(
            command: command(owner: ownerA),
            currentOwnerToken: ownerB,
            ownerActivatedAt: now - 5,
            lastProcessedAt: 0,
            processedCommandIDs: [],
            now: now
        )
        XCTAssertEqual(result, .ownerMismatch)
    }

    func testWipePredatingSameOwnerReactivationIsRejected() {
        let result = RemoteWipeAcceptance.evaluate(
            command: command(issuedAt: now - 20),
            currentOwnerToken: ownerA,
            ownerActivatedAt: now - 5,
            lastProcessedAt: 0,
            processedCommandIDs: [],
            now: now
        )
        XCTAssertEqual(result, .predatesOwnerActivation)
    }

    func testImplausiblyFutureCommandCannotPoisonTimestampBaseline() {
        let result = RemoteWipeAcceptance.evaluate(
            command: command(issuedAt: now + RemoteWipeAcceptance.maximumFutureSkew + 1),
            currentOwnerToken: ownerA,
            ownerActivatedAt: now - 5,
            lastProcessedAt: 0,
            processedCommandIDs: [],
            now: now
        )
        XCTAssertEqual(result, .futureDated)
    }
}
