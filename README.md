<div align="center">

# Plaud Companion

**A native macOS app to browse, read, and sync your [Plaud](https://www.plaud.ai) voice‑recording notes — and push them to Notion.**

[![Release](https://img.shields.io/github/v/release/vincentlauriat/plaud-companion?label=release&color=FF7A45)](https://github.com/vincentlauriat/plaud-companion/releases)
[![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-black)](https://www.apple.com/macos)
[![Swift](https://img.shields.io/badge/Swift-5.9-orange)](https://swift.org)
[![SwiftUI](https://img.shields.io/badge/UI-SwiftUI-blue)]()
[![License](https://img.shields.io/badge/license-MIT-green)](#-license)
[![Website](https://img.shields.io/badge/website-plaud--companion-FF7A45)](https://vincentlauriat.github.io/plaud-companion/)

**[🌐 plaud‑companion landing page →](https://vincentlauriat.github.io/plaud-companion/)**

</div>

> [!NOTE]
> **Unofficial project.** Plaud Companion is a third‑party app and is **not affiliated with, endorsed by, or supported by Plaud.** It talks to Plaud's official **third‑party read‑only API** using your own credentials.

---

## 📖 Table of contents

- [What is Plaud Companion?](#-what-is-plaud-companion)
- [Features at a glance](#-features-at-a-glance)
- [Screenshots](#-screenshots)
- [How it works](#-how-it-works)
- [Installation](#-installation)
- [First launch & authentication](#-first-launch--authentication)
- [Using the app](#-using-the-app)
- [Notion sync (one‑way, incremental)](#-notion-sync-one-way-incremental)
- [Privacy & security](#-privacy--security)
- [Project layout](#-project-layout)
- [Roadmap](#-roadmap)
- [Contributing](#-contributing)
- [License](#-license)

---

## 🧐 What is Plaud Companion?

Plaud devices record audio and the Plaud cloud turns it into **AI summaries, structured notes, and transcriptions**. The official mobile/web apps are great for capture — but if you live on a Mac and want to **read, search, archive, and reuse** that content, you're stuck switching contexts.

**Plaud Companion** is a small, fast, native macOS app that:

- 📂 Lists **all your recordings**, grouped by date, with instant search.
- 📝 Shows the **AI summary**, the **AI notes** (nicely rendered Markdown), and the **full transcription**.
- 🗣️ Breaks down **who spoke and for how long** (speaker stats).
- 👥 Lets you **browse recordings by person** — a directory built from the speakers detected in your meetings.
- 🧭 Lets you click a chapter in the **outline** to jump straight to the matching transcript segments.
- 🔄 **Syncs everything to Notion** — one direction, only what changed, so you never re‑copy the same notes twice.
- 🌍 Speaks **English, French and Chinese**, follows light/dark mode, and works offline thanks to a local cache.

It is **read‑only** against Plaud (it never edits or deletes anything in your Plaud account) and stores nothing in the cloud of its own.

---

## ✨ Features at a glance

| Area | What you get |
|---|---|
| **Recordings list** | Paginated load of every recording, grouped into *Today / This week / Earlier*, with live search and a cache indicator. |
| **Summary tab** | The Plaud AI summary, rendered as clean HTML (headings, lists, quotes, code, **images**). |
| **AI Notes tab** | **All** note types (summary, key points, every template note) via a **dropdown**, with rich Markdown — headings, **task checkboxes**, links, code, tables — and **inline images** you can save to disk. Export any note to **Word (.docx)** with its layout and images. |
| **Timestamps in notes** | Plaud's source references in a note become clickable timestamps that open the transcript at that passage. Summary cards (rendered only by the Plaud app, not exposed by its API) show as a placeholder. |
| **Transcription tab** | Three views: **Raw** (with timestamps & speakers), **Polished** (Plaud's cleaned‑up version), and **Outline** (chapters). |
| **Interactive outline** | Click a chapter → it expands and shows the raw transcript segments that fall within its time range. |
| **Speakers tab** | Per‑speaker talk time, percentage, and number of interventions, with progress bars. |
| **People view** | Switch the sidebar to **People** to browse a **directory of speakers** built from your meetings: pick a person to see every recording they took part in, then jump to its detail. The index fills in **progressively** as you open recordings, or all at once with **Index all**. |
| **Always up to date** | Opening a recording revalidates it in the background; a per‑recording **Refresh** button and a **Clear cache** action force a re‑download (e.g. after renaming speakers in Plaud). |
| **Connection health** | Plaud session end date in Settings and a sidebar banner 2 days before it expires; the Notion token is validated before it is saved, so a stray keystroke can't wipe it. |
| **Notion sync** | One‑way **Plaud → Notion**, incremental (diff by content hash), works with a **database** *or* a **page**, auto‑fills table columns, pushes **every note in full** and **uploads images** as persistent Notion files. |
| **Local cache** | Recordings and notes are cached under *Application Support* for instant reopening and offline reading. |
| **Localization** | English 🇬🇧 · French 🇫🇷 · Chinese 🇨🇳, plus *follow system language*. |
| **Appearance** | Light · Dark · System. |
| **Native design** | Follows Apple's Human Interface Guidelines: layered **Liquid Glass** app icon (default, dark, tinted, clear), notes that follow **Dynamic Type**, your **accent color** and **Increase Contrast**, VoiceOver-friendly transcript, adaptive layout on **iPhone Duo** (folded / unfolded). On Mac: a **Recording** menu with shortcuts (⌘R refresh list, ⇧⌘R refresh recording, ⌥⌘S Notion sync, ⌘1–⌘4 tabs). On iPhone: pull to refresh, haptic feedback after a sync. |

---

## 📸 Screenshots

> _Add your own screenshots here once the repo is public._
>
> Suggested shots: the recordings list, the Summary tab, the Transcription/Outline tab, the Speakers tab, and the Notion settings panel. Drop the images in a `docs/` folder and reference them, e.g.:

```markdown
![Recordings list](docs/screenshot-list.png)
![Summary tab](docs/screenshot-summary.png)
![Notion settings](docs/screenshot-notion.png)
```

---

## ⚙️ How it works

```
┌──────────────────────────────┐
│  Plaud Companion (this app)  │   SwiftUI · macOS 14+
│  Models · Services · Views   │
└───────────────┬──────────────┘
                │ reads OAuth token from ~/.plaud/tokens-mcp.json
                │ (shared with the Plaud MCP server)
        ┌───────┴────────┐
        ▼                ▼
  Plaud third‑party   Notion API
  API (READ‑ONLY)     (v1, create/update pages)
```

- **Authentication** is shared with the [Plaud MCP server](https://www.npmjs.com/package/@plaud-ai/mcp): the app reads (and refreshes) the OAuth token stored in `~/.plaud/tokens-mcp.json`. You log in once via the MCP, and the app reuses that session.
- **Plaud access is read‑only.** The app only calls `GET …/files`. It cannot change or delete anything in your Plaud account.
- **A local cache** (`~/Library/Application Support/Plaud/`) keeps the recordings list and the AI notes so reopening is instant and works offline.
- **Notion sync** keeps a tiny local state file (`notion-sync.json`) so it knows what has already been pushed and only writes what changed.

---

## 📦 Installation

### Requirements

- **macOS 14 (Sonoma) or later**
- For building from source: **Xcode 15+** and **[XcodeGen](https://github.com/yonaskolb/XcodeGen)** (`brew install xcodegen`)

### Option A — Download (recommended)

A **signed & notarized** `.dmg` is published on the [**Releases**](https://github.com/vincentlauriat/plaud-companion/releases) page:

1. Download `PlaudCompanion-<version>.dmg` from the latest release.
2. Open it and drag **Plaud Companion** into your `Applications` folder.
3. Launch it normally — because the app is notarized by Apple, Gatekeeper opens it without warnings.

Starting with **v1.2.0**, the app updates itself: it checks for new releases daily (Sparkle) and
offers them in place — installs always require your confirmation. You can also trigger a check via
**Plaud Companion → Check for Updates…**.

> _Maintainers: see [`RELEASE.md`](RELEASE.md) for the signing/notarization pipeline._

### Option B — Build from source

```bash
# 1. Clone
git clone https://github.com/vincentlauriat/plaud-companion.git
cd plaud-companion

# 2. Generate the Xcode project (required after any source change)
xcodegen generate

# 3a. Build & run in Xcode
open Plaud.xcodeproj
#     then press ⌘R

# 3b. …or build from the command line
xcodebuild -project Plaud.xcodeproj -scheme Plaud -configuration Debug build
# unit tests (token validation, JWT expiry, session status)
xcodebuild test -project Plaud.xcodeproj -scheme Plaud -destination 'platform=macOS,arch=arm64'
```

The produced app bundle is **`Plaud Companion.app`** (the Xcode target/scheme is named `Plaud`).

> Maintainers building a distributable DMG: run `./Scripts/release.sh <version>` — see [`RELEASE.md`](RELEASE.md).

---

## 🔐 First launch & authentication

Plaud Companion does **not** ask for your Plaud password. Instead it reuses the session created by the **Plaud MCP server**, stored at `~/.plaud/tokens-mcp.json`.

**The simplest way to create that session today is via [Claude Code](https://claude.com/claude-code) with the Plaud MCP configured:**

1. Install the Plaud MCP (`npx @plaud-ai/mcp`) and configure it in your MCP client.
2. Run the MCP `login` tool once — this writes `~/.plaud/tokens-mcp.json`.
3. Launch Plaud Companion. It reads the token, refreshes it automatically when needed, and your recordings appear.

> [!TIP]
> If the list is empty and you see an authentication error, your token is missing or expired. Re‑run the MCP `login` step, then hit **Refresh** in the app.

The Plaud session stays alive as long as the app is used at least once every **7 days** (sliding refresh token). **Settings → Plaud account** shows *Session valid until …*, and a banner appears in the sidebar **2 days** before it ends, so you can open the app or sign in again in time.

---

## 🖱️ Using the app

- **Browse** — the sidebar lists every recording, grouped by date. Type in the search box to filter by name. A small badge marks recordings whose notes are cached locally.
- **Browse by person** — flip the sidebar's **Meetings / People** switch to **People**: you get a directory of speakers, each with the number of meetings they appear in. Pick a person to see all their recordings, then select one to open its detail. The directory builds up as you open recordings; use **Index all** to fill it in one pass. *(Speaker labels come from Plaud's diarization — rename speakers in Plaud and hit Refresh to get real names everywhere.)*
- **Refresh** — the toolbar refresh button re‑fetches the full list from Plaud.
- **Read** — select a recording to open the detail view with four tabs:
  - **Summary** — the AI summary.
  - **AI Notes** — pick any note from the **dropdown** (summary, key points, template notes); rich Markdown with **inline images** you can save to disk (**Save images**), or export the note to **Word (.docx)** with layout + images (**Export to Word**).
  - **Transcription** — switch between **Raw**, **Polished**, and **Outline**.
  - **Speakers** — talk‑time statistics per speaker.
- **Keep it fresh** — opening a recording revalidates it in the background. Use the **Refresh** button in the detail header to force a re‑download of a single recording (handy after you rename speakers or edit notes in Plaud).
- **Explore the outline** — in the **Outline** sub‑tab, click any chapter to expand it and reveal the transcript lines (timestamp · speaker · text) that belong to that chapter's time range.
- **Settings** (`⌘,`) — appearance, language, **Clear cache**, and the **Notion** panel (below).

---

## 🔄 Notion sync (one‑way, incremental)

Push your Plaud notes into Notion and keep them up to date — **without re‑copying everything every time.**

### What it does

- **Direction:** Plaud → Notion only. Your Plaud data is never modified.
- **Incremental:** each recording's content is hashed (SHA‑256). On every sync the app **creates** missing pages, **updates** only the ones whose content changed, and **skips** the rest.
- **Self‑healing:** before syncing, the app checks which pages still exist in Notion. If you deleted some, they are **recreated** automatically.
- **Flexible target:** the ID you provide can be a **database** *or* a **page** — the app detects which and behaves accordingly.

### Setup (one time)

1. Go to **[notion.so/my-integrations](https://www.notion.so/my-integrations)** → **New integration** → copy the **Internal Integration Secret** (the token).
2. Open the Notion **database or page** you want to sync into → menu **•••** → **Connections** → add your integration. *(Without this step Notion returns a 404.)*
3. Copy the **URL** of that database/page from your browser.
4. In Plaud Companion: **Settings → Notion**, paste the **URL** (the app extracts the ID itself — full URL or raw ID both work), then paste the **token** and click **Save**. The token is checked (`ntn_…` or `secret_…`) before it is stored in the Keychain, and the connection is tested right away. Typing in the field never overwrites the saved token until you click **Save**; **Remove** deletes it.
5. Click **Sync** (in the recordings toolbar). Optionally enable **Sync after each refresh**.

### Database vs page

| You point at a… | Result |
|---|---|
| **Database** (e.g. a full‑page table) | Each recording becomes a **row** in the table. The title goes in the title column; extra columns are auto‑filled (see below). |
| **Page** | Each recording becomes a **sub‑page** inside that page. |

### Automatic column mapping (databases only)

If your database has columns matching these rules, the app fills them in addition to the title:

| Column type in Notion | Column name contains… | Filled with |
|---|---|---|
| **Date** | _(any name)_ | the recording's date |
| **Number** | `duration` / `length` / `durée` / `时长` | duration in **minutes** |
| **Text** | `plaud` | the Plaud recording ID (handy for de‑duplication) |

Columns that don't exist or aren't recognized are simply ignored — so this works with **any** database schema. Add a recognized column later and the next sync updates existing rows to fill it.

### What gets pushed

- **Title** = recording name
- **Body** = a metadata line (date · duration) + **every AI note** (summary, key points, and each template note), converted to Notion blocks — headings, **checkboxes as native `to_do`**, lists, quotes, code, tables
- **Images** in the notes are **uploaded to Notion as files** (file‑upload API), so they stay visible instead of breaking when Plaud's temporary links expire
- _(Transcriptions are not pushed by default — see the roadmap.)_

### Resetting

**Settings → Notion → Reset sync state** clears the local mapping. The next sync recreates every page from scratch — useful if you deleted everything in Notion and want a clean rebuild.

---

## 🛡️ Privacy & security

- **Your Plaud token** lives only in `~/.plaud/tokens-mcp.json` (shared with the MCP). It is never displayed, logged, or sent anywhere except to Plaud's own API.
- **Your Notion token** is stored in the **macOS Keychain** — never in plain text, never logged.
- **No telemetry.** The app makes no network calls other than to Plaud (read‑only) and, if you configure it, Notion.
- **Read‑only on Plaud.** The app cannot modify or delete your recordings.

---

## 🗂️ Project layout

```
plaud-companion/
├── PlaudApp/
│   ├── PlaudApp.swift              # @main entry point
│   ├── Models/                     # Recording, NoteSection, NotionModels…
│   ├── Services/                   # actors: PlaudAPI, TokenStore, PlaudCache,
│   │                               #         NotionAPI, NotionSyncService,
│   │                               #         NotionSyncStore, Keychain, MarkdownToNotion
│   ├── ViewModels/                 # RecordingsViewModel (@Observable @MainActor)
│   ├── Views/                      # ContentView, RecordingListView, RecordingDetailView,
│   │                               # NotesView, TranscriptView, InterlocutorsView,
│   │                               # MarkdownWebView, SettingsView…
│   ├── Localization/               # Strings (en/fr/zh) + AppSettings
│   └── Assets.xcassets/            # app icon
├── Scripts/
│   ├── release.sh                  # build → sign → DMG → notarize → staple
│   └── make-dmg-background.swift   # generates the DMG installer background
├── plaud                           # optional Python CLI (terminal browser)
├── project.yml                     # XcodeGen project definition
├── RELEASE.md                      # release / notarization guide
└── README.md
```

**Architecture in one line:** SwiftUI views → an `@Observable` view model → `actor`‑based services for networking, caching, auth, and Notion sync. See [`ARCHITECTURE.md`](ARCHITECTURE.md) for the full picture.

---

## 🗺️ Roadmap

- [x] Recordings list, search, date grouping, local cache
- [x] Summary / AI Notes / Transcription (Raw · Polished · Outline) / Speakers tabs
- [x] Clean Markdown rendering (WebView) — headings, task checkboxes, links, code, tables, images
- [x] Show **all** AI notes per recording (dropdown) + render & **export note images**
- [x] **Export a note to Word (.docx)** with layout and embedded images
- [x] Interactive outline → transcript drill‑down
- [x] Per‑recording refresh + stale‑while‑revalidate + clear‑cache
- [x] **One‑way incremental Notion sync** (database or page, auto column mapping)
- [x] Push **full note content + images** to Notion (persistent file uploads)
- [x] **Browse recordings by person** (People directory from speaker diarization)
- [x] Prebuilt signed `.dmg` on the Releases page
- [x] **Automatic updates** (Sparkle 2, EdDSA-signed appcast) + Plaud account status in Settings
- [x] **Connection health**: Notion token validated before saving, Plaud session expiry warning
- [ ] **In‑app Plaud sign‑in** (OAuth PKCE) — implemented, enabled once Plaud issues a dedicated OAuth client
- [ ] Cache raw transcription & outline (currently re‑fetched per open)
- [ ] Built‑in audio player synced to transcript timestamps
- [ ] Export a recording to Markdown / PDF
- [ ] Optionally push transcriptions to Notion
- [ ] Configurable Notion column names (instead of heuristics)

---

## 🤝 Contributing

Issues and pull requests are welcome! If you build from source:

1. Make your changes under `PlaudApp/`.
2. Run `xcodegen generate` if you added/removed files.
3. Build (`xcodebuild … build` or ⌘R in Xcode) before opening a PR.

Please keep code identifiers and commit messages in **English**.

---

## 📄 License

Released under the **MIT License**. See [`LICENSE`](LICENSE) for details.

---

<div align="center">

Made with ❤️ for Plaud users on macOS · _Not affiliated with Plaud._

</div>
