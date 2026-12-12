# Obsidian Sync Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a one-way, incremental Plaud → Obsidian vault sync (meeting note + transcript file per recording) to Plaud Companion on macOS, next to the existing Notion sync.

**Architecture:** A pure layer (`PlaudDate`, `ObsidianPeople`, `ObsidianRender`) compiled into `PlaudTests`, driven by value types only; a file layer (`ObsidianVault`, `ObsidianSyncStore`, `ObsidianSyncService`) tested on temp directories; then wiring in `RecordingsViewModel` (shared content assembly, `syncAll`), `AppSettings`, `SettingsView`, menu and report.

**Tech Stack:** Swift 5.9, SwiftUI, macOS 14+, XcodeGen (`project.yml`), XCTest, CryptoKit.

**Spec:** `docs/superpowers/specs/2026-12-12-obsidian-sync-design.md`

## Global Constraints

- Obsidian UI and file writes are macOS-only: wrap UI and sync entry points in `#if os(macOS)`; the `PlaudiOS` target must still build.
- Never write outside the chosen vault folder; never modify text below `<!-- plaud-companion:end -->`; never rewrite `_personnes.md` once it exists; never rewrite a file whose content is unchanged.
- File name: `YYYY-MM-DD — <title>` (em dash, spaces), strip `/ \ : * ? " < > | # ^ [ ]`, trim, cap 120 chars; transcript: `<base> (transcription).md`; collision → ` (2)`, ` (3)`.
- Default subfolder `Réunions`; year subfolder `YYYY`; people table `<vault>/<subfolder>/_personnes.md`, seeded `- moi: Vincent, Vincent Lauriat`.
- File names are fixed at creation; title changes go to H1 and `aliases:`.
- Plaud timestamps (`2026-11-30T16:00:59.157000`, no zone) are UTC; render dates in the local zone.
- Auto-sync after refresh: recordings with date in the last 30 days or not yet in state; ⌥⌘S: all.
- Writes atomic (`Data.write(to:options: .atomic)`), UTF-8.
- UI strings in EN/FR/ZH in `PlaudApp/Localization/Strings.swift`.
- Conventional commits, short English messages, **no `Co-Authored-By` trailer**. Work on branch `feat/obsidian-sync`.
- After changing `project.yml`: `xcodegen generate`.

Test command (used by every task):
`xcodebuild test -project Plaud.xcodeproj -scheme Plaud -destination 'platform=macOS,arch=arm64' -only-testing:PlaudTests/<Class> 2>&1 | tail -20`

## Review Focus

1. Vincent edits text below the marker, then the Plaud note changes → his text must survive byte for byte (test in Task 3).
2. The marker was deleted in an existing note → file untouched, reported as conflict (test in Task 5).
3. A note was moved to another vault folder and the state file was reset → updated in place, no ` (2)` duplicate (test in Task 5).
4. Two recordings on the same day with the same title → two distinct files, both stable across syncs (test in Task 5).
5. Title with `/`, `:` or `[[` and an empty title → valid file name, never an empty base (test in Task 3).

---

### Task 1: UTC date parsing for Plaud timestamps

**Files:**
- Create: `PlaudApp/Services/PlaudDate.swift`
- Modify: `PlaudApp/Models/Recording.swift` (`date` uses `PlaudDate.parse`)
- Modify: `project.yml` (add `PlaudApp/Services/PlaudDate.swift` to `PlaudTests` sources)
- Test: `Tests/PlaudTests/PlaudDateTests.swift`

**Interfaces:**
- Produces: `enum PlaudDate { static func parse(_ s: String) -> Date? }` — accepts with/without fractional seconds (1–6 digits), with/without zone suffix; no suffix = UTC.

- [ ] **Step 1: Write failing tests**

```swift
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
```

- [ ] **Step 2:** `xcodegen generate`, run `-only-testing:PlaudTests/PlaudDateTests` → FAIL (undefined `PlaudDate`).
- [ ] **Step 3:** Implement `PlaudDate.parse` (strip fraction to ≤3 digits or use `DateFormatter` with `en_US_POSIX`, UTC default). Make `Recording.date` return `PlaudDate.parse(startAt ?? createdAt)`.
- [ ] **Step 4:** Run tests → PASS. Build app: `xcodebuild -project Plaud.xcodeproj -scheme Plaud -configuration Debug build | tail -3` → `BUILD SUCCEEDED`.
- [ ] **Step 5:** Commit `fix: parse Plaud timestamps as UTC`.

---

### Task 2: People table

**Files:**
- Create: `PlaudApp/Services/Obsidian/ObsidianPeople.swift`
- Modify: `project.yml` (add `PlaudApp/Services/Obsidian` to `PlaudTests` sources; this folder must only contain pure files plus those of Tasks 3–5, which are Foundation-only)
- Test: `Tests/PlaudTests/ObsidianPeopleTests.swift`

**Interfaces:**
- Produces:
  - `struct ObsidianPeople: Equatable { var selfLabels: Set<String>; var map: [String: String] }`
  - `static func parse(_ markdown: String) -> ObsidianPeople` — lines `- moi: a, b` and `- label → page` (also accept `->`); trims; case-sensitive keys; ignores other lines.
  - `static let seed: String` — exact content:
    ```
    # Personnes
    Correspondance libellé Plaud → page Obsidian. Modifiable librement.

    - moi: Vincent, Vincent Lauriat
    ```
  - `func participants(from labels: [String]) -> [String]` — drop self labels (before and after mapping), map, drop generic labels matching `^(Speaker|Intervenant|Locuteur|说话人)\s*\d+$` (case-insensitive), de-dup, keep first-seen order.
  - `func displayName(for label: String) -> String` — mapped name, or label unchanged (used in transcripts; self labels unchanged).
  - `var signature: String` — stable string (sorted) for hashing.

- [ ] **Step 1: Failing tests**

```swift
let table = ObsidianPeople.parse(ObsidianPeople.seed + "- Rami B. → Rami\n- R. -> Rami\n")
func testSelfDropped() { XCTAssertEqual(table.participants(from: ["Vincent Lauriat", "Rami B."]), ["Rami"]) }
func testDedupAfterMap() { XCTAssertEqual(table.participants(from: ["Rami B.", "R.", "Rami"]), ["Rami"]) }
func testGenericDropped() { XCTAssertEqual(table.participants(from: ["Speaker 1", "Intervenant 2", "Anne"]), ["Anne"]) }
func testUnknownPassThrough() { XCTAssertEqual(table.displayName(for: "Zoé"), "Zoé") }
func testSignatureStable() { XCTAssertEqual(table.signature, ObsidianPeople.parse("- R. -> Rami\n- Rami B. → Rami\n- moi: Vincent Lauriat, Vincent").signature) }
```

- [ ] **Step 2:** `xcodegen generate`; run `ObsidianPeopleTests` → FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run → PASS.
- [ ] **Step 5:** Commit `feat: parse Obsidian people table`.

---

### Task 3: Rendering (file names, meeting note, transcript, user-part merge)

**Files:**
- Create: `PlaudApp/Services/Obsidian/ObsidianRender.swift`
- Test: `Tests/PlaudTests/ObsidianRenderTests.swift`

**Interfaces:**
- Consumes: `ObsidianPeople` (Task 2).
- Produces:
  - `struct ObsidianMeeting { let plaudID: String; let title: String; let date: Date?; let durationMs: Int?; let summary: String?; let notes: [(title: String, markdown: String)]; let speakerLabels: [String]; let segments: [ObsidianSegment] }`
  - `struct ObsidianSegment { let startMs: Int; let speaker: String?; let text: String }`
  - `enum ObsidianRender`:
    - `static let marker = "<!-- plaud-companion:end -->"`
    - `static func baseName(title: String, date: Date?, timeZone: TimeZone) -> String` — empty title after sanitizing → `Sans titre`; no date → `0000-00-00`.
    - `static func noteHead(_ m: ObsidianMeeting, people: ObsidianPeople, aliases: [String], transcriptBase: String, timeZone: TimeZone) -> String` — app-owned part, ends with `marker + "\n"`. Front matter keys in this order: `type: meeting`, `source: plaud`, `plaud_id: "<id>"`, `date: <ISO8601 with offset, local zone>`, `aliases: [...]` (JSON-style quoted list; omitted if empty), `duration_min: <round(ms/60000)>` (omitted if nil), `participants:` (YAML list of `"[[Name]]"`, omitted if empty), `transcript: "[[<transcriptBase>]]"`, `tags: [meeting, plaud]`. Then `# <title>`, `## Résumé` + summary (omitted if nil/empty), then `## <note title>` + markdown per note.
    - `static let userTail = "## Mes notes\n\n"` — appended after the marker on creation.
    - `static func merge(newHead: String, existing: String) -> String?` — returns `newHead + <existing text after first marker line>`; `nil` if marker absent.
    - `static func transcript(_ m: ObsidianMeeting, people: ObsidianPeople, meetingBase: String) -> String` — front matter `type: transcript`, `source: plaud`, `plaud_id`, `meeting: "[[<meetingBase>]]"`; then one paragraph per run of consecutive same-speaker segments: `**[mm:ss] Name** — text text` (`h:mm:ss` past one hour; speaker nil → `?`), paragraphs separated by a blank line.

- [ ] **Step 1: Failing tests** (fixed `TimeZone(identifier: "Europe/Paris")`)

```swift
func testBaseNameSanitizes() {
    let d = PlaudDate.parse("2026-12-10T13:30:00")!
    XCTAssertEqual(ObsidianRender.baseName(title: "Point: projet/[[Rami]]?", date: d, timeZone: paris), "2026-12-10 — Point projetRami")
    XCTAssertEqual(ObsidianRender.baseName(title: "  ##  ", date: d, timeZone: paris), "2026-12-10 — Sans titre")
    XCTAssertLessThanOrEqual(ObsidianRender.baseName(title: String(repeating: "a", count: 300), date: d, timeZone: paris).count, 120)
}
func testHeadFrontMatterAndMarker() {
    let head = ObsidianRender.noteHead(meeting, people: table, aliases: ["Point projet Rami"], transcriptBase: "2026-12-10 — Point projet Rami (transcription)", timeZone: paris)
    XCTAssertTrue(head.hasPrefix("---\ntype: meeting\nsource: plaud\nplaud_id: \"f_1\"\ndate: 2026-12-10T14:30:00+01:00\n"))
    XCTAssertTrue(head.contains("participants:\n  - \"[[Rami]]\"\n"))
    XCTAssertFalse(head.contains("[[Vincent"))
    XCTAssertTrue(head.contains("duration_min: 42\n"))
    XCTAssertTrue(head.contains("\n## Résumé\n"))
    XCTAssertTrue(head.hasSuffix(ObsidianRender.marker + "\n"))
}
func testMergeKeepsUserPartByteForByte() {
    let user = "## Mes notes\n\nRappeler Rami  \n- [ ] devis\n"
    let old = "old head\n" + ObsidianRender.marker + "\n" + user
    XCTAssertEqual(ObsidianRender.merge(newHead: "new head\n" + ObsidianRender.marker + "\n", existing: old),
                   "new head\n" + ObsidianRender.marker + "\n" + user)
}
func testMergeWithoutMarkerIsNil() { XCTAssertNil(ObsidianRender.merge(newHead: "x", existing: "no marker here")) }
func testTranscriptMergesRuns() {
    // segments: Rami B.@0 "a", Rami B.@1000 "b", Vincent@62000 "c"
    let t = ObsidianRender.transcript(meeting, people: table, meetingBase: "2026-12-10 — Point projet Rami")
    XCTAssertTrue(t.contains("meeting: \"[[2026-12-10 — Point projet Rami]]\""))
    XCTAssertTrue(t.contains("**[00:00] Rami** — a b\n\n**[01:02] Vincent** — c"))
}
```

- [ ] **Step 2:** Run `ObsidianRenderTests` → FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run → PASS.
- [ ] **Step 5:** Commit `feat: render Obsidian meeting notes and transcripts`.

---

### Task 4: Vault index and sync state

**Files:**
- Create: `PlaudApp/Services/Obsidian/ObsidianVault.swift`
- Create: `PlaudApp/Services/Obsidian/ObsidianSyncStore.swift`
- Test: `Tests/PlaudTests/ObsidianVaultTests.swift`

**Interfaces:**
- Produces:
  - `enum ObsidianVault { static func indexPlaudIDs(in vault: URL) -> [String: (note: URL?, transcript: URL?)] }` — walks all `.md` files (skip `.obsidian`, `.trash`), reads only the front matter (up to the second `---`), keys on `plaud_id`, routes by `type: meeting` / `type: transcript`.
  - `struct ObsidianSyncRecord: Codable { var recordingID: String; var notePath: String; var transcriptPath: String; var contentHash: String; var syncedAt: Date }` — vault-relative paths.
  - `actor ObsidianSyncStore { init(fileURL: URL); static let shared /* Application Support/Plaud/obsidian-sync.json */; func record(for id: String) -> ObsidianSyncRecord?; func upsert(_ r: ObsidianSyncRecord); func reset() }` — mirrors `NotionSyncStore`.

- [ ] **Step 1: Failing tests** on a `FileManager.default.temporaryDirectory` UUID folder: a meeting note in `Réunions/2026/`, its transcript in `Archive/` (moved), a non-Plaud note, a file inside `.obsidian/` with a `plaud_id` → `indexPlaudIDs` finds note + transcript for `f_1`, ignores the others. Store: upsert, re-instantiate on same file, `record(for:)` returns it; `reset()` empties.
- [ ] **Step 2:** Run `ObsidianVaultTests` → FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run → PASS.
- [ ] **Step 5:** Commit `feat: index Plaud notes in an Obsidian vault`.

---

### Task 5: Sync service

**Files:**
- Create: `PlaudApp/Services/Obsidian/ObsidianSyncService.swift`
- Test: `Tests/PlaudTests/ObsidianSyncServiceTests.swift`
- Note: `SyncReport` lives in `NotionModels.swift` (not in the test target). Move `SyncReport` into `PlaudApp/Models/SyncReport.swift` and add that file to `PlaudTests` sources.

**Interfaces:**
- Consumes: Tasks 2–4.
- Produces: `actor ObsidianSyncService { init(store: ObsidianSyncStore, timeZone: TimeZone = .current); func sync(meetings: [ObsidianMeeting], vault: URL, subfolder: String, progress: @Sendable (Int, Int) -> Void) async -> SyncReport }`.
  Per sync: create `<vault>/<subfolder>/_personnes.md` from `ObsidianPeople.seed` if absent, then parse it; build the vault index once. Per meeting:
  - hash = SHA-256 of `noteHead + "\n" + transcript + "\n" + people.signature` (computed with the paths that will be used);
  - locate: state record whose files exist → vault index → none;
  - none → create in `<subfolder>/<YYYY>/` with `baseName` (collision with an existing file → ` (2)`, ` (3)`…), note = head + `userTail`; aliases = `[]` at creation;
  - found & hash equal to stored → skipped;
  - found & different → aliases = `[title]` if the current base no longer ends with the sanitized title, else `[]`; `merge`; `nil` → `report.failed += 1`, error `"<file name>: marqueur absent, note non modifiée"`; otherwise write note + transcript (transcript path from index/state, or `<base> (transcription).md` next to note); `updated`;
  - upsert record with vault-relative paths.
  Errors per meeting are caught and counted as failed.

- [ ] **Step 1: Failing tests** (temp vault, temp store):
  - `testCreateThenSkip`: first sync → `created == 1`, two files exist, `_personnes.md` equals seed; second sync same input → `skipped == 1`, file modification dates unchanged.
  - `testUpdatePreservesUserNotes`: append `"perso\n"` to the note, change `summary`, sync → `updated == 1`, file ends with `"## Mes notes\n\nperso\n"`, contains new summary.
  - `testMissingMarkerIsConflict`: strip the marker line, change summary, sync → `failed == 1`, file content unchanged.
  - `testReadoptMovedNoteAfterReset`: move note + transcript to `<vault>/Archive/`, `store.reset()`, change summary, sync → `updated == 1`, no new file under `Réunions/`.
  - `testSameDaySameTitle`: two meetings `f_1`, `f_2` same date/title → files `… — Point.md` and `… — Point (2).md`; second sync → `skipped == 2`.
  - `testPeopleTableEditRewrites`: sync, append `- Rami B. → R. Bensaid` to `_personnes.md`, sync → `updated == 1`, note contains `"[[R. Bensaid]]"`; `_personnes.md` never rewritten by the app.
  - `testTitleChangeKeepsFileName`: sync, change title, sync → same path, front matter contains `aliases: ["<new title>"]`, H1 is the new title.
- [ ] **Step 2:** Run `ObsidianSyncServiceTests` → FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run → PASS; also run the whole `PlaudTests` suite → PASS.
- [ ] **Step 5:** Commit `feat: incremental Obsidian sync service`.

---

### Task 6: Content assembly, transcript cache, `syncAll`

**Files:**
- Modify: `PlaudApp/Services/PlaudCache.swift` (add `loadTranscript(id:) -> [TranscriptSegment]?`, `saveTranscript(id:segments:)`, cleared by `clearNotes`/`clearAll`)
- Modify: `PlaudApp/ViewModels/RecordingsViewModel.swift`

**Interfaces:**
- Consumes: `ObsidianSyncService`, `ObsidianMeeting`, `PlaudDate`.
- Produces (on `RecordingsViewModel`):
  - `func syncAll(settings: AppSettings, scope: SyncScope) async` with `enum SyncScope { case all, recent }` — `recent` = date within 30 days or no `ObsidianSyncStore` record (Notion keeps syncing all, as today).
  - `var syncReports: [(destination: String, report: SyncReport)]` replacing `syncReport` (keep `showSyncReport`).
  - `refreshAndAutoSync` calls `syncAll(scope: .recent)` when `notionAutoSync && notionConfigured` or `obsidianAutoSync && obsidianConfigured`, each destination gated by its own toggle; `syncToNotion` is folded into `syncAll`.
- Assembly per recording (shared): fresh `getFile`, cache fallback (unchanged logic); notes through `PlaudNoteLinks.forExport`. For Obsidian additionally: summary = note whose `dataType == "auto_sum_note"`, other notes as sections; segments = polished transcript (`fetchPolished`) else `detail.transcriptSegments`, cached via `PlaudCache` (use cache if present, fetch otherwise); speaker labels as in `extractSpeakers`. Images: if a note's `downloadLinkMap` is non-empty, download each image into `<vault>/<subfolder>/_attachments/<recordingID>-<file name>` and rewrite the Markdown path to `![[<that file name>]]` (the field disappeared from the API in Nov 2026, so this is normally a no-op). A transcript fetch failure skips that recording for Obsidian and adds one error to its report.

- [ ] **Step 1:** Implement; `#if os(macOS)` around the Obsidian branch.
- [ ] **Step 2:** Build macOS and iOS: `xcodebuild -project Plaud.xcodeproj -scheme Plaud build | tail -3` and `xcodebuild -project Plaud.xcodeproj -scheme PlaudiOS -destination 'generic/platform=iOS Simulator' build | tail -3` → both `BUILD SUCCEEDED`. Run `PlaudTests` → PASS.
- [ ] **Step 3:** Commit `feat: shared sync orchestration with Obsidian destination`.

---

### Task 7: Settings, menu, report UI

**Files:**
- Modify: `PlaudApp/Localization/Localization.swift` (`AppSettings`: `obsidianVaultPath: String`, `obsidianSubfolder: String` default `Réunions`, `obsidianAutoSync: Bool`, `obsidianConfigured` = path non-empty and directory exists; UserDefaults keys `obsidianVaultPath`, `obsidianSubfolder`, `obsidianAutoSync`; generalize `notionSyncSummary` → `syncSummary(_ report: SyncReport)`)
- Modify: `PlaudApp/Views/SettingsView.swift` (macOS-only "Obsidian" section: path label + "Choose…" `NSOpenPanel` directories-only, subfolder field, auto-sync toggle, "Reset Obsidian sync state" → `ObsidianSyncStore.shared.reset()`, help text)
- Modify: `PlaudApp/PlaudApp.swift` (menu item shown if either destination configured; title `sync_cmd` "Synchroniser" when Obsidian configured, else existing `sync_notion_cmd`; calls `syncAll(scope: .all)`; ⌥⌘S kept)
- Modify: `PlaudApp/Views/ContentView.swift` (alert lists one line block per destination: `"Notion"` / `"Obsidian"` + summary)
- Modify: `PlaudApp/Localization/Strings.swift` (keys `settings_obsidian`, `obsidian_vault`, `obsidian_choose`, `obsidian_subfolder`, `obsidian_autosync`, `obsidian_reset`, `obsidian_reset_done`, `obsidian_help`, `sync_cmd`, `sync_done` in fr/en/zh)

- [ ] **Step 1:** Implement.
- [ ] **Step 2:** Build macOS + iOS (commands of Task 6) → `BUILD SUCCEEDED`.
- [ ] **Step 3:** Commit `feat: Obsidian settings and sync command`.

---

### Task 8: End-to-end check on the real vault and docs

**Files:**
- Modify: `README.md` (Features table row, "Obsidian sync" section, How it works diagram, project layout, roadmap), `CHANGES.md`, `TODOS.md`, `MEMORY.md`, `ARCHITECTURE.md`

- [ ] **Step 1:** Launch the Debug build (`open build/…/Plaud Companion.app` or from DerivedData), set vault `~/Documents/Odin`, run ⌥⌘S.
- [ ] **Step 2:** Verify: `ls ~/Documents/Odin/Réunions/2026 | head`, count of `.md` files ≈ 2 × recordings with a date, `_personnes.md` equals seed, one note opened in Obsidian shows properties and a working transcript link. Run ⌥⌘S again → report all skipped; `find ~/Documents/Odin -newer <marker file>` empty. Screenshot one note in Obsidian and look at it.
- [ ] **Step 3:** Update docs; commit `docs: document Obsidian sync`.
- [ ] **Step 4:** Push branch, open PR, wait for CI, squash-merge (pre-authorized on Vincent's repo).
