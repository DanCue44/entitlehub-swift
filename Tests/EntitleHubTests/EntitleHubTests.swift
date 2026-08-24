import XCTest
@testable import EntitleHub

final class EntitleHubTests: XCTestCase {
    private func decodeCustomerInfo(_ json: String) throws -> CustomerInfo {
        let resp = try JSONDecoder().decode(CustomerInfoResponse.self, from: Data(json.utf8))
        return CustomerInfo(resp)
    }

    func testDecodesActiveEntitlements() throws {
        let info = try decodeCustomerInfo(#"""
        {"app_user_id":"user_1","active_entitlements":[
          {"entitlement":"pro","status":"active","store":"app_store","product":"com.x.pro",
           "expires_at":"2026-02-01T00:00:00Z","will_renew":true,"since":"2026-01-01T00:00:00Z","is_sandbox":false}
        ]}
        """#)
        XCTAssertEqual(info.appUserId, "user_1")
        XCTAssertTrue(info.isActive("pro"))
        XCTAssertFalse(info.isActive("team"))
        XCTAssertEqual(info.activeEntitlementIDs, ["pro"])
        XCTAssertNotNil(info.expirationDate("pro"))
        XCTAssertFalse(info.active["pro"]!.isLifetime)
    }

    func testLifetimeAndFractionalSeconds() throws {
        // Lifetime (null expiry) + Go's nanosecond-precision timestamp must both parse.
        let info = try decodeCustomerInfo(#"""
        {"app_user_id":"u","active_entitlements":[
          {"entitlement":"life","status":"active","store":"app_store","product":"p","expires_at":null,
           "will_renew":false,"since":"2026-01-01T00:00:00.123456789Z","is_sandbox":true}
        ]}
        """#)
        let ent = info.active["life"]!
        XCTAssertTrue(ent.isLifetime)
        XCTAssertNil(ent.expirationDate)
        XCTAssertNotNil(ent.purchaseDate)
        XCTAssertTrue(ent.isSandbox)
    }

    func testEmptyEntitlements() throws {
        let info = try decodeCustomerInfo(#"{"app_user_id":"u","active_entitlements":[]}"#)
        XCTAssertTrue(info.activeEntitlementIDs.isEmpty)
        XCTAssertFalse(info.isActive("pro"))
    }

    func testCheckResultDecodesReason() throws {
        let r = try JSONDecoder().decode(CheckResult.self, from: Data(#"""
        {"app_user_id":"u","entitlement":"pro","active":false,"will_renew":false,"reason":"no_active_grant"}
        """#.utf8))
        XCTAssertFalse(r.active)
        XCTAssertEqual(r.reason, "no_active_grant")
    }

    func testVersionIsSet() {
        XCTAssertFalse(entitleHubSDKVersion.isEmpty)
    }
}
