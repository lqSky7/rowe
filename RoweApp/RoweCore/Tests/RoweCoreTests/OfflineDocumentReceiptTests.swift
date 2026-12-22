import Foundation
import XCTest
@testable import RoweCore

final class OfflineDocumentReceiptTests: XCTestCase {
    func testOnlyPositiveExplicitReceiptForExactDocumentAcknowledgesRemoval() throws {
        func receipt(_ fields: [String: Any]) throws -> OfflineDocumentPurgeReceipt {
            let data = try JSONSerialization.data(withJSONObject: fields)
            return try JSONDecoder().decode(OfflineDocumentPurgeReceipt.self, from: data).validated(for: "d")
        }
        let valid: [String: Any] = ["id": "d", "userId": "a", "offlinePurged": true, "version": 2, "serverTime": 1]
        XCTAssertEqual(try receipt(valid).userId, "a")
        for patch: [String: Any] in [["id": "other"], ["userId": ""], ["offlinePurged": false], ["version": 0], ["serverTime": -1]] {
            XCTAssertThrowsError(try receipt(valid.merging(patch) { _, new in new }))
        }
        XCTAssertThrowsError(try receipt(["ok": true]))
    }
}
