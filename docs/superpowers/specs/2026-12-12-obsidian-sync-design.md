# Obsidian sync — design

Date: 2026-12-12 · Status: draft, awaiting approval (builder check done)

## Intent

Vincent is building a single personal knowledge vault in Obsidian (`~/Documents/Odin`, empty today).
Plaud meeting recordings must land there automatically, alongside Karakeep bookmarks (separate
project, later) and other sources. The point is not storage: it is to search everything in one
place, get a per-person view of meetings for free, link meetings to bookmarks and projects, build
table views, and — the largest gain — let Claude read the vault as local Markdown to answer
questions ("what did Rami ask me in the last three months?"). That last goal is why the full
transcript must be in the vault.

## Goals

- One-way, incremental **Plaud → Obsidian** sync, side by side with the existing Notion sync.
- One Markdown note per recording, plus one transcript file per recording, in a user-chosen vault folder.
- Participants become `[[wikilinks]]` so Obsidian builds person pages through backlinks.
- Front matter usable by Obsidian Bases / Dataview.
- User text added to a note survives re-syncs.
- One sync action (⌥⌘S, auto-sync after refresh) feeds every configured destination.

## Non-goals

- iOS support (writing into an iCloud vault from iOS needs security-scoped bookmarks): step 2 if asked.
- Two-way sync (Obsidian edits never go back to Plaud).
- Karakeep or any other source: separate projects.
- Creating person notes, daily notes, dashboards or Bases views: the vault side is set up separately.
- Deleting vault files when a recording disappears from Plaud.

## Anti-goals

- Never overwrite or delete text the user wrote in the vault.
- Never write outside the chosen vault folder.
- Never rewrite files whose content did not change (no churn in Obsidian Sync / iCloud / git).
- No regression in Notion sync.

## Constraints

- macOS target only (`platform: macOS`, non-sandboxed: plain file writes are fine). The shared code
  must still compile for the iOS target (guard with `#if os(macOS)` where the UI or file access differs).
- Plaud API is read-only; note Markdown comes from pre-signed URLs that expire → fetch fresh at sync
  time, cache fallback, exactly like `syncToNotion`.
- Since Nov 2026, Plaud no longer exposes image URLs (`download_link_map` gone); notes carry
  `plaud://` links. Use `PlaudNoteLinks.forExport`. If a note still has a non-empty
  `downloadLinkMap`, download those images into the vault (links expire); otherwise there are no images.
- Localized UI strings (EN/FR/ZH) in `Strings.swift`.

## Approaches considered

| | Approach | Trade-off |
|---|---|---|
| **A (chosen)** | Extend Plaud Companion with an Obsidian destination | Reuses auth, fetch, cache, incremental-hash logic and the sync UI already built for Notion. One app to maintain. |
| B | Standalone script over the Plaud MCP / API | Duplicates auth and parsing; another process to schedule. |
| C | Obsidian community plugin | TypeScript rewrite of the Plaud client and OAuth; runs only while Obsidian is open. |

Vincent picked A.

## Decided design

### Settings (macOS)

New "Obsidian" section in `SettingsView`, next to Notion:
- Vault folder: chosen with an `NSOpenPanel` (directories only), stored as a path in `AppSettings`.
- Subfolder name, default `Réunions` (editable).
- Toggle: auto-sync after refresh (mirrors `notionAutoSync`).
- "Reset Obsidian sync state" button (clears the state file; files in the vault are untouched).
- `obsidianConfigured` = vault path set and exists.

### File layout in the vault

```
<vault>/<subfolder>/
  2026/
    2026-12-10 — Point projet Rami.md
    2026-12-10 — Point projet Rami (transcription).md
```

- Year folder from the recording date (`startAt ?? createdAt`, local time zone).
- File name: `YYYY-MM-DD — <displayName>`, sanitized (strip `/ \ : * ? " < > | # ^ [ ]`, trim, cap at ~120 chars).
- Name collision with another recording on the same day → append ` (2)`, ` (3)`.
- *(Claude's call)* File names are **fixed at creation**. If the Plaud title changes later, the file is
  not renamed (Obsidian only rewrites links for renames done inside Obsidian, so a rename would break
  links Vincent wrote elsewhere); the new title goes in the H1 and in `aliases:`, so `[[new title]]`
  still resolves.
- *(Claude's call)* **Re-adoption before creation:** each sync scans the vault's `.md` files for a
  `plaud_id` front-matter key and builds `plaud_id → path`. A recording whose file exists anywhere in
  the vault (moved or renamed by Vincent, state file lost or reset) is updated in place, never
  duplicated. The state file is a cache of this index plus hashes; "Reset" only forces rewrites.

### Meeting note format

```markdown
---
type: meeting
source: plaud
plaud_id: "…"
date: 2026-12-10T14:30:00+01:00
aliases: ["Point projet Rami"]
duration_min: 42
participants:
  - "[[Rami]]"
  - "[[Vincent]]"
transcript: "[[2026-12-10 — Point projet Rami (transcription)]]"
tags: [meeting, plaud]
---

# Point projet Rami

## Résumé
…the `auto_sum_note` "Summary" note…

## <note title 1>
…note markdown (PlaudNoteLinks.forExport)…

## <note title 2>
…

<!-- plaud-companion:end -->
## Mes notes

```

- Participants come from the speaker labels of the transcript (same source as `speakerIndex`),
  mapped through the **people table** below, then de-duplicated. Vincent himself is never listed
  (no person page for him): labels that map to the "self" entry are dropped.
  Generic labels Plaud emits for unidentified speakers ("Speaker 1", "Intervenant 2", …) are
  excluded from `participants` and kept as plain text in the transcript.
- Everything above `<!-- plaud-companion:end -->` is owned by the app and regenerated.
  Everything below the marker is the user's and is preserved byte for byte. If the marker is
  missing in an existing file (user deleted it), the app does not touch the file and reports it as a
  conflict in the sync report.

### People table (decided by Vincent)

A vault file `<vault>/<subfolder>/_personnes.md`, created by the app on first sync if missing and
**owned by Vincent afterwards** (the app never rewrites it once it exists). Format: a Markdown list
of `- <Plaud label> → <page name>` lines, plus one `- moi: <label>, <label>` line naming Vincent's
own labels (seeded with `Vincent, Vincent Lauriat`). Unknown labels pass through unchanged.

```markdown
# Personnes
Correspondance libellé Plaud → page Obsidian. Modifiable librement.

- moi: Vincent, Vincent Lauriat
- Rami B. → Rami
```

The parsed table is part of the content hash, so editing it updates the affected notes at the next sync.
The transcript file keeps the mapped names too (consistent search), except "self" labels which stay as-is.

### Transcript file format

```markdown
---
type: transcript
source: plaud
plaud_id: "…"
meeting: "[[2026-12-10 — Point projet Rami]]"
---

**[00:00] Rami** — …
**[00:42] Vincent** — …
```

- Uses the polished transcript when available, else raw segments; consecutive segments from the
  same speaker are merged into one paragraph. The file is entirely app-owned (overwritten when changed).

### Incremental sync

- New `ObsidianSyncStore` (actor) → `Application Support/Plaud/obsidian-sync.json`:
  `recordingID → { notePath (vault-relative), transcriptPath, contentHash, syncedAt }`.
- New `ObsidianSyncService` (actor) mirrors `NotionSyncService`: build app-owned note section +
  transcript, hash them (SHA-256), then per recording:
  - not found in state nor in the vault index → create;
  - hash differs → rewrite app-owned part (preserving user part) and transcript;
  - hash equal → skip.
- Writes are atomic (`Data.write(options: .atomic)`).
- Returns the existing `SyncReport` (created / updated / skipped / failed + errors); conflicts go in errors.

### Dates (prerequisite fix)

Plaud's `start_at` / `created_at` carry no time zone (`2026-11-30T16:00:59.157000`), so
`Recording.date` currently returns `nil` for every recording. They are UTC: parse them as UTC
(fractional seconds optional), then render in the local time zone. This fix also benefits the
existing list/date display.

### Cost per sync *(Claude's call)*

- Transcripts are cached on disk (`Application Support/Plaud/cache`, per recording id) once fetched.
- Auto-sync after refresh only processes recordings created in the last 30 days or not yet synced;
  ⌥⌘S processes everything.
- A failed transcript download counts the recording as failed and leaves its files untouched.

### Orchestration

- Refactor `RecordingsViewModel.syncToNotion` so the content assembly (fresh fetch, cache fallback,
  `ResolvedNote`s) is shared, and add transcript fetching for the Obsidian path.
- A single `syncAll(settings:)` runs each configured destination (Notion, Obsidian) in turn on the
  same assembled items; ⌥⌘S and `refreshAndAutoSync` call it. The menu item is renamed from
  "Sync to Notion" to "Sync" when Obsidian is configured.
- The sync report sheet shows one block per destination.

### Tests

- Pure functions in `PlaudTests`: file-name sanitizing, note rendering (front matter, sections,
  marker), user-section preservation on rewrite, generic-speaker filtering, transcript merging.
- Store round-trip and create/update/skip decision on a temp directory.

## Left to the builder

- Exact Swift type and file names beyond those above; how `AppSettings` persists the path.
- Exact regex for generic speaker labels (check real data in the cache).
- How the transcript is fetched during sync (reuse `getFile` + `fetchPolished`).
- Report UI layout.
