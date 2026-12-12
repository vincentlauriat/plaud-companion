import SwiftUI

struct RecordingListView: View {
    @Environment(AppSettings.self) private var settings
    @Bindable var vm: RecordingsViewModel
    @Binding var selectedId: String?

    var body: some View {
        List(selection: $selectedId) {
            ForEach(vm.grouped, id: \.key) { group in
                Section(settings.t(group.key)) {
                    ForEach(group.recordings) { rec in
                        RecordingRowView(
                            recording: rec,
                            isCached: vm.cachedIds.contains(rec.id)
                        )
                        .tag(rec.id)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        #if os(iOS)
        // Tirer pour actualiser : geste standard d'une liste iOS (même action que le bouton).
        .refreshable { await vm.refreshAndAutoSync(settings: settings) }
        #endif
        .searchable(text: $vm.searchText, placement: .sidebar, prompt: settings.t("search_placeholder"))
        .navigationTitle(settings.t("app_name"))
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button {
                    Task { await vm.refreshAndAutoSync(settings: settings) }
                } label: {
                    if vm.isLoadingList {
                        ProgressView().scaleEffect(0.65)
                    } else {
                        Label(settings.t("refresh"), systemImage: "arrow.clockwise")
                    }
                }
                .disabled(vm.isLoadingList)
                .help(settings.t("refresh_help"))
            }
            if settings.notionConfigured || settings.obsidianConfigured {
                ToolbarItem(placement: .automatic) {
                    Button {
                        Task { await vm.syncAll(settings: settings, scope: .all) }
                    } label: {
                        if vm.isSyncing {
                            HStack(spacing: 4) {
                                ProgressView().scaleEffect(0.65)
                                if vm.syncTotal > 0 {
                                    Text("\(vm.syncDone)/\(vm.syncTotal)")
                                        .font(.caption)
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                }
                            }
                        } else {
                            Label(settings.t(settings.obsidianConfigured ? "sync_cmd" : "notion_sync"), systemImage: "arrow.triangle.2.circlepath")
                        }
                    }
                    .disabled(vm.isSyncing || vm.isLoadingList)
                    .help(settings.t(settings.obsidianConfigured ? "sync_help" : "notion_sync_help"))
                }
            }
        }
        .overlay {
            if vm.recordings.isEmpty && !vm.isLoadingList {
                ContentUnavailableView(
                    settings.t("no_recordings_title"),
                    systemImage: "mic.slash",
                    description: Text(settings.t("no_recordings_desc"))
                )
            }
        }
    }
}
