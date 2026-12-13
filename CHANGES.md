# CHANGES

## 2026-12-01 — Release v1.4.0

### Changed
- Version 1.4.0, build 50 (Apple HIG design pass, PR #12). Notarization `Accepted`, stapled, `spctl` accepted
  (Notarized Developer ID), `codesign --deep --strict` OK, layered icon embedded (`AppIcon.icns` + `Assets.car`),
  DMG layout present. Sparkle-signed, appcast updated.

## 2026-12-01 — Apple HIG design pass (branch feat/hig-design)

### Changed
- Notes (WKWebView CSS): iOS text uses `-apple-system-body` so it follows Dynamic Type (macOS keeps 13px);
  hard-coded blues replaced by the user's accent color (`controlAccentColor` / `tintColor`, light + dark)
  injected as `--accent`; `prefers-contrast: more` darkens secondary text and rules.
- Recording refresh moved from the detail header to the toolbar (`Label` title + symbol, as HIG asks for
  iPhone Duo vertical toolbars and overflow menus).
- Accessibility: transcript row and list row are each one VoiceOver element; the "cached" icon has a label
  (not color only); chapter badge scales with Dynamic Type (`@ScaledMetric`); "(sans titre)" localized.

### Added
- macOS menu "Recording": Refresh List ⌘R, Refresh Recording ⇧⌘R, Sync with Notion ⌥⌘S; tabs ⌘1–⌘4 in
  View. Routed to the active window with `focusedSceneValue`.
- iOS: pull to refresh on the meeting list; haptic feedback when a Notion sync ends (success / warning).

### Fixed (review)
- Notion sync report + haptic moved to the window (`ContentView`): a sync started from the menu in
  People mode no longer loses its report. `vm.refreshAndAutoSync` shared by button, ⌘R and pull to refresh;
  the auto-sync runs in its own task (no long spinner, not cancelled with the list). `refresh()` ignores
  overlapping calls. Menu sync disabled while the list loads. High-contrast accent in notes.
- App icon: layered `AppIcon.icon` (gradient fill #FFAE56→#FF7241, glass waveform SVG layer,
  `squares: shared`), replaces `AppIcon.appiconset`.

### Decisions
- Deployment targets unchanged (iOS 17 / macOS 14). No custom `.glassEffect`: standard components get
  Liquid Glass from the Xcode 27 SDK. Toolbar `visibilityPriority` (iOS 27) not used: at most 3 items, no overflow.
- No row context menu / swipe actions: no per-row action exists yet that would justify one.

## 2026-11-30 — Release v1.3.1

### Changed
- Version 1.3.1, build 48 (Plaud note links, PR #10). Notarization `Accepted`, stapled, `spctl` accepted
  (Notarized Developer ID), `codesign --deep --strict` OK, DMG layout present. Sparkle-signed, appcast updated.

## 2026-11-30 — Plaud note links (images no longer visible)

### Fixed
- Notes showed no images: since November 2026 the Plaud API no longer returns `download_link_map`
  (0 of 503 cached notes, 0 of the 40 latest). Notes now embed internal links instead:
  `[](plaud://image?type=summaryCard&id=…)` (summary card, no URL exposed by the public API or the MCP),
  `[](plaud://highlight-card?title=…)` and `[](plaud://source?…&start_time=…)`.
- New `PlaudNoteLinks` (pure, tested): for display, a summary card becomes a placeholder box ("only visible
  in the Plaud app"), a highlight card becomes a `###` heading, a source becomes a clickable timestamp chip
  that opens the raw transcript at that passage (scrolled and highlighted). For Word export and Notion
  sync the links are stripped (headings kept): Notion pages are updated once, since their content hash changes.
- Web links in notes now open in the default browser instead of inside the note view.
- Review follow-ups: transcript rows are a flat lazy list with stable ids so the jump reaches any passage
  (deferred scroll); pending jump cleared on recording change; balanced parentheses allowed in link queries;
  card/heading links in table rows removed inline; no stray list marker left; non-web schemes (mailto…)
  handed to the system. 23 tests.

## 2026-11-30 — Release v1.3.0

### Changed
- `Scripts/release.sh` builds the DMG layout with `dmgbuild` (hash-pinned venv, `Scripts/dmg-settings.py`,
  same setup as ClaudeCockpit) instead of the Finder AppleScript.
- Version 1.3.0, build 45. Notarization `Accepted` (submission 36f4e0ea), stapled, `spctl` accepted
  (Notarized Developer ID), `codesign --deep --strict` OK. Sparkle-signed, `appcast.xml` updated.

## 2026-11-30 — Connection reliability

### Fixed
- Notion token field wrote to the Keychain on every keystroke (`AppSettings.notionToken` `didSet` bound to the
  `SecureField`): two stray keys replaced the token and Notion answered 401. The field is now a local draft,
  saved only on **Save** / Enter, after `NotionTokenValidator` checks it; the connection test runs right after.
  Saved token shown as its last 4 characters; separate **Remove** button.

### Added
- Plaud session expiry: `refreshExpiresAt` read from the refresh token JWT `exp`; Settings shows
  "Session valid until …" (orange < 2 days, red expired); sidebar banner 2 days before the end.
- `PlaudTests` unit target (13 tests): token validator, JWT expiry decoding, session status.
  The 2-character regression test fails when the length rule is removed (checked).

- Review follow-ups: banner re-reads the session date on app activation and after a manual
  "Refresh now" (`.plaudTokenDidChange`); expired session reads "Session expired on …"; validation error
  clears while editing; **Remove** asks for confirmation.

### Decisions
- No local notification at D-1: it would need a notification permission prompt; the banner is enough.
## 2026-11-26 — Plaud session reconnected

### Fixed
- Plaud tokens had expired (access 2026-10-21, refresh 2026-10-27, unused > 7 days). Reconnected via `mcp__plaud__login`; new access token valid until 2026-11-27 18:05, refresh token until 2026-12-03 18:05. `get_current_user` confirmed.

## 2026-10-20 — Analysis: in-app Plaud re-login

### Fixed
- Plaud session reconnected again via `mcp__plaud__login` (MCP returned "Not authenticated").

### Decisions
- Analysed `@plaud-ai/mcp` 0.3.14 OAuth flow: public client (empty secret), PKCE S256, loopback
  redirect `http://localhost:8199/auth/callback`. A native in-app login is feasible on macOS;
  plan in `PLAN.md` (option A), pending Vincent's approval on reusing the MCP client_id.
- Vincent chose a **dedicated OAuth client** instead of reusing the MCP one. No self-service
  registration exists at Plaud → client must be requested from Plaud; implementation blocked on it.

### Added
- `PlaudOAuth.swift` (macOS): in-app Plaud sign-in, OAuth code + PKCE S256, loopback listener
  on `localhost:8199` (IPv4 + IPv6), token exchange, tokens saved to `~/.plaud/tokens-mcp.json`.
  Enabled only when `PlaudOAuthClientID` (Info.plist, empty for now) is set.
- Settings → Plaud account: "Sign in to Plaud…" button + help text (FR/EN/ZH); list reloads
  after sign-in (`.plaudDidLogin`).

### Changed
- `TokenStore`: new `store(_:)`; `save` creates `~/.plaud` 0700 and the file 0600 when missing;
  after a failed refresh, re-reads the file in case the MCP or a login rewrote it.
- `PlaudError` messages point to the in-app sign-in when configured, else to the MCP login.

### Verified
- `xcodebuild` macOS + iOS: BUILD SUCCEEDED. Callback server harness: callback received via
  `127.0.0.1`, `[::1]` and `localhost`, other paths → 404, port already in use → `listenFailed`.
  End-to-end sign-in not testable until Plaud issues the client_id.
- Code review (separate pass) fixes: sign-in cancellable (Cancel button, cancelled when Settings
  closes); no `allowLocalEndpointReuse` so a concurrent MCP login fails fast; callback server ignores
  requests with a wrong `state` (400) instead of aborting; neutral browser page; token file written
  via temp file 0600 + rename, dir/file permissions re-applied on every save; `SecRandomCopyBytes`
  checked; ASCII-only form encoding. Re-verified: both builds, harness (state filter, cancel frees
  the port, busy port → `listenFailed`), save test (0700/0600, no temp file left).
- Open question for Plaud: token endpoint must accept a public client (empty secret in Basic auth).

### Released / Process
- PR #3 squash-merged into `main` (`8f989bd`). Gmail draft of the OAuth client request created
  (recipient to fill by Vincent). README roadmap: in-app sign-in listed as pending the Plaud client.

## 2026-09-01 — Reconnexion Plaud (token expiré) + durée de vie des tokens documentée

### Fixed
- **Session Plaud reconnectée** : `~/.plaud/tokens-mcp.json` était périmé de bout en bout —
  `access_token` expiré le 2026-08-21, `refresh_token` expiré le **2026-08-27**. Une fois le refresh
  token expiré, `TokenStore.refresh()` n'a plus aucun recours (le POST `/oauth/.../refresh` échoue) :
  ni le rafraîchissement automatique, ni le bouton « Renouveler le token » des Réglages ne peuvent
  rétablir la session. Reconnexion par `login` MCP Plaud (OAuth navigateur), qui réécrit le fichier.

### Decisions
- **Durée de vie des tokens Plaud mesurée (décodage des `exp` JWT)** : access token **24 h**,
  refresh token **7 jours** glissants depuis l'émission. Conséquence : l'app se rafraîchit toute
  seule tant qu'elle est utilisée au moins une fois par semaine ; au-delà, un login MCP est
  **obligatoire** et aucune UI de l'app ne peut y suppléer. Diagnostic à faire en local (décoder
  `exp` des deux JWT) plutôt qu'en appelant l'endpoint de refresh — un appel manuel consommerait
  le refresh token en cas de rotation côté serveur.

## 2026-08-20 — Release v1.2.0 (première avec auto-update)

### Released
- **v1.2.0** publiée : bump `MARKETING_VERSION` 1.1.0 → 1.2.0, pipeline complet
  (`Scripts/release.sh 1.2.0` : build 32, sign Developer ID + Hardened Runtime, DMG 2,0 Mo dans
  `release/`, notarisation Apple **Accepted**, staple validé, signature EdDSA Sparkle, `appcast.xml`
  généré). Vérification indépendante sur le DMG monté : `spctl` accepted / Notarized Developer ID,
  `codesign --verify --deep --strict` OK. GitHub Release
  [v1.2.0](https://github.com/vincentlauriat/plaud-companion/releases/tag/v1.2.0) + appcast commité
  sur `main` (flux vérifié en ligne via raw.githubusercontent.com). App 1.2.0 installée dans
  `/Applications` (dernier téléchargement manuel — les suivantes passeront par Sparkle).

## 2026-08-20 — Sparkle auto-update

### Added
- **Sparkle 2.9.1 (auto-update) sur la cible macOS** : package SPM lié à la cible `Plaud` uniquement
  (rien sur iOS), `SPUStandardUpdaterController` démarré au lancement (check automatique quotidien,
  téléchargement/installation jamais silencieux), entrée de menu « Rechercher les mises à jour… »
  (app menu, i18n fr/en/zh). Info.plist : `SUFeedURL` →
  `https://raw.githubusercontent.com/vincentlauriat/plaud-companion/main/appcast.xml`,
  `SUPublicEDKey` `ZnGc6Y+TEvjSxkaf3WkQc5YHIZv31qMP/VyNSL15s8w=` (paire EdDSA générée, privée dans
  le trousseau sous le compte `PlaudCompanion` — **ne jamais régénérer**, avertissement en tête de
  `Scripts/release.sh`).
- **`Scripts/release.sh` étendu** : signature des binaires imbriqués de Sparkle.framework (XPC,
  Autoupdate, Updater.app) avant l'app, signature EdDSA du DMG (`sign_update`), génération
  d'`appcast.xml` à la racine (sparkle:version = CFBundleVersion du build), téléchargement
  automatique des outils Sparkle dans `.sparkle-tools/` (gitignoré).

### Fixed
- Le DMG de release est maintenant écrit dans `release/` (convention DevApps) au lieu de la racine.

### Notes
- L'auto-update ne sera actif qu'à partir de la **prochaine release** (l'appcast n'existe pas encore
  et la 1.1.0 installée n'embarque pas Sparkle) : publier une 1.2.0 pour amorcer le cycle, puis
  commiter l'appcast généré.

## 2026-08-20 — Reconnexion Plaud (token expiré)

### Added
- **Réglages → section « Compte Plaud »** (macOS, en tête du formulaire) : pastille d'état du token
  `~/.plaud/tokens-mcp.json` (vert connecté / orange expiré-renouvelable / rouge expiré ou absent),
  date d'expiration localisée, bouton « Renouveler le token » (`TokenStore.forceRefresh()`), et aide
  expliquant la reconnexion complète via le login MCP Plaud dans Claude Code. Le même bloc d'état
  apparaît en tête de la section « Authentification Plaud » sur iOS (au-dessus du collage de token).
  Nouveau `TokenStore.tokenInfo()` (+ `PlaudTokenInfo`) pour exposer l'état sans déclencher de refresh ;
  9 clés i18n ajoutées en fr/en/zh ; fenêtre Réglages macOS 520 → 640 pt. Builds Debug macOS + iOS verts.

### Fixed
- **Session Plaud reconnectée.** Le token `~/.plaud/tokens-mcp.json` avait expiré le 2026-07-28 ;
  l'app Plaud Companion ne pouvait plus rafraîchir. Reconnexion via le login MCP Plaud
  (`mcp__plaud__login`, OAuth navigateur) → nouveau token valide jusqu'au 2026-08-21.
  Aucun changement de code : sur macOS la connexion Plaud passe par ce fichier, par design
  (seuls les Réglages Notion sont dans l'app).

### Docs
- `TODOS.md` : idée ajoutée — section « Compte Plaud » dans les Réglages macOS (état du token
  + reconnexion guidée), pour rendre visible une expiration au lieu d'un échec silencieux.

## 2026-07-27 — Réparation du dépôt git + rangement des artefacts de release

### Fixed
- **`git fetch` réparé.** 266 fichiers au suffixe « 2 » (collision de renommage type Finder/synchro)
  s'étaient glissés **dans `.git/`**, dont des refs loose au nom invalide
  (`refs/heads/docs/landing-followup 2`, `refs/tags/v1.0.0 2`, …) qui faisaient échouer tout fetch avec
  `fatal: bad object`. Ces copies étaient des snapshots **périmés** (elles pointaient sur `7d3ad76` alors
  que `main` est à `bf06f8b`) et leur nom ne pouvait de toute façon être résolu par git ; les refs
  authoritatives (loose + `packed-refs`) n'ont pas été touchées. Supprimés après sauvegarde de `.git`.
  Vérification : `git rev-parse HEAD main origin/main` **identique avant/après** (`bf06f8b`),
  `git fsck` silencieux, `git branch -a` complet (10 branches), et `git fetch --tags origin` passe
  désormais → récupère `v1.0.1` et `v1.1.0`, jusque-là absents en local.

### Changed
- **Artefacts de release rangés** : les 3 DMG (1.0.0, 1.0.1, 1.1.0) déplacés de la racine du repo vers
  `release/`, conformément à la règle globale. Les 3 doublons « 2 » correspondants supprimés après
  vérification `shasum -a 256` (octet pour octet identiques aux originaux).
- `.gitignore` **inchangé** : la règle `*.dmg` (ligne 19, sans slash initial) couvre déjà `release/`
  — vérifié avec `git check-ignore -v`.

## 2026-07-27 — Installation locale v1.1.0 + corrections de doc

### Changed
- `/Applications/Plaud Companion.app` : installée depuis `PlaudCompanion-1.1.0.dmg`
  (`stapler validate` OK, `spctl` → `accepted / source=Notarized Developer ID`). L'app officielle de
  l'éditeur `/Applications/Plaud.app` (`ai.plaud.desktop.plaud`) n'a **pas** été touchée.

### Docs
- `MEMORY.md` : nom de l'app corrigé « Plaud Compagnion » → « **Plaud Companion** » (3 occurrences,
  dont la commande `killall`). `project.yml` et l'`Info.plist` du bundle 1.1.0 font foi.
- `MEMORY.md` : nouvelle décision structurante sur la **cohabitation avec l'app officielle Plaud**
  — dossier `~/Library/Application Support/Plaud/` partagé, `clearAll()` ne supprime que `Plaud/cache`
  (vérifié `PlaudCache.swift:83-88`), donc « Vider le cache » ne casse pas la session de l'app officielle.

## 2026-07-04 — v1.1.0 — Retrouver les notes par personne (annuaire d'interlocuteurs)
_Branche `feat/people-index` → mergée dans `main`. PLAN.md Phase 10. Release DMG signé + notarisé v1.1.0._

### Added
- **Vue « Par personne »** : bascule segmentée « Réunions / Personnes » en tête de la barre latérale
  (`ContentView`, nouveau `BrowseMode`). Le mode Personnes affiche un annuaire des interlocuteurs ;
  sélectionner une personne pousse la liste de ses réunions ; sélectionner une réunion ouvre son détail.
- `PlaudApp/Models/Person.swift` : modèle `Person` (libellé de speaker + réunions associées).
- `PlaudApp/Views/PeopleListView.swift` : annuaire (recherche par nom, badge nombre de réunions,
  bouton « Tout indexer », état vide expliquant l'indexation progressive).
- `PlaudApp/Views/PersonRecordingsView.swift` : réunions d'une personne (réutilise `RecordingRowView`).
- **Index des interlocuteurs** persisté dans `cache/speakers.json` (`recordingID → [speakers]`) :
  `PlaudCache.loadSpeakerIndex/saveSpeakerIndex/updateSpeakers`.
- `RecordingsViewModel` : `speakerIndex`, `people` (inversion triée), `recordings(for:)`,
  extraction des speakers au fil des ouvertures (`indexSpeakers` branché dans `fetchDetail`),
  et **rattrapage complet** `indexAllRecordings()` (avec progression `indexDone/indexTotal`).
- i18n (fr/en/zh) : `mode_meetings`, `mode_people`, `search_people`, `index_all`(+help),
  `no_people_*`, `no_person_recordings_*`.

### Decisions
- Source des personnes = **speakers de la diarization** (`TranscriptSegment.speaker`), les seuls
  disponibles. Speaker `nil` (« Inconnu ») **non indexé** pour ne pas créer un fourre-tout inter-réunions.
- **Indexation progressive** : une réunion apparaît sous une personne après sa 1ʳᵉ ouverture ;
  le bouton « Tout indexer » comble l'annuaire à la demande (N appels `getFile`).
- Limite assumée : la diarization n'est pas nommée (« Speaker 1/2 »), un même libellé peut désigner
  des personnes différentes selon la réunion → pour de vrais noms, renommer côté Plaud puis rafraîchir.

### Fixed (2026-07-04, même jour)
- **Clic sur une personne n'affichait pas ses réunions** : le `NavigationStack` imbriqué dans la
  colonne de la `NavigationSplitView` ne poussait pas (sur macOS, un `NavigationLink` en barre
  latérale pilote la sélection de colonne). Remplacé par un **drill-down piloté par état**
  (`selectedPerson` dans `PeopleListView` + en-tête « ← Personnes » dans `PersonRecordingsView`).
  Corrige aussi de facto le risque de double barre de navigation sur iPhone. Clé i18n `back`.

### Verified
- `xcodebuild` **BUILD SUCCEEDED** macOS **et** iOS Simulateur (Debug, exit 0). Rebuild macOS
  vert après le fix navigation ; app relancée pour test.

### Docs
- **Landing page** produit ajoutée (`docs/index.html`) servie via **GitHub Pages** sur
  **https://vincentlauriat.github.io/plaud-companion/** (source `main` / `docs`). Charte alignée sur
  les landings MarkdownViewer/AuditViewer, accent orange Plaud, mock de l'app mettant en avant la vue
  « Par personne ». Homepage du repo + badge/lien Website dans le README. Carte du portfolio
  (`vincentlauriat.github.io`) pointée vers la landing (« Visit ») + lien Download.

## 2026-07-04 — Robustesse réseau : images 403, retry token, fin du sablier infini

### Contexte
Après le fix du JSON, l'app affichait « texte OK mais images 403 + chargement infini ».
Diagnostic (en plusieurs temps) :
- **Faux départ** : les tests directs de l'API renvoyaient 403 → soupçon « token mort ».
  En réalité **Cloudflare bloque le User-Agent `Python-urllib`** (erreur 1010) ; les tests
  étaient des faux positifs. L'UA `CFNetwork` de l'app **passe** Cloudflare (vérifié → 200).
- **Vraie cause n°1** : l'access token avait été **révoqué** côté serveur malgré `expires_at`
  dans le futur → 403 réel. `TokenStore` ne rafraîchissait jamais (il se fie à `expires_at`).
  Régénéré via logout/login MCP.
- **Vraie cause n°2** : `selectRecording` affiche d'abord les notes du **cache** (URLs d'images
  S3 pré-signées **expirées**), `noteContents` est calculé dessus, puis `fetchDetail` récupère
  les URLs fraîches **sans jamais invalider le rendu** → images 403 figées.

### Fixed
- `RecordingsViewModel.fetchDetail` : invalide `noteContents`/`noteErrors`/`loadingNoteIds`
  après réception d'un détail frais → recalcul du rendu avec les **URLs d'images fraîches**
  (corrige les images 403 servies depuis le cache).
- `RecordingsViewModel.loadNoteContent` : en cas d'échec réseau, enregistre l'erreur dans
  `noteErrors[key]` au lieu de laisser le `ProgressView` tourner indéfiniment (**sablier infini**).

### Added
- `TokenStore.forceRefresh()` : rafraîchit le token quel que soit `expires_at`.
- `PlaudAPI` : sur **401/403**, force un refresh du token et **réessaie une fois**
  (`authorizedData`/`authorizedRequest`, + header `Accept: application/json`).
- `NotesView` : état d'erreur par note (icône + message + bouton **Réessayer**).
- i18n `note_load_failed` / `retry` (fr/en/zh).

### Changed
- `PlaudError.httpError` : message clair sur 401/403 (« session expirée — reconnecte-toi »)
  au lieu d'un « Erreur HTTP 403 » cryptique.

## 2026-07-04 — Fix affichage : JSON brut des « marks » sous « Points à retenir »

### Fixed
- `NoteSection` : les notes `high_light` affichaient leur `data_content` en JSON brut
  (`[{"content":…,"marktype":…,"picturelink":…,"timestamp":…,"title":…}, …]`) au lieu de texte.
  Cause : `init(from:)` ne savait décoder qu'un objet `{ai_content:…}` ou du Markdown ; un
  **tableau de marks** tombait dans le `else` et la chaîne brute traversait jusqu'à la WebView.

### Changed
- `NoteSection.init(from:)` : décodage de `data_content` extrait dans `normalizedContent(_:imageMap:)`.
  Nouveau cas « tableau de marks » → converti en Markdown lisible par `marksMarkdown` :
  un bloc par temps fort (titre `## …`, horodatage `` `mm:ss` ``, image `![](…)` **seulement si**
  le chemin est résoluble via `download_link_map` pour éviter une image cassée, puis contenu avec
  puces Unicode `• ` normalisées en `- `), blocs séparés par `---`.
- Garde-fou anti-régression : la conversion n'est appliquée que si le 1er élément possède la clé
  `marktype`. Les tableaux de segments (`transaction`/`outline`, qui ont aussi une clé `content`
  mais pas `marktype`) restent du JSON brut et continuent d'être décodés par
  `RecordingDetail.transcriptSegments`/`outlineSegments`.

### Verification
- Build vert macOS (`xcodebuild -scheme Plaud -configuration Debug`).
- Conversion validée sur le payload réel + non-régression segment transcription confirmée via
  script Swift autonome (`marktype` absent → pas de conversion).

## 2026-07-02 — Finitions iOS : cibles tactiles + Dynamic Type (8.4)

### Changed
- `RecordingDetailView` : bouton refresh (icône seule, sans texte) — cible tactile portée à
  44×44 pt (`frame(minWidth:minHeight:)` + `contentShape(Rectangle())`) + label d'accessibilité,
  pour respecter le minimum HIG iOS.
- `TranscriptView` : colonnes de timestamp (`frame(width: 38)`) passées en `minWidth` pour éviter
  toute troncature aux tailles de police d'accessibilité les plus grandes.
- `TranscriptView` (`OutlineView`) : badge numéroté des chapitres (cercle 22×22 pt) — police fixée
  à une taille non-scalable (au lieu de `.caption`, qui aurait débordé du cercle en Dynamic Type
  XXL) et masqué à VoiceOver (redondant avec le titre du chapitre déjà annoncé).

### Verified
- Build vert macOS **et** iOS Simulateur.
- Simulateur iPad mini, `content_size accessibility-extra-extra-extra-large` (taille de police
  d'accessibilité maximale) : liste vide, recherche, barre d'outils et alerte d'erreur token
  s'affichent sans troncature. Sidebar (`NavigationSplitView`) déjà correcte nativement.
- Non testé (nécessite un vrai token / device) : picker segmenté à 4 onglets, sélecteur de notes,
  transcription — reporté à 8.5c (smoke test complet).

## 2026-06-28 (suite 5) — Sélecteur de note compact (ne mange plus l'écran)

### Changed
- `NotesView` : le sélecteur de note (ex-`Picker`) devient un `Menu` dont le libellé replié est
  **tronqué sur une ligne** (chevron ⌄), au lieu d'afficher le titre complet qui s'enroulait
  verticalement et occupait une large part de l'écran sur iPhone. Le menu déroulé montre chaque
  titre **en entier**, avec une coche sur la note sélectionnée.

### Verified
- Builds verts macOS + device signé ; réinstallé sur iPhone.

## 2026-06-28 (suite 4) — Tri chronologique de la liste (plus anciennes en haut)

### Changed
- `RecordingsViewModel.grouped` : tri croissant par date dans chaque groupe (dates absentes = très
  anciennes) et ordre des groupes inversé → **Plus tôt → Cette semaine → Aujourd'hui**. Les réunions
  les plus anciennes apparaissent désormais en haut de la liste.

### Verified
- Builds verts macOS + device signé ; réinstallé sur iPhone.

## 2026-06-28 (suite 3) — Login OAuth natif abandonné, retour au paste/fichier

### Removed
- Service `PlaudOAuth`, bouton « Se connecter à Plaud », `TokenStore.store`, clés i18n OAuth
  (`login_plaud`, `not_connected`, `login_failed`, `token_paste_advanced`).

### Decisions
- **Abandon du login OAuth natif.** Plaud impose un `redirect_uri` loopback
  (`http://localhost:<port>/auth/callback`, cf. client public MCP `client_9c501dad-…`) ; pas de schéma
  custom mobile configurable (aucune UI portail), pas de DCR public. Login loopback OK sur macOS mais
  serveur local requis sur iOS → trop lourd pour le besoin. Auth reste : **macOS lit `~/.plaud`,
  iOS colle le token** (`SettingsView` → « Authentification Plaud »).
- Conservé : déclaration des schemes dans `project.yml` (fix indépendant, évite leur perte à la régénération).

### Verified
- Builds verts iOS Simulateur + macOS + device signé après retrait du code OAuth ; réinstallé sur iPhone.

## 2026-06-28 (suite 2) — Login natif Plaud (OAuth 2.0 + PKCE)

### Added
- **`PlaudOAuth`** : login natif via OAuth 2.0 authorization-code + PKCE (S256), avec
  `ASWebAuthenticationSession` (macOS + iOS). Ouvre `web.plaud.ai/platform/oauth`, échange le code
  contre un `TokenSet` sur `…/oauth/third-party/access-token`, persiste via `TokenStore`.
- **Bouton « Se connecter à Plaud »** dans les Réglages (cross-platform). Sur iOS, le collage manuel
  du token devient un repli (DisclosureGroup « avancé »). Clés i18n fr/en/zh.
- `TokenStore.store(_:)` pour persister le token issu du login.
- Schemes `Plaud`/`PlaudiOS` déclarés dans `project.yml` (sinon perdus à chaque régénération xcodegen).

### Decisions
- L'auth de Companion repose sur l'**API tier-party reader** (`platform.plaud.ai/developer/api/open/third-party`),
  distincte du **SDK device/partner** (`platform-us.plaud.ai/open/partner/*`, repo `plaud-sdk-public`).
  On n'aligne donc pas sur le SDK : on réplique le flux OAuth du CLI MCP nativement.
- Config OAuth : `client_id = client_8d941f40-…`, `redirect_uri = plaudcompanion://oauth/callback`
  (à enregistrer dans le Developer Portal). PKCE S256, refresh déjà géré par `TokenStore`.

### Verified
- Build vert macOS + iOS Simulateur ; build device signé (`KFLACS69T9`) installé sur iPhone 16 Pro.

### À tester
- Flux de login bout-en-bout sur device (prérequis : redirect enregistré côté portail).

## 2026-06-28 (suite) — Portage iOS implémenté (Phase 8.0–8.3), build vert

### Added
- **Cible iOS/iPadOS `PlaudiOS`** ajoutée à `project.yml` (xcodegen) — codebase 100 % partagé
  avec la cible macOS, `IPHONEOS_DEPLOYMENT_TARGET = 17.0`, `TARGETED_DEVICE_FAMILY = 1,2`,
  Info.plist iOS généré (`PlaudApp/Info-iOS.plist`). Schemes `Plaud` (macOS) + `PlaudiOS` (iOS).
- **Réglages sur iOS** : bouton ⚙️ dans la toolbar de `ContentView` ouvrant `SettingsView` en
  feuille (`NavigationStack` + bouton OK) — remplace la scène `Settings` macOS, absente sur iOS.
- **Partage iOS** (`ShareSheet`) : `UIActivityViewController` pour exporter `.docx` et images
  (avec ancrage popover iPad), en remplacement des `NSSavePanel`/`NSOpenPanel` macOS.
- **Icône iOS** : entrée `universal/ios` 1024×1024 dans l'AppIcon set (réutilise `icon_1024.png`) ;
  iOS/iPad icons générées au build.

### Changed
- `MarkdownWebView` : conformité scindée en extensions conditionnelles
  (`NSViewRepresentable` macOS / `UIViewRepresentable` iOS) ; moteur Markdown→HTML partagé.
  Sur iOS, fond transparent via `isOpaque/backgroundColor/scrollView` (pas de `drawsBackground`).
- `PlaudApp.swift` : modifiers de scène macOS-only (`windowStyle`, `windowToolbarStyle`,
  `defaultSize`, `commands`, scène `Settings`) isolés en `#if os(macOS)`.
- `DocxExporter` : dimensions d'image lues via **ImageIO** (`CGImageSource`) au lieu de
  `NSBitmapImageRep` → désormais partagé, supprime une dépendance AppKit du chemin commun.
- `TokenStore` : chemin du token conditionnel — `~/.plaud/tokens-mcp.json` (macOS, écrit par le
  CLI MCP) vs `Application Support/Plaud/tokens-mcp.json` (iOS, conteneur de l'app).
- `SettingsView` : `.frame(width:height:)` fixe isolé en `#if os(macOS)`.

### Verified
- `xcodebuild` **vert sur les deux cibles** : macOS (`Plaud`) et iOS Simulateur (`PlaudiOS`,
  binaire universel x86_64+arm64). Non-régression macOS confirmée.

### Added (suite — provisioning du token iOS)
- **Champ de collage du token dans les Réglages iOS** : section « Authentification Plaud »
  (iOS uniquement) où l'utilisateur colle le contenu de `tokens-mcp.json` (copié depuis son Mac).
  Statut token présent/absent affiché. Rend l'app iOS authentifiable sur device.
- `TokenStore` : ajout de `hasToken()` et `importToken(json:)` (valide le JSON puis écrit dans le
  conteneur de l'app). Clés de localisation fr/en/zh (`settings_token`, `token_present`, etc.).
- Build re-vérifié vert sur les deux cibles après ajout.

### Changed (8.4 — finitions + run simulateur)
- `PlaudError.tokenMissing` : message **platform-aware** — sur iOS « Colle ton token dans les
  Réglages (⚙️) » au lieu de la référence à Claude Code (macOS).
- `ContentView` : à la fermeture de la feuille Réglages (iOS), rechargement automatique de la liste
  (`onDismiss → vm.loadRecordings()`), pour refléter le token fraîchement collé.
- **Run vérifié sur simulateur iPhone 17 Pro** : l'app se lance, layout `NavigationSplitView`
  effondré correct, bouton ⚙️ présent, barre de recherche, message d'erreur token correct.

### À faire (reste)
- Smoke test complet avec un vrai token : coller → liste → note → export → sync Notion.
- Icône iOS sur l'écran d'accueil : placeholder observé sur simulateur (PNG bien générés dans le
  bundle → vraisemblablement cache simulateur) — **à confirmer sur device**.
- Passe finitions iPad / cibles tactiles / Dynamic Type sur device réel.

## 2026-06-28 — Plan de portage iOS (analyse de faisabilité)

### Docs
- **`PLAN.md`** : ajout de la **Phase 8 — Portage iOS / iPadOS** (proposée). Audit de portabilité
  (~95 % du code déjà portable : réseau, modèles, Keychain, cache, `NavigationSplitView`), 3 fichiers
  macOS-spécifiques à adapter (`PlaudApp.swift`, `MarkdownWebView.swift`, `NotesView.swift`),
  découpage en sous-phases 8.0→8.5, estimation ~2–4 j, questions ouvertes et hors-périmètre.

### Decisions
- **Alignement Plaud confirmé** : l'app consomme déjà l'API REST officielle
  `platform.plaud.ai/developer/api/open/third-party` (Bearer). Le **Plaud Embedded Starter SDK**
  (capture matériel) est hors périmètre — sa contrainte « arm64-only / pas de simulateur / device
  physique » ne s'applique donc pas à Companion (reader cloud + sync Notion).
- **Cible iOS 17** retenue (SwiftUI moderne : `@Observable`, `NavigationSplitView`, `ContentUnavailableView`).
- **À acter avant publication App Store** : valider l'obtention du Bearer token vs conditions dev Plaud
  (le kit officiel recommande un JWT minté côté backend, Secret Key jamais embarquée).

## 2026-06-25 — Fix : décodage des notes abîmées (JSON imbriqué)

### Fixed
- **Notes affichées cassées dans l'app** (accents visibles comme `é`, sauts de ligne comme `\\n`). Cause : l'API Plaud retourne `data_content` comme une **chaîne JSON échappée** (ex. `"{\"ai_content\": \"...\"}"`), que Swift décodait comme une simple string sans parser le JSON imbriqué. Résultat : la chaîne brute avec tous les échappements restait visible.
- Solution : ajout d'un décodeur personnalisé `init(from:)` dans `NoteSection` qui détecte et parse le JSON imbriqué, extrait le champ `ai_content`, et l'utilise au lieu de la chaîne brute. Les notes dont `data_content` est du JSON valide sont désormais correctement décodées.

### Changed
- `NoteSection` : ajout de `init(from:)` et `encode(to:)` personnalisés pour gérer le décodage imbriqué de `data_content`.

### Validation
- Test unitaire (script Swift) : décodage d'une note test avec accents (`café`, `élève`) et sauts de ligne — tous les caractères spéciaux sont maintenant décodés correctement ✅. Build ✅.

## 2026-06-24 (suite 3) — Export d'une note en Word (.docx)

### Added
- **Export Word** : bouton « Exporter en Word » dans l'onglet Notes (à côté de « Enregistrer les images »). Génère un vrai `.docx` de la note affichée, avec **mise en page** (titres, listes, cases à cocher, gras/italique/barré/code, tableaux, citations) et **images embarquées**.
- `DocxExporter` (dans `NotesView.swift`) : génération **Office Open XML à la main** — convertisseur Markdown → corps `document.xml`, téléchargement + intégration des images dans `word/media`, et un mini **écrivain ZIP** maison (`DocxZip` + `DocxCRC32`, méthode « stored »). Aucune dépendance externe.
- Clés de localisation fr/en/zh : `export_word`, `export_word_help`.

### Decisions
- **Pourquoi générer le `.docx` à la main** : les API natives `NSAttributedString` (`.officeOpenXML`) **n'embarquent pas les images** dans un `.docx` (seul `.rtfd`, un bundle, le fait — vérifié). La génération OOXML directe est la seule voie native pour un Word autonome avec images.
- Images redimensionnées (largeur max ~600 px) ; conversion px → EMU (×9525).

### Validation
- Pipeline validé hors app : `document.xml` **bien formé** (xmllint), image présente dans `word/media`, document **relu par `textutil`** (titres, cases à cocher, listes, tableau, échappement XML `&`/`<`). Build ✅.

## 2026-06-24 (suite 2) — Rendu Markdown des notes plus complet

### Fixed
- **Éléments Markdown non interprétés dans les notes.** Analyse du contenu réel : `#### ` (titres niv. 4, 43×) affichés en texte brut, et surtout **cases à cocher `- [ ]` / `- [x]` (1079×)** rendues `[ ]` littéral. Corrigé dans `MarkdownWebView.convert`.
- **`---` parasite.** Une ligne séparatrice `---` était captée par la règle « `--` détail » (affichait un `-` isolé) ; HR remis en priorité et restreint aux lignes de tirets/étoiles/underscores.
- **Listes éclatées.** Bug préexistant de `openList` : chaque item était enfermé dans son propre `<ul>`. Les items de même niveau sont désormais regroupés et l'imbrication est correcte.

### Added (rendu `MarkdownWebView.convert`)
- Titres **niveau 1 à 6** (`#`…`######`) ; **cases à cocher** ☐/☑ stylées ; **liens** `[texte](url)` + **URLs nues** (autolink, URLs protégées de l'emphase) ; **barré** `~~…~~` ; **blocs de code** ```` ``` ```` ; **tableaux** GFM `| … |`.
- CSS associé : h4-h6, `li.task`, `<a>`, `<del>`, `<pre>/<code>`, `<table>`.

### Changed (cohérence sync Notion)
- `MarkdownToNotion` : `#### `+ → `heading_3` (plafond Notion) ; cases à cocher → blocs **`to_do`** natifs (avec état coché). → Notion reçoit des vraies cases à cocher au lieu de `[ ]` en texte.

### Validation
- `convert()` (fonction pure) extraite et **testée hors app** sur des cas réels (titres, cases, tableau, liens, code, barré, imbrication) — rendu HTML vérifié. Build ✅.

## 2026-06-24 (suite) — Sync Notion : contenu complet des notes + images persistantes

### Fixed
- **Sync Notion incomplète.** `buildMarkdown` n'utilisait que `dataContent`, donc les notes `consumer_note` / `high_light` (contenu sur S3) partaient **vides** vers Notion (titre seul). Désormais leur contenu est téléchargé et poussé en entier.
- **Images absentes/cassées dans Notion.** `MarkdownToNotion` ne gérait pas les images ; les chemins relatifs partaient en texte brut. Désormais les images sont **téléversées dans Notion** (persistantes) et insérées comme blocs image.

### Added
- `NotionAPI.uploadFile(data:filename:contentType:token:)` — flux *file upload* Notion en 2 temps (`POST /file_uploads` puis envoi `multipart/form-data`). Validé avec `Notion-Version 2022-06-28`.
- `MarkdownToNotion.blocks(from:imageUploads:)` + `imagePaths(in:)` — produit des blocs image `file_upload` ; les images sans upload sont retirées (pas de texte cassé).
- `NotionSyncService.ResolvedNote` (titre + markdown brut + map chemin→URL S3) ; `buildBlocks(body:item:token:)` téléverse à la demande les images **référencées** (dédoublonnage par URL), `uploadImage(s3url:token:)`, `contentType(for:)`.
- `RecordingsViewModel.rawNoteMarkdown(_:)` — markdown brut d'une note (inline ou S3) pour la sync.

### Changed
- `NotionSyncService.Item.notes` : `[NoteSection]` → `[ResolvedNote]`.
- `syncToNotion` re-fetch un **détail frais** par enregistrement (liens S3 valides), repli sur cache si réseau KO ; assemble les `ResolvedNote`.
- **Hash de sync stable** : calculé sur le markdown **brut** (chemins relatifs), pas sur les URLs S3 volatiles → pas de re-sync en boucle ; les images ne sont téléversées que lors d'un create/update réel (jamais sur un `skipped`).

### Notes techniques
- Première sync après cette mise à jour : les pages ayant des notes distantes seront **mises à jour une fois** (le hash inclut maintenant leur contenu).
- Coût : la sync fait désormais un appel `getFile` par enregistrement (liens frais) + un upload par image lors des create/update.

## 2026-06-24 — Notes multiples + images des notes

### Fixed
- **Une seule note affichée par enregistrement.** `NotesView` ne gardait que les sections `auto_sum_note` ; les notes `consumer_note` (notes par template) et `high_light` (« Points à retenir ») étaient téléchargées mais jamais affichées. L'app montre désormais **toutes** les notes du `note_list`.
- **Images des notes en lien cassé.** `MarkdownWebView.convert` ne gérait pas la syntaxe image Markdown `![alt](url)`, et les images Plaud sont référencées par **chemin relatif** (`permanent/…/mark/xxx.jpg`). Résultat : aucune image ne s'affichait.

### Added
- **Sélecteur de notes** (menu déroulant) dans l'onglet « Notes IA » quand un enregistrement a plusieurs notes (Résumé, Points à retenir, et chaque note par titre).
- **Rendu des images** dans les notes : résolution des chemins relatifs via le nouveau champ `NoteSection.downloadLinkMap` (chemin → URL S3 pré-signée), support `<img>` dans `MarkdownWebView.convert` (avec protection des URLs contre les règles d'emphase) + CSS image (coins arrondis, ombre, responsive).
- **Téléchargement des images** d'une note vers le disque (`ImageExporter`) : `NSSavePanel` pour une image, `NSOpenPanel` (choix de dossier) pour plusieurs.
- `PlaudAPI.fetchNoteMarkdown(from:)` — télécharge le Markdown d'une note depuis `data_link` (S3) pour les notes dont `data_content` est vide (`consumer_note`/`high_light`).
- `RecordingsViewModel.loadNoteContent(_:)` + cache mémoire `noteContents` (par `data_id`) ; contenu résolu (images incluses), inline ou distant.
- Clés de localisation fr/en/zh : `note_summary`, `note_highlights`, `note_generic`, `save_image`, `save_images`, `save_images_help`.

### Changed
- `NotesView` prend désormais le `RecordingsViewModel` (au lieu d'un `[NoteSection]`) pour gérer le chargement à la demande du contenu distant et le cache.
- `NoteSection` : nouveaux champs/aides `downloadLinkMap`, `contentIsRemote`, `resolvingImages(in:)`, `imageURLs`.

### Notes techniques
- Les URLs S3 (contenu distant + images) sont **pré-signées et expirent** ; elles ne sont pas mises en cache sur disque. Le stale-while-revalidate de `selectRecording` (fix du 06-23) garantit des liens frais à chaque ouverture.

## 2026-06-23 — Rafraîchissement des données d'un enregistrement (fix cache speakers)

### Fixed
- **Les noms d'interlocuteurs (et notes) modifiés côté Plaud ne se mettaient jamais à jour dans l'app.** Cause : `selectRecording` retournait le cache `notes/{id}.json` sans jamais revalider, et `loadTranscript()` était bloqué par son guard `transcriptSegments.isEmpty` tant qu'on restait sur la même réunion → `transcriptSegments` (source des onglets Transcription & Interlocuteurs) jamais re-fetché.

### Added
- `PlaudCache.clearNotes(id:)` — invalide le cache d'un seul enregistrement.
- `RecordingsViewModel.refreshCurrentRecording()` — force le re-téléchargement de l'enregistrement sélectionné (notes + transcription + plan) en ignorant le cache, puis réécrit le cache.
- Bouton **rafraîchir** (icône `arrow.clockwise`) dans l'en-tête du détail d'un enregistrement (`RecordingDetailView`).
- Section **Cache local** dans les Réglages avec bouton **Vider le cache** (branche le `PlaudCache.clearAll()` déjà existant, jusqu'ici non exposé en UI).
- Clés de localisation fr/en/zh : `refresh_recording_help`, `settings_cache`, `cache_clear`, `cache_clear_help`, `cache_cleared`.

### Changed
- `selectRecording` passe en **stale-while-revalidate** : affiche le cache instantanément (si présent), puis revalide depuis le serveur en arrière-plan et remplit d'emblée `transcriptSegments` / `outlineSegments` (l'onglet Interlocuteurs est donc à jour sans second appel API). La réponse est ignorée si l'utilisateur a changé de sélection entre-temps.
- Helper privé `fetchDetail(for:)` factorise la logique de fetch + cache partagée par `selectRecording` et `refreshCurrentRecording`.

## 2026-06-21 (suite 11) — Pipeline DMG + notarisation

### Added
- **`Scripts/release.sh`** : pipeline de release inspiré de MarkdownViewer (sans Sparkle) — `xcodegen` → build Release (`CODE_SIGNING_ALLOWED=NO`) → codesign manuel **Developer ID + Hardened Runtime** (`--options runtime --timestamp`, retry ×5) → DMG avec layout Finder (background custom, lien `/Applications`, `hdiutil` UDRW→UDZO) → `notarytool submit --wait` → `stapler staple/validate`. Variables `SIGNING_IDENTITY` / `NOTARY_PROFILE` overridables ; vérifie le profil notary et explique comment le créer s'il manque.
- **`Scripts/make-dmg-background.swift`** : génère le fond du DMG (540×380, flèche orange Plaud).
- **`RELEASE.md`** : guide mainteneur (prérequis Apple Developer ID, `notarytool store-credentials`, cut release, publication `gh release`, versioning).

### Changed
- `project.yml` : ajout `MARKETING_VERSION` (1.0.0) / `CURRENT_PROJECT_VERSION` (1) ; `Info.plist` → `CFBundleShortVersionString = $(MARKETING_VERSION)`, `CFBundleVersion = $(CURRENT_PROJECT_VERSION)`. Le script injecte la version (arg) et le build number (nb de commits git).
- `.gitignore` : ignore `*.dmg` et `dmg-staging/` (les binaires vont sur la page Releases, pas dans git).
- `README.md` : section Download mise à jour (DMG **notarisé** → ouverture sans avertissement Gatekeeper) + renvois vers `RELEASE.md` et `Scripts/release.sh` ; project layout enrichi (`Scripts/`, `RELEASE.md`).

### Decisions
- **Pas de Sparkle** (auto-update) pour Plaud Companion — pipeline volontairement réduit à build/sign/DMG/notarize/staple.
- **Identifiants Apple réutilisés de MarkdownViewer** : identité `Developer ID Application: Vincent LAURIAT (KFLACS69T9)` + profil notary partagé **`AppliMacVincentGithub`** (apple-id `vincent@lauriat.fr`, team `KFLACS69T9`) — déjà en place, aucune création nécessaire.

### Build
- **`PlaudCompanion-1.0.0.dmg` produit, signé, notarisé (Apple : Accepted) et stapled** (~497 Ko). Vérifié : `spctl` → *accepted, source=Notarized Developer ID*.
- **Release `v1.0.0` publiée sur GitHub** avec le DMG en asset : https://github.com/vincentlauriat/plaud-companion/releases/tag/v1.0.0 (commits poussés sur `main`).

## 2026-06-21 (suite 10) — Init du repo git

### Added
- **Dépôt git initialisé** (branche `main`, commit initial). 44 fichiers : sources Swift, CLI Python `plaud`, `project.yml`, assets, `README.md`, `LICENSE`, `ARCHITECTURE.md`, `CHANGES.md`, `.gitignore`.
- **`.gitignore`** : exclut artefacts Xcode/macOS, `Plaud.xcodeproj/` (régénéré par XcodeGen), `__pycache__`, `.omc/`, `.claude/`, et les **docs de travail privées** (`CLAUDE.md`, `COMMANDS.md`, `MEMORY.md`, `PLAN.md`, `TODOS.md`) — non publiées car contiennent des infos perso/chemins locaux.

### Decisions
- Repo public cible : `vincentlauriat/plaud-companion`. Pas de push automatique (la création du remote GitHub et le push restent à faire manuellement).
- `Plaud.xcodeproj` non versionné (régénérable via `xcodegen generate`).

## 2026-06-21 (suite 9) — Documentation publique

### Docs
- **`README.md`** : README public très didactique (anglais) pour GitHub — pitch, table des matières, features, schéma « how it works », installation (DMG à venir + build from source), authentification (token MCP partagé), guide d'utilisation des onglets, **section Notion sync détaillée** (setup intégration, database vs page, table de mapping des colonnes, reset), privacy & security, project layout, roadmap, contributing. Badges shields.io (release auto via API GitHub, platform, Swift, license). Dépôt cible : `vincentlauriat/plaud-companion`.

### Added
- **`LICENSE`** : licence MIT (© 2026 Vincent Lauriat).

## 2026-06-21 (suite 8) — Notion : remplissage de colonnes de la table

### Added
- **Mapping automatique de colonnes** quand la cible est une database. `resolveTarget` récupère le schéma (`NotionTarget.properties` : nom → type) et `NotionSyncService.notionProperties` remplit défensivement :
  - colonne **Date** → date de l'enregistrement (ISO8601) ;
  - colonne **Number** nommée *durée/duration/length/时长* → durée en **minutes** ;
  - colonne **texte** dont le nom contient *plaud* → identifiant Plaud.
  - Colonnes absentes/non reconnues : ignorées (aucune erreur).
- Signature du schéma mappable incluse dans le hash (`mappableSignature`) : ajouter une colonne reconnue plus tard force la mise à jour des pages existantes pour la remplir.

### Changed
- `NotionAPI.createPage` prend désormais `properties: [String: Any]` (titre + colonnes) ; `updateTitle(…title:)` → `updateProperties(…properties:)`. Suppression de `pageTitleProperty` (le nom de la colonne titre vient du schéma de la cible).

## 2026-06-21 (suite 7) — Notion : recréation des pages supprimées + reset

### Fixed
- **Pages supprimées dans Notion n'étaient jamais recréées** : l'état local pointait toujours vers elles, donc l'app tentait un « mise à jour » (ou « inchangé ») au lieu de recréer.

### Added
- `NotionAPI.liveChildIDs(target:parentID:token:)` : liste les pages réellement présentes (non archivées) — entrées de la database (`POST /databases/{id}/query`) ou sous-pages `child_page` (`GET /blocks/{id}/children`), paginé.
- `NotionSyncService` utilise ce set : un enregistrement dont la page n'existe plus est **recréé** (compté en « Créés »). Si le listing échoue, repli sur l'état local (évite les doublons).
- `NotionSyncStore.reset()` + bouton **« Réinitialiser l'état de sync »** (rôle destructif) dans `SettingsView` : vide `notion-sync.json` → prochain run recrée tout. Clés fr/en/zh.

## 2026-06-21 (suite 6) — Notion : titre résolu sur la page à l'update

### Fixed
- **Mise à jour de titre échouait (HTTP 400 « Invalid property identifier »)** quand une page existante avait une propriété titre différente de la cible courante (ex. sous-page créée avec « title » alors que la cible est désormais une base dont la colonne titre s'appelle « Nom »).

### Changed
- `NotionAPI.updateTitle` ne prend plus `titleProperty` : il **lit la vraie propriété titre de la page** via `GET /pages/{id}` (nouveau `pageTitleProperty`) avant le PATCH. Robuste quel que soit le parent d'origine.

## 2026-06-21 (suite 5) — Notion : accepte une URL ou un ID

### Added
- `NotionID.normalize(_:)` (dans `NotionModels`) : extrait l'ID Notion depuis une **URL complète** (ex. `…/Titre-386c45f4d9f0…?v=…`) **ou** un ID brut, et le renvoie au format UUID `8-4-4-4-12`. Prend la dernière séquence de 32 hex ; repli pour un UUID déjà tireté.
- Appliqué dans `NotionSyncService.sync` et `SettingsView.testConnection` : le champ accepte désormais l'URL ou l'ID.

### Changed
- Libellé du champ (fr/en/zh) : « ID de la base » → « URL ou ID (base ou page) ».

## 2026-06-21 (suite 4) — Notion : support page + database

### Fixed
- **Synchro Notion échouait (HTTP 400) quand l'ID fourni était une page** et non une database. `NotionAPI.titlePropertyName` supposait une database.

### Changed
- `NotionAPI` : `titlePropertyName` → `resolveTarget(id:token:)` qui détecte automatiquement le type :
  - **database** → entrées dans la table (`parent: database_id`, propriété titre découverte) ;
  - **page** → sous-pages créées dedans (`parent: page_id`, propriété `title`).
  - Fallback : si `GET /databases/{id}` renvoie 400/404, on tente `GET /pages/{id}`.
- `createPage(databaseID:titleProperty:…)` → `createPage(parentID:target:…)` (parent dynamique selon `NotionTarget`).
- `NotionSyncService` et `SettingsView.testConnection` utilisent `resolveTarget`.
- Nouveau type `NotionTarget { isDatabase, titleProperty }` dans `NotionModels`.
- Textes d'aide (fr/en/zh) : précisent qu'une base **ou** une page est acceptée.

## 2026-06-21 (suite 3) — Synchro Notion

### Added
- **Synchro Plaud → Notion** (unidirectionnelle, incrémentale). Nouveaux fichiers :
  - `Models/NotionModels.swift` — `NotionConfig` (apiVersion `2022-06-28`, base `api.notion.com/v1`), `SyncRecord` (mapping état), `SyncReport`, `NotionError`.
  - `Services/Keychain.swift` — stockage sécurisé du token d'intégration (jamais loggé).
  - `Services/NotionAPI.swift` (actor) — `titlePropertyName` (test + découverte de la propriété titre), `createPage`, `updateTitle`, `replaceContent` (archive blocs + ré-append), pagination des enfants, append par paquets de 100.
  - `Services/MarkdownToNotion.swift` — conversion Markdown → blocs Notion (headings, listes, citations ; découpe rich_text à 2000 car.).
  - `Services/NotionSyncStore.swift` (actor) — persistance de l'état dans `Application Support/Plaud/notion-sync.json`.
  - `Services/NotionSyncService.swift` (actor) — orchestration : hash SHA-256 du contenu → créer / mettre à jour / ignorer.
- **Réglages Notion** dans `SettingsView` : token (SecureField), ID de base, toggle auto-sync, bouton « Tester la connexion ».
- **Bouton « Synchroniser »** dans la toolbar de la liste (visible si configuré) + alerte de rapport (créés / màj / inchangés / échecs).
- `AppSettings` : `notionToken` (Keychain), `notionDatabaseID` + `notionAutoSync` (UserDefaults), `notionConfigured`, `notionSyncSummary(...)`.
- `RecordingsViewModel` : `isSyncing`, `syncDone/syncTotal`, `syncReport`, `syncToNotion(settings:)`.
- Clés de localisation Notion (fr / en / zh).

### Decisions
- **Détection des diffs par SHA-256** du contenu poussé (titre + corps), stocké dans `notion-sync.json` : l'API Plaud n'expose pas d'`updated_at`, le hash est donc la source de vérité. Identique → skip (rien recopié).
- **Mise à jour = archiver les blocs + réécrire** (pas recréer la page) : l'URL Notion est conservée.
- **Mapping minimal robuste** : seule la propriété **titre** (nom découvert dynamiquement) est remplie ; date/durée/résumé/notes vont dans le **corps** de la page → fonctionne avec n'importe quel schéma de database.
- **Token en Keychain**, jamais en `UserDefaults` ni loggé.
- **Déclenchement** : manuel (bouton) + auto après chaque rafraîchissement si l'option est activée.

## 2026-06-21 (suite 2)

### Added
- **Icône de l'app** : `Assets.xcassets/AppIcon.appiconset` (squircle dégradé orange `#FF9F45`→`#FF5B33` + waveform blanche). Générée par `/tmp/genicon.swift` (CoreGraphics/AppKit) aux tailles 16/32/64/128/256/512/1024 → compilée en `AppIcon.icns`.

### Changed
- **Renommage** : l'app s'appelle désormais **« Plaud Compagnion »** (`PRODUCT_NAME`, `CFBundleName`, `CFBundleDisplayName`). La cible/scheme Xcode reste `Plaud` ; le bundle produit est `Plaud Compagnion.app`.
- `project.yml` : ajout de `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon` et `PRODUCT_NAME: Plaud Compagnion`.

### Notes
- Orthographe « Compagnion » conservée telle que demandée (hybride FR « Compagnon » / EN « Companion »). Modifiable en une ligne si besoin.

## 2026-06-21 (suite)

### Added
- **Mode Plan interactif** : chaque chapitre (`outline`) est désormais dépliable (clic → chevron qui pivote). À l'ouverture, affiche les segments de transcription brute dont le `start_time` tombe dans la plage `[start_time, end_time)` du chapitre (timestamp + locuteur + texte). Message « Aucune transcription pour ce chapitre » si vide.

### Changed
- `OutlineView` reçoit maintenant `transcript: [TranscriptSegment]` en plus de `segments`. `RecordingDetailView` lui passe `vm.transcriptSegments` (déjà chargé à l'ouverture de l'onglet Transcription).

## 2026-06-21

### Added
- `MarkdownWebView.swift` — rendu Markdown propre via `WKWebView` (HTML + CSS style Apple, light/dark auto, gère titres/listes/citations/code/HR + lignes `--` détail Plaud).
- `InterlocutorsView.swift` — onglet « Interlocuteurs » : statistiques par locuteur (temps de parole, %, nombre d'interventions) avec barres de progression.
- `OutlineView` (dans `TranscriptView.swift`) — affichage du plan/chapitres (`outline`) avec timestamps début–fin.
- 3 types de transcription dans l'onglet Transcription : **Brute** (`transaction`), **Polie** (`transaction_polish` via URL S3 pré-signée), **Plan** (`outline`).
- `PlaudAPI.fetchPolished(from:)` — récupère la transcription polie depuis l'URL S3 (sans auth, TTL 300 s).
- Modèle `OutlineSegment` + champ `dataLink` sur `NoteSection` + helpers `outlineSegments` / `polishedTranscriptURL` sur `RecordingDetail`.
- `RecordingsViewModel` : `polishedSegments`, `outlineSegments`, `loadPolishedTranscript()`, `isLoadingPolished`.

### Changed
- `NotesView.swift` — remplace `SimpleMarkdownView` (rendu basique) par `MarkdownWebView` (rendu HTML propre).
- `RecordingDetailView.swift` — 4 onglets (Résumé · Notes IA · Transcription · Interlocuteurs) ; sous-picker Brute/Polie/Plan dans Transcription.
- `TranscriptSegment` — ajout du champ `end_time` (utilisé pour les stats de temps de parole).

### Decisions
- Rendu Markdown via WebView plutôt que `AttributedString(markdown:)` : meilleur contrôle du style (titres colorés, blockquotes, listes imbriquées) et cohérence light/dark.
- Transcription polie non mise en cache (URL S3 expire en 300 s, re-fetch à la demande).

## 2026-12-12 / 2026-12-13 — branch feat/obsidian-sync (not merged)
### Added
- Obsidian destination: one meeting note + one transcript file per recording in `<vault>/Réunions/AAAA/`, `_personnes.md` speaker table (`moi:` line drops Vincent), `## Mes notes` preserved, re-adoption by `plaud_id`, iCloud dataless safety, chunked Obsidian-first sync with progress, settings section (macOS).
### Fixed
- Plaud timestamps parsed as UTC (`Recording.date` was nil for all 608 recordings).
- Notion content hash uses the raw UTC date (no locale/time-zone re-push).
- List rendering pinned the CPU during sync: dates parsed once at load, shared formatters.
### Blocked
- Real run: Plaud MCP 0.3.18 tokens (since 2026-12-07) are rejected by platform.plaud.ai (401); the token-file reader change was reverted.
