import XCTest

final class ObsidianPeopleTests: XCTestCase {
    let table = ObsidianPeople.parse(ObsidianPeople.seed + "- Rami B. → Rami\n- R. -> Rami\n")

    func testSelfDropped() { XCTAssertEqual(table.participants(from: ["Vincent Lauriat", "Rami B."]), ["Rami"]) }
    func testDedupAfterMap() { XCTAssertEqual(table.participants(from: ["Rami B.", "R.", "Rami"]), ["Rami"]) }
    func testGenericDropped() { XCTAssertEqual(table.participants(from: ["Speaker 1", "Intervenant 2", "Anne"]), ["Anne"]) }
    func testUnknownPassThrough() { XCTAssertEqual(table.displayName(for: "Zoé"), "Zoé") }
    func testSignatureStable() {
        XCTAssertEqual(table.signature, ObsidianPeople.parse("- R. -> Rami\n- Rami B. → Rami\n- moi: Vincent Lauriat, Vincent").signature)
    }
}
