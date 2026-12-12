import SwiftUI

/// Mode de navigation de la barre latérale : par réunion ou par personne.
enum BrowseMode: String, CaseIterable, Identifiable {
    case meetings, people
    var id: String { rawValue }
    var titleKey: String { self == .meetings ? "mode_meetings" : "mode_people" }
}

struct ContentView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.scenePhase) private var scenePhase
    @State private var vm = RecordingsViewModel()
    @State private var selectedId: String?
    @State private var browseMode: BrowseMode = .meetings
    #if os(iOS)
    @State private var showingSettings = false
    #endif

    /// Barre latérale : sélecteur de mode + liste (réunions ou personnes).
    @ViewBuilder private var sidebar: some View {
        VStack(spacing: 0) {
            Picker("", selection: $browseMode) {
                ForEach(BrowseMode.allCases) { mode in
                    Text(settings.t(mode.titleKey)).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            Divider()
            sessionBanner
            switch browseMode {
            case .meetings:
                RecordingListView(vm: vm, selectedId: $selectedId)
            case .people:
                PeopleListView(vm: vm, selectedId: $selectedId)
            }
        }
    }

    /// Bannière discrète quand le refresh token Plaud arrive à échéance (< 2 jours) ou a expiré.
    @ViewBuilder private var sessionBanner: some View {
        let status = vm.plaudInfo?.sessionStatus
        if status == .expiringSoon || status == .expired, let info = vm.plaudInfo {
            VStack(alignment: .leading, spacing: 2) {
                Text(status == .expired
                     ? settings.t("plaud_session_banner_expired")
                     : String(format: settings.t("plaud_session_banner"),
                              info.refreshExpiresAt.map(Self.formatDate) ?? ""))
                    .font(.callout.weight(.semibold))
                Text(settings.t("plaud_session_banner_hint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background((status == .expired ? Color.red : Color.orange).opacity(0.15))
            Divider()
        }
    }

    private static func formatDate(_ date: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: AppLocale.identifier)
        df.dateStyle = .medium
        df.timeStyle = .short
        return df.string(from: date)
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 240, ideal: 280, max: 360)
                #if os(iOS)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showingSettings = true
                        } label: {
                            Image(systemName: "gearshape")
                        }
                    }
                }
                #endif
        } detail: {
            if vm.selectedRecording != nil {
                RecordingDetailView(vm: vm)
            } else {
                EmptySelectionView()
            }
        }
        .focusedSceneValue(\.recordingsVM, vm)
        // Compte rendu de synchro Notion au niveau de la fenêtre : la synchro peut partir du menu
        // ou du raccourci quel que soit le mode de la barre latérale (réunions / personnes).
        .sensoryFeedback(trigger: vm.showSyncReport) { _, shown in
            guard shown, !vm.syncReports.isEmpty else { return nil }
            return vm.syncReports.contains { $0.report.failed > 0 } ? .warning : .success
        }
        .alert(settings.t("notion_sync_done"), isPresented: $vm.showSyncReport) {
            Button(settings.t("ok")) { vm.showSyncReport = false }
        } message: {
            Text(vm.syncReports.map { entry in
                let r = entry.report
                return entry.destination + "\n" + settings.notionSyncSummary(
                    created: r.created, updated: r.updated, skipped: r.skipped,
                    failed: r.failed, errors: r.errors)
            }.joined(separator: "\n\n"))
        }
        .task { await vm.loadRecordings() }
        // La bannière dépend de l'heure : on relit l'échéance à chaque retour au premier plan
        // et après un renouvellement manuel, pas seulement au chargement de la liste.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await vm.reloadPlaudInfo() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: .plaudTokenDidChange)) { _ in
            Task { await vm.reloadPlaudInfo() }
        }
        #if os(macOS)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await vm.reloadPlaudInfo() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .plaudDidLogin)) { _ in
            Task { await vm.loadRecordings(forceRefresh: true) }
        }
        #endif
        .onChange(of: selectedId) { _, id in
            guard let id, let rec = vm.recordings.first(where: { $0.id == id }) else { return }
            Task { await vm.selectRecording(rec) }
        }
        .alert(settings.t("error_title"), isPresented: Binding(
            get: { vm.errorMessage != nil },
            set: { if !$0 { vm.errorMessage = nil } }
        )) {
            Button(settings.t("ok")) { vm.errorMessage = nil }
        } message: {
            Text(vm.errorMessage ?? "")
        }
        #if os(iOS)
        // À la fermeture des Réglages (où l'on colle le token), on recharge la liste.
        .sheet(isPresented: $showingSettings, onDismiss: {
            Task { await vm.loadRecordings() }
        }) {
            NavigationStack {
                SettingsView()
                    .environment(settings)
                    .navigationTitle(settings.t("settings_title"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(settings.t("ok")) { showingSettings = false }
                        }
                    }
            }
        }
        #endif
    }
}
