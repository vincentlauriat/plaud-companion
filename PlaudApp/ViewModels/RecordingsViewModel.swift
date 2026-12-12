import Foundation
import Observation

@Observable
@MainActor
final class RecordingsViewModel {
    var recordings: [Recording] = []
    var searchText: String = ""
    var isLoadingList = false
    var isLoadingDetail = false
    var isLoadingPolished = false
    var selectedRecording: Recording?
    var notes: [NoteSection] = []
    /// Contenu Markdown résolu (images incluses) par `data_id` de note.
    var noteContents: [String: String] = [:]
    /// Message d'erreur de chargement par `data_id` (échec réseau d'une note distante).
    var noteErrors: [String: String] = [:]
    var loadingNoteIds: Set<String> = []
    var transcriptSegments: [TranscriptSegment] = []
    var polishedSegments: [TranscriptSegment] = []
    var outlineSegments: [OutlineSegment] = []
    var errorMessage: String?
    /// État du token Plaud, relu après chaque chargement de liste (bannière d'échéance).
    var plaudInfo: PlaudTokenInfo?
    /// Horodatage (ms) demandé depuis une note : l'onglet Transcription s'ouvre et défile jusque-là.
    var transcriptJump: Int?
    var cachedIds: Set<String> = []

    // MARK: Index des personnes (interlocuteurs)
    /// `recordingID → libellés de speakers`, alimenté progressivement à chaque
    /// `fetchDetail` et persisté via `PlaudCache`.
    var speakerIndex: [String: [String]] = [:]
    var isIndexing = false
    var indexDone = 0
    var indexTotal = 0

    // MARK: Synchro Notion
    var isSyncing = false
    var syncDone = 0
    var syncTotal = 0
    /// Un compte rendu par destination (Notion, Obsidian) de la dernière passe.
    var syncReports: [(destination: String, report: SyncReport)] = []
    var showSyncReport = false

    var filtered: [Recording] {
        guard !searchText.isEmpty else { return recordings }
        return recordings.filter {
            ($0.name ?? "").localizedCaseInsensitiveContains(searchText)
        }
    }

    /// Annuaire des personnes : inversion de `speakerIndex` (speaker → réunions),
    /// trié par nombre de réunions décroissant puis par nom.
    var people: [Person] {
        var byName: [String: [String]] = [:]
        for (recordingID, speakers) in speakerIndex {
            for speaker in speakers {
                byName[speaker, default: []].append(recordingID)
            }
        }
        return byName
            .map { Person(name: $0.key, recordingIDs: $0.value) }
            .sorted {
                $0.meetingCount != $1.meetingCount
                    ? $0.meetingCount > $1.meetingCount
                    : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
    }

    /// Réunions où cette personne apparaît, plus récentes en premier.
    func recordings(for person: Person) -> [Recording] {
        let ids = Set(person.recordingIDs)
        return recordings
            .filter { ids.contains($0.id) }
            .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    var grouped: [(key: String, recordings: [Recording])] {
        let cal = Calendar.current
        let now = Date()
        let weekAgo = cal.date(byAdding: .day, value: -7, to: now)!
        var today: [Recording] = [], week: [Recording] = [], older: [Recording] = []
        for rec in filtered {
            if let d = rec.date {
                if cal.isDateInToday(d) { today.append(rec) }
                else if d >= weekAgo { week.append(rec) }
                else { older.append(rec) }
            } else {
                older.append(rec)
            }
        }
        // Tri chronologique croissant (plus anciens en premier) dans chaque groupe ;
        // dates absentes traitées comme très anciennes.
        let byDateAscending: (Recording, Recording) -> Bool = {
            ($0.date ?? .distantPast) < ($1.date ?? .distantPast)
        }
        today.sort(by: byDateAscending)
        week.sort(by: byDateAscending)
        older.sort(by: byDateAscending)
        // Groupes ordonnés du plus ancien au plus récent (les plus anciennes en haut).
        return [("group_earlier", older), ("group_week", week), ("group_today", today)]
            .filter { !$0.recordings.isEmpty }
    }

    // MARK: - List

    func loadRecordings(forceRefresh: Bool = false) async {
        if speakerIndex.isEmpty {
            speakerIndex = await PlaudCache.shared.loadSpeakerIndex()
        }
        if !forceRefresh, let cached = await PlaudCache.shared.loadRecordings(), !cached.isEmpty {
            recordings = cached
            await rebuildCachedIds(for: cached)
        }
        isLoadingList = true
        errorMessage = nil
        do {
            var all: [Recording] = []
            var page = 1
            while true {
                let result = try await PlaudAPI.shared.listFiles(page: page, pageSize: 50)
                all.append(contentsOf: result.data)
                if result.data.count < 50 { break }
                page += 1
            }
            recordings = all
            await PlaudCache.shared.saveRecordings(all)
            await rebuildCachedIds(for: all)
        } catch {
            if recordings.isEmpty { errorMessage = error.localizedDescription }
        }
        // Après l'appel réseau : un refresh éventuel a pu repousser l'échéance.
        plaudInfo = await TokenStore.shared.tokenInfo()
        isLoadingList = false
    }

    /// Relit l'échéance du token sans appel réseau (retour au premier plan, renouvellement manuel).
    func reloadPlaudInfo() async {
        plaudInfo = await TokenStore.shared.tokenInfo()
    }

    func refresh() async {
        // Bouton, ⌘R et geste « tirer pour actualiser » peuvent se chevaucher.
        guard !isLoadingList else { return }
        await PlaudCache.shared.clearRecordings()
        await loadRecordings(forceRefresh: true)
    }

    /// Actualise la liste puis, si la synchro Notion automatique est active, la lance à part :
    /// elle ne retient pas l'indicateur de rafraîchissement et n'est pas annulée avec la vue.
    func refreshAndAutoSync(settings: AppSettings) async {
        await refresh()
        let notionAuto = settings.notionAutoSync && settings.notionConfigured
        let obsidianAuto = settings.obsidianAutoSync && settings.obsidianConfigured
        if notionAuto || obsidianAuto {
            Task { await self.syncAll(settings: settings, scope: .recent) }
        }
    }

    private func rebuildCachedIds(for recs: [Recording]) async {
        var ids = Set<String>()
        for rec in recs where await PlaudCache.shared.isCached(id: rec.id) {
            ids.insert(rec.id)
        }
        cachedIds = ids
    }

    // MARK: - Detail

    func selectRecording(_ rec: Recording) async {
        guard rec.id != selectedRecording?.id else { return }
        selectedRecording = rec
        transcriptJump = nil
        notes = []
        noteContents = [:]
        noteErrors = [:]
        loadingNoteIds = []
        transcriptSegments = []
        polishedSegments = []
        outlineSegments = []

        // Affiche d'abord le cache si présent (instantané), puis revalide
        // depuis le serveur en arrière-plan (stale-while-revalidate) afin de
        // refléter les noms de speakers / notes modifiés côté Plaud.
        let cached = await PlaudCache.shared.loadNotes(id: rec.id)
        if let cached { notes = cached }

        isLoadingDetail = (cached == nil)
        await fetchDetail(for: rec)
        isLoadingDetail = false
    }

    /// Force le re-téléchargement de l'enregistrement sélectionné en ignorant
    /// le cache (utile après un renommage de speakers côté Plaud).
    func refreshCurrentRecording() async {
        guard let rec = selectedRecording else { return }
        await PlaudCache.shared.clearNotes(id: rec.id)
        transcriptJump = nil
        noteContents = [:]
        noteErrors = [:]
        loadingNoteIds = []
        transcriptSegments = []
        polishedSegments = []
        outlineSegments = []
        isLoadingDetail = true
        await fetchDetail(for: rec)
        isLoadingDetail = false
    }

    /// Récupère le détail complet depuis l'API et met à jour notes +
    /// transcription, puis réécrit le cache. Ignore la réponse si l'utilisateur
    /// a changé de sélection entre-temps.
    private func fetchDetail(for rec: Recording) async {
        do {
            let detail = try await PlaudAPI.shared.getFile(id: rec.id)
            guard rec.id == selectedRecording?.id else { return }
            notes = detail.noteList ?? []
            transcriptSegments = detail.transcriptSegments
            outlineSegments = detail.outlineSegments
            await indexSpeakers(from: detail, id: rec.id)
            // Le rendu déjà calculé pouvait provenir du cache (URLs d'images S3
            // pré-signées désormais expirées → 403). On l'invalide pour forcer un
            // recalcul avec les URLs fraîches de ce détail.
            noteContents = [:]
            noteErrors = [:]
            loadingNoteIds = []
            await PlaudCache.shared.saveNotes(id: rec.id, notes: notes)
            cachedIds.insert(rec.id)
        } catch {
            // En cas d'échec réseau, on conserve le cache déjà affiché.
            if notes.isEmpty { errorMessage = error.localizedDescription }
        }
    }

    func loadTranscript() async {
        // selectRecording / refreshCurrentRecording remplissent déjà
        // transcriptSegments ; on ne re-fetch que s'ils sont absents.
        guard let rec = selectedRecording, transcriptSegments.isEmpty else { return }
        isLoadingDetail = true
        do {
            let detail = try await PlaudAPI.shared.getFile(id: rec.id)
            guard rec.id == selectedRecording?.id else { return }
            transcriptSegments = detail.transcriptSegments
            outlineSegments = detail.outlineSegments
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoadingDetail = false
    }

    /// Charge (et met en cache) le Markdown résolu d'une note. Le contenu est
    /// soit inline (`dataContent`), soit téléchargé depuis `dataLink` (S3).
    /// Les chemins d'images sont résolus en URLs téléchargeables.
    func loadNoteContent(_ section: NoteSection) async {
        let key = section.dataId
        if noteContents[key] != nil || loadingNoteIds.contains(key) { return }
        noteErrors[key] = nil

        // Contenu inline disponible : résolution immédiate, sans réseau.
        if let inline = section.dataContent,
           !inline.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            noteContents[key] = section.resolvingImages(in: inline)
            return
        }

        guard let link = section.dataLink, !link.isEmpty else {
            noteContents[key] = ""
            return
        }

        loadingNoteIds.insert(key)
        defer { loadingNoteIds.remove(key) }
        do {
            let markdown = try await PlaudAPI.shared.fetchNoteMarkdown(from: link)
            noteContents[key] = section.resolvingImages(in: markdown)
        } catch {
            // Échec réseau : on sort du spinner en enregistrant l'erreur (la vue
            // propose de réessayer) plutôt que de laisser tourner indéfiniment.
            noteErrors[key] = error.localizedDescription
        }
    }

    /// Markdown brut d'une note (chemins d'images NON résolus, donc stables
    /// pour le hash de sync) : contenu inline ou téléchargé depuis `dataLink`.
    /// Lève une erreur si le téléchargement échoue.
    private func rawNoteMarkdown(_ section: NoteSection) async throws -> String {
        if let inline = section.dataContent,
           !inline.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return inline
        }
        if let link = section.dataLink, !link.isEmpty {
            return try await PlaudAPI.shared.fetchNoteMarkdown(from: link)
        }
        return ""
    }

    /// Vrai si le contenu de la note doit être téléchargé (pas de contenu inline).
    private func needsDownload(_ section: NoteSection) -> Bool {
        let inline = section.dataContent?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return inline.isEmpty && !(section.dataLink ?? "").isEmpty
    }

    // MARK: - Index des personnes

    /// Libellés de speakers distincts et non vides d'un détail (les speakers `nil`
    /// — « Inconnu » — sont ignorés pour ne pas polluer l'annuaire).
    private func extractSpeakers(from detail: RecordingDetail) -> [String] {
        let names = detail.transcriptSegments.compactMap {
            $0.speaker?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return Array(Set(names.filter { !$0.isEmpty })).sorted()
    }

    /// Extrait les speakers d'un détail et les persiste dans l'index (mémoire + disque).
    private func indexSpeakers(from detail: RecordingDetail, id: String) async {
        let speakers = extractSpeakers(from: detail)
        guard !speakers.isEmpty else { return }
        speakerIndex[id] = speakers
        await PlaudCache.shared.updateSpeakers(id: id, speakers: speakers)
    }

    /// Rattrapage complet : charge le détail de toutes les réunions pour bâtir
    /// l'annuaire des personnes d'un coup (N appels API, avec progression).
    func indexAllRecordings() async {
        guard !isIndexing, !recordings.isEmpty else { return }
        isIndexing = true
        indexDone = 0
        indexTotal = recordings.count
        for rec in recordings {
            if let detail = try? await PlaudAPI.shared.getFile(id: rec.id) {
                await indexSpeakers(from: detail, id: rec.id)
            }
            indexDone += 1
        }
        isIndexing = false
    }

    // MARK: - Synchro (Notion + Obsidian)

    /// `.all` : lancement manuel, toutes les destinations configurées, tous les enregistrements.
    /// `.recent` : synchro auto après rafraîchissement, chaque destination selon son propre
    /// réglage ; Obsidian ne reprend que les 30 derniers jours ou les réunions jamais synchronisées
    /// (Notion continue de tout synchroniser).
    enum SyncScope { case all, recent }

    /// Contenu d'un enregistrement assemblé une seule fois pour les deux destinations.
    private struct AssembledRecording {
        let recording: Recording
        let detail: RecordingDetail?
        /// Une note dont le téléchargement a échoué vaut "" (comportement Notion).
        let notes: [(section: NoteSection, markdown: String)]
        /// Raison pour laquelle Obsidian ne doit pas toucher aux fichiers de cet enregistrement
        /// (note indisponible) : une section vide effacerait le contenu déjà écrit.
        let obsidianFailure: String?
    }

    /// Obsidian est écrit par lots : progression visible et état persisté à chaque lot.
    private static let obsidianChunkSize = 25

    func syncAll(settings: AppSettings, scope: SyncScope) async {
        guard !isSyncing, !recordings.isEmpty else { return }
        let toNotion = settings.notionConfigured && (scope == .all || settings.notionAutoSync)
        #if os(macOS)
        let toObsidian = settings.obsidianConfigured && (scope == .all || settings.obsidianAutoSync)
        #else
        let toObsidian = false
        #endif
        guard toNotion || toObsidian else { return }

        isSyncing = true
        syncReports = []
        syncDone = 0
        #if os(macOS)
        // Obsidian seul en synchro récente : seules les réunions retenues sont traitées, le total
        // doit les refléter pour que la progression atteigne 100 %.
        var targets: [Recording] = []
        for rec in recordings {
            if !toNotion, scope == .recent, !(await obsidianKeeps(rec)) { continue }
            targets.append(rec)
        }
        #else
        let targets = recordings
        #endif
        guard !targets.isEmpty else {
            isSyncing = false
            return
        }
        // Une étape par enregistrement pour l'assemblage (+ écriture Obsidian), une pour Notion.
        syncTotal = targets.count * (toNotion ? 2 : 1)

        // Obsidian d'abord (local, rapide), par lots ; Notion ensuite sur le contenu déjà assemblé.
        var forNotion: [AssembledRecording] = []
        #if os(macOS)
        var obsidianReport: SyncReport?
        #endif
        for start in stride(from: 0, to: targets.count, by: Self.obsidianChunkSize) {
            var batch: [AssembledRecording] = []
            for rec in targets[start..<min(start + Self.obsidianChunkSize, targets.count)] {
                batch.append(await assemble(rec))
                syncDone += 1
            }
            #if os(macOS)
            if toObsidian {
                let report = await syncToObsidian(batch, settings: settings, scope: scope)
                obsidianReport = obsidianReport.map { ObsidianSyncService.merge($0, report) } ?? report
            }
            #endif
            if toNotion { forNotion += batch }
        }
        #if os(macOS)
        if let obsidianReport { syncReports.append(("Obsidian", obsidianReport)) }
        #endif

        if toNotion {
            let items = forNotion.map { a in
                NotionSyncService.Item(recording: a.recording, notes: a.notes.map {
                    .init(title: $0.section.displayTitle, markdown: $0.markdown,
                          imageMap: $0.section.downloadLinkMap ?? [:])
                })
            }
            let offset = syncDone
            let report = await NotionSyncService.shared.sync(
                items: items,
                token: settings.notionToken,
                databaseID: settings.notionDatabaseID
            ) { done, _ in
                Task { @MainActor in self.syncDone = offset + done }
            }
            syncReports.append(("Notion", report))
        }

        showSyncReport = true
        isSyncing = false
    }

    /// On privilégie un détail FRAIS : les notes distantes et les images sont servies par des
    /// URLs S3 pré-signées qui expirent — un cache disque pourrait contenir des liens morts.
    /// Repli sur le cache uniquement si le réseau échoue.
    private func assemble(_ rec: Recording) async -> AssembledRecording {
        let detail = try? await PlaudAPI.shared.getFile(id: rec.id)
        let noteList: [NoteSection]
        var failure: String?
        if let detail {
            noteList = detail.noteList ?? []
            await PlaudCache.shared.saveNotes(id: rec.id, notes: noteList)
            cachedIds.insert(rec.id)
        } else if let cached = await PlaudCache.shared.loadNotes(id: rec.id) {
            noteList = cached
        } else {
            // Ni détail ni cache : zéro note connue, pas « aucune note » — Obsidian n'y touche pas.
            noteList = []
            failure = "\(rec.displayName) : notes indisponibles (détail non chargé)"
        }
        var resolved: [(section: NoteSection, markdown: String)] = []
        for note in noteList {
            var markdown = ""
            do {
                markdown = try await rawNoteMarkdown(note)
                // Sans détail frais, le lien du cache est peut-être périmé : pas de réécriture Obsidian.
                if detail == nil, needsDownload(note), failure == nil {
                    failure = "\(rec.displayName) : « \(note.displayTitle) » indisponible (détail non chargé)"
                }
            } catch {
                if failure == nil {
                    failure = "\(rec.displayName) : « \(note.displayTitle) » indisponible (\(error.localizedDescription))"
                }
            }
            // Les liens internes plaud:// n'ont pas de sens hors de l'app.
            resolved.append((note, PlaudNoteLinks.forExport(markdown)))
        }
        return AssembledRecording(recording: rec, detail: detail, notes: resolved, obsidianFailure: failure)
    }

    #if os(macOS)
    private func syncToObsidian(_ assembled: [AssembledRecording], settings: AppSettings,
                                scope: SyncScope) async -> SyncReport {
        let vault = URL(fileURLWithPath: settings.obsidianVaultPath, isDirectory: true)
        let subfolder = settings.obsidianSubfolderTrimmed
        // Images are only written when the attachments folder is verified inside the vault.
        let attachments = ObsidianSyncService.attachmentsDirectory(vault: vault, subfolder: subfolder)

        var report = SyncReport()
        var meetings: [ObsidianMeeting] = []
        for a in assembled {
            let rec = a.recording
            if scope == .recent, !(await obsidianKeeps(rec)) { continue }
            if let failure = a.obsidianFailure {
                report.failed += 1
                report.errors.append(failure)
                continue
            }
            let segments: [TranscriptSegment]
            do {
                segments = try await transcriptSegments(for: a)
            } catch {
                report.failed += 1
                report.errors.append("\(rec.displayName) : \(error.localizedDescription)")
                continue
            }
            var notes: [(title: String, markdown: String)] = []
            var summary: String?
            for n in a.notes {
                let markdown = await localizingImages(n.markdown, in: n.section, recordingID: rec.id,
                                                      attachments: attachments, vault: vault)
                if n.section.dataType == "auto_sum_note" {
                    summary = markdown
                } else {
                    notes.append((n.section.displayTitle, markdown))
                }
            }
            let labels = Array(Set(segments.compactMap {
                $0.speaker?.trimmingCharacters(in: .whitespacesAndNewlines)
            }.filter { !$0.isEmpty })).sorted()
            meetings.append(ObsidianMeeting(
                plaudID: rec.id,
                title: rec.displayName,
                date: rec.date,
                durationMs: rec.duration,
                summary: summary,
                notes: notes,
                speakerLabels: labels,
                segments: segments.map {
                    ObsidianSegment(startMs: $0.startTime ?? 0, speaker: $0.speaker, text: $0.content ?? "")
                }
            ))
        }

        guard !meetings.isEmpty else { return report }
        // La progression est comptée par enregistrement assemblé (le lot local s'écrit vite).
        let result = await ObsidianSyncService.shared.sync(
            meetings: meetings, vault: vault, subfolder: subfolder, progress: { _, _ in })
        return ObsidianSyncService.merge(report, result)
    }

    private struct TranscriptUnavailable: LocalizedError {
        var errorDescription: String? { "transcription indisponible" }
    }

    /// Synchro récente (< 30 jours) ou réunion jamais synchronisée vers Obsidian.
    private func obsidianKeeps(_ rec: Recording) async -> Bool {
        let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? .distantPast
        if let d = rec.date, d >= cutoff { return true }
        return await ObsidianSyncStore.shared.record(for: rec.id) == nil
    }

    /// Transcription polie si disponible, sinon brute. Seule la version polie est mise en cache,
    /// et le cache ne sert que pour les réunions de plus de 30 jours (les récentes peuvent encore
    /// changer côté Plaud). Sans détail réseau, repli sur le cache s'il existe.
    private func transcriptSegments(for a: AssembledRecording) async throws -> [TranscriptSegment] {
        let id = a.recording.id
        let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? .distantPast
        let isOld = a.recording.date.map { $0 < cutoff } ?? false
        if isOld, let cached = await PlaudCache.shared.loadTranscript(id: id) { return cached }
        guard let detail = a.detail else {
            if let cached = await PlaudCache.shared.loadTranscript(id: id) { return cached }
            throw TranscriptUnavailable()
        }
        if let url = detail.polishedTranscriptURL {
            let polished = try await PlaudAPI.shared.fetchPolished(from: url)
            if !polished.isEmpty {
                await PlaudCache.shared.saveTranscript(id: id, segments: polished)
                return polished
            }
        }
        return detail.transcriptSegments
    }

    /// Télécharge les images d'une note dans `<vault>/<subfolder>/_attachments/` et remplace leur
    /// chemin Markdown par un lien Obsidian `![[fichier]]`. No-op si `downloadLinkMap` est vide ;
    /// une image qui échoue garde son lien d'origine.
    private func localizingImages(_ markdown: String, in section: NoteSection, recordingID: String,
                                  attachments dir: URL?, vault: URL) async -> String {
        guard let map = section.downloadLinkMap, !map.isEmpty, let dir else { return markdown }
        var out = markdown
        for (path, link) in map {
            let base = (path as NSString).lastPathComponent
            guard !base.isEmpty, base != "..", base != ".", let url = URL(string: link) else { continue }
            let fileName = "\(recordingID)-\(base)"
            guard let pattern = try? NSRegularExpression(
                pattern: "!\\[[^\\]]*\\]\\(\\s*<?" + NSRegularExpression.escapedPattern(for: path) + ">?\\s*\\)"),
                  pattern.firstMatch(in: out, range: NSRange(out.startIndex..., in: out)) != nil
            else { continue }
            let target = dir.appendingPathComponent(fileName)
            // Déjà présent (ou déchargé par iCloud) : pas de nouveau téléchargement.
            if !FileManager.default.fileExists(atPath: target.path), !ObsidianVault.isEvicted(target) {
                do {
                    let (data, resp) = try await URLSession.shared.data(from: url)
                    if let http = resp as? HTTPURLResponse, http.statusCode != 200 { continue }
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    try ObsidianSyncService.writeInsideVault(data, to: target, vault: vault)
                } catch { continue }
            }
            out = pattern.stringByReplacingMatches(
                in: out, range: NSRange(out.startIndex..., in: out),
                withTemplate: NSRegularExpression.escapedTemplate(for: "![[\(fileName)]]"))
        }
        return out
    }
    #endif

    func loadPolishedTranscript() async {
        guard let rec = selectedRecording, polishedSegments.isEmpty else { return }
        isLoadingPolished = true
        do {
            let detail = try await PlaudAPI.shared.getFile(id: rec.id)
            if let url = detail.polishedTranscriptURL {
                polishedSegments = try await PlaudAPI.shared.fetchPolished(from: url)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoadingPolished = false
    }
}
