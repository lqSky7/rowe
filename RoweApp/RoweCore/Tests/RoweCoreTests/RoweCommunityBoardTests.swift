import Foundation
import XCTest
@testable import RoweCore

final class RoweCommunityBoardTests: XCTestCase {
    func testAuthenticatedParticipantAndNonmemberWireShapes() throws {
        let privateBoard = #"{"joined":false,"rows":[],"period":"week","startUTC":"2024-01-01","endUTC":"2024-01-08","offset":0,"meOffset":0,"hasMore":false}"#
        let publicBoard = #"{"joined":true,"rows":[{"alias":"Pond","activeDays":3,"rank":1,"isMe":false}],"period":"year","startUTC":"2024-01-01","endUTC":"2025-01-01","offset":0,"meOffset":25,"me":{"alias":"Frog","activeDays":0,"rank":27,"isMe":true},"hasMore":true}"#
        let guest = try JSONDecoder().decode(RoweBoardPage.self, from: Data(privateBoard.utf8))
        XCTAssertFalse(guest.joined)
        XCTAssertTrue(guest.rows.isEmpty)
        XCTAssertNil(guest.me)
        let page = try JSONDecoder().decode(RoweBoardPage.self, from: Data(publicBoard.utf8))
        XCTAssertEqual(page.rows.map(\.alias), ["Pond"])
        XCTAssertEqual(page.me?.rank, 27)
        XCTAssertEqual(page.meOffset, 25)
        XCTAssertEqual(page.period, .year)
        XCTAssertEqual(page.me?.isMe, true)
    }

    func testScopeIncludesOriginAndAccountButNotRenewedToken() {
        func scope(_ origin: String, _ id: String, _ token: String) -> RoweBoardScope {
            RoweBoardScope(AuthSession(serverURL: origin, accessToken: token, refreshToken: "",
                user: AuthUser(id: id, email: "", displayName: "")))
        }
        XCTAssertEqual(scope("a", "1", "old"), scope("a", "1", "new"))
        XCTAssertNotEqual(scope("a", "1", "old"), scope("b", "1", "old"))
        XCTAssertNotEqual(scope("a", "1", "old"), scope("a", "2", "old"))
    }
}
