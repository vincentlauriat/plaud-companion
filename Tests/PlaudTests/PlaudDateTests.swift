import XCTest

final class PlaudDateTests: XCTestCase {
    func testNoZoneIsUTC() {
        let d = PlaudDate.parse("2026-11-30T16:00:59.157000")!
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        XCTAssertEqual(c.component(.hour, from: d), 16)
        XCTAssertEqual(c.component(.second, from: d), 59)
    }
    func testNoFraction() { XCTAssertNotNil(PlaudDate.parse("2026-11-30T16:00:59")) }
    func testWithZone() {
        XCTAssertEqual(PlaudDate.parse("2026-11-30T17:00:59+01:00"), PlaudDate.parse("2026-11-30T16:00:59"))
    }
    func testGarbage() { XCTAssertNil(PlaudDate.parse("hier")) }
}
