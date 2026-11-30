import XCTest

final class PlaudNoteLinksTests: XCTestCase {
    // Extrait réel (2026-11-27), raccourci.
    private let sample = """
    [](plaud://image?type=summaryCard&id=c_01a21e21d7217aee938856b34be92b77)

    [](plaud://highlight-card?title=R%C3%A9sum%C3%A9%20g%C3%A9n%C3%A9ral&detail=D%C3%A9tail)
    **Un échange de démonstration** porte sur une connexion MCP.

    - **Comportement observé** : la redirection revient en arrière. [](plaud://source?type=summary&fileId=f_dd3b&start_time=133040&end_time=158880&displayLabel=1&transcriptType=polish)
    - [ ] Vérifier le SSO [](plaud://source?type=summary&fileId=f_dd3b&start_time=3778610&end_time=3781570&displayLabel=4&transcriptType=polish)
    """

    func testDisplayRewritesEveryPlaudLink() {
        let out = PlaudNoteLinks.forDisplay(sample)
        XCTAssertFalse(out.contains("plaud://"))
        XCTAssertTrue(out.contains(PlaudNoteLinks.cardToken))
        XCTAssertTrue(out.contains("### Résumé général"))
        XCTAssertTrue(out.contains("la redirection revient en arrière. [02:13](plaud-source:133040)"))
        XCTAssertTrue(out.contains("- [ ] Vérifier le SSO [1:02:58](plaud-source:3778610)"))
        // Le texte qui suivait l'intitulé sur la même ligne est conservé, sur sa propre ligne.
        XCTAssertTrue(out.contains("\n**Un échange de démonstration** porte sur une connexion MCP."))
    }

    func testCardTokenStandsAloneOnItsLine() {
        let lines = PlaudNoteLinks.forDisplay(sample).components(separatedBy: "\n")
        XCTAssertTrue(lines.contains(PlaudNoteLinks.cardToken))
    }

    func testExportDropsCardsAndSourcesKeepsTitles() {
        let out = PlaudNoteLinks.forExport(sample)
        XCTAssertFalse(out.contains("plaud"))
        XCTAssertFalse(out.contains(PlaudNoteLinks.cardToken))
        XCTAssertTrue(out.contains("### Résumé général"))
        XCTAssertTrue(out.contains("- **Comportement observé** : la redirection revient en arrière.\n"))
        XCTAssertTrue(out.hasSuffix("- [ ] Vérifier le SSO"))
    }

    func testMarkdownWithoutPlaudLinksIsUnchanged() {
        let md = "# Titre\n\n- [lien](https://example.com) et ![img](https://x/y.png)\n"
        XCTAssertEqual(PlaudNoteLinks.forDisplay(md), md)
        XCTAssertEqual(PlaudNoteLinks.forExport(md), md)
    }

    func testUnknownKindIsRemoved() {
        XCTAssertEqual(PlaudNoteLinks.forDisplay("texte [](plaud://future?x=1)"), "texte")
    }

    func testSourceMsFromURL() {
        XCTAssertEqual(PlaudNoteLinks.sourceMs(from: URL(string: "plaud-source:133040")!), 133040)
        XCTAssertNil(PlaudNoteLinks.sourceMs(from: URL(string: "https://example.com")!))
    }

    func testTimecode() {
        XCTAssertEqual(PlaudNoteLinks.timecode(0), "00:00")
        XCTAssertEqual(PlaudNoteLinks.timecode(133_040), "02:13")
        XCTAssertEqual(PlaudNoteLinks.timecode(3_778_610), "1:02:58")
    }
}
