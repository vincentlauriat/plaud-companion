import XCTest

final class NotionTokenValidatorTests: XCTestCase {
    private let ntn = "ntn_" + String(repeating: "a1B2", count: 12)        // 52 caractères
    private let secret = "secret_" + String(repeating: "x9Y8", count: 11)  // 51 caractères

    func testAcceptsNtnToken() {
        XCTAssertEqual(NotionTokenValidator.validate(ntn), .valid(ntn))
    }

    func testAcceptsLegacySecretToken() {
        XCTAssertEqual(NotionTokenValidator.validate(secret), .valid(secret))
    }

    func testTrimsPastedWhitespace() {
        XCTAssertEqual(NotionTokenValidator.validate("  \(ntn)\n"), .valid(ntn))
    }

    func testRejectsTwoCharacterValue() {
        // Cas réel du 2026-11-27 : deux touches tapées dans le champ ont écrasé le jeton.
        XCTAssertEqual(NotionTokenValidator.validate("ab"), .invalid)
        XCTAssertEqual(NotionTokenValidator.validate("ntn_ab"), .invalid)
    }

    func testRejectsWrongPrefix() {
        XCTAssertEqual(NotionTokenValidator.validate("abc_" + String(repeating: "a", count: 48)), .invalid)
    }

    func testRejectsInnerWhitespace() {
        XCTAssertEqual(NotionTokenValidator.validate("ntn_abc def" + String(repeating: "a", count: 40)), .invalid)
    }

    func testEmptyIsEmpty() {
        XCTAssertEqual(NotionTokenValidator.validate(" \n "), .empty)
    }

    func testHintNeverRevealsMoreThanFourChars() {
        XCTAssertEqual(NotionTokenValidator.hint(for: ntn), "…a1B2")
        XCTAssertEqual(NotionTokenValidator.hint(for: "ab"), "…")
    }
}

final class JWTExpiryTests: XCTestCase {
    private func jwt(payload: String) -> String {
        let b64 = Data(payload.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "eyJhbGciOiJIUzI1NiJ9.\(b64).signature"
    }

    func testReadsExpClaim() {
        XCTAssertEqual(JWTExpiry.expiry(of: jwt(payload: #"{"sub":"u","exp":1796000000}"#)),
                       Date(timeIntervalSince1970: 1_796_000_000))
    }

    func testPayloadNeedingPadding() {
        // Longueurs de payload variées → 0, 1 ou 2 caractères de padding à reconstituer.
        for extra in ["", "x", "xy"] {
            let token = jwt(payload: #"{"a":"\#(extra)","exp":1700000000}"#)
            XCTAssertEqual(JWTExpiry.expiry(of: token), Date(timeIntervalSince1970: 1_700_000_000))
        }
    }

    func testNonJWTReturnsNil() {
        XCTAssertNil(JWTExpiry.expiry(of: "opaque-refresh-token"))
    }

    func testMalformedPayloadReturnsNil() {
        XCTAssertNil(JWTExpiry.expiry(of: "a.%%%.c"))
        XCTAssertNil(JWTExpiry.expiry(of: jwt(payload: #"{"sub":"no exp"}"#)))
    }
}

final class PlaudSessionStatusTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testStatuses() {
        XCTAssertEqual(PlaudSessionStatus.evaluate(refreshExpiresAt: nil, now: now), .unknown)
        XCTAssertEqual(PlaudSessionStatus.evaluate(refreshExpiresAt: now.addingTimeInterval(-1), now: now), .expired)
        XCTAssertEqual(PlaudSessionStatus.evaluate(refreshExpiresAt: now.addingTimeInterval(86_400), now: now), .expiringSoon)
        XCTAssertEqual(PlaudSessionStatus.evaluate(refreshExpiresAt: now.addingTimeInterval(5 * 86_400), now: now), .ok)
    }
}
