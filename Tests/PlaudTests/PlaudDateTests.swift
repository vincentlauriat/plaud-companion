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

    func testRecordingDecodesDateOnceAndRoundTrips() throws {
        let json = #"{"id":"a1","name":"Point","created_at":"2026-11-30T16:00:59.157000","start_at":"2026-11-30T16:00:59.157000","duration":1000}"#
        let rec = try JSONDecoder().decode(Recording.self, from: Data(json.utf8))
        XCTAssertEqual(rec.date, PlaudDate.parse("2026-11-30T16:00:59.157000"))
        XCTAssertNotNil(rec.date)
        let again = try JSONDecoder().decode(Recording.self, from: JSONEncoder().encode(rec))
        XCTAssertEqual(again.id, "a1")
        XCTAssertEqual(again.startAt, rec.startAt)
        XCTAssertEqual(again.date, rec.date)
    }
}
