import SwiftUI

struct RecordingDetailView: View {
    @Environment(AppSettings.self) private var settings
    @Bindable var vm: RecordingsViewModel
    @State private var selectedTab = 0
    @State private var transcriptType = 0  // 0=Brute, 1=Polie, 2=Plan

    var recording: Recording? { vm.selectedRecording }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            if let rec = recording {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(rec.displayName)
                            .font(.title2.bold())
                            .textSelection(.enabled)
                        HStack(spacing: 6) {
                            Label(rec.dateFormatted, systemImage: "calendar")
                            if !rec.durationFormatted.isEmpty {
                                Text("·").foregroundStyle(.tertiary)
                                Label(rec.durationFormatted, systemImage: "clock")
                            }
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            }

            Divider()

            // Tab bar
            Picker("", selection: $selectedTab) {
                Text(settings.t("tab_summary")).tag(0)
                Text(settings.t("tab_notes")).tag(1)
                Text(settings.t("tab_transcription")).tag(2)
                Text(settings.t("tab_speakers")).tag(3)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)

            Divider()

            // Content
            ZStack {
                if vm.isLoadingDetail && (selectedTab == 0 || selectedTab == 1) {
                    ProgressView(settings.t("loading"))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    switch selectedTab {
                    case 0:
                        NotesView(vm: vm, summaryOnly: true)
                    case 1:
                        NotesView(vm: vm, summaryOnly: false)
                    case 2:
                        transcriptTab
                    case 3:
                        InterlocutorsView(segments: vm.transcriptSegments)
                    default:
                        EmptyView()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // Action de la vue dans la barre d'outils (titre + symbole) plutôt que dans l'en-tête :
        // sur iPhone Duo, la barre passe sur le côté et le titre sert au menu de débordement.
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await vm.refreshCurrentRecording() }
                } label: {
                    Label(settings.t("refresh_recording"), systemImage: "arrow.clockwise")
                }
                .disabled(recording == nil || vm.isLoadingDetail)
                .help(settings.t("refresh_recording_help"))
            }
        }
        // Commandes de menu macOS (⌘1…⌘4) : ciblent l'onglet de la fenêtre active.
        .focusedSceneValue(\.detailTab, $selectedTab)
        .onChange(of: selectedTab) { _, tab in
            switch tab {
            case 2: Task { await vm.loadTranscript() }
            case 3: Task { await vm.loadTranscript() }
            default: break
            }
        }
        .onChange(of: transcriptType) { _, type in
            if type == 1 { Task { await vm.loadPolishedTranscript() } }
            else if type == 0 { Task { await vm.loadTranscript() } }
        }
        // Clic sur un horodatage dans une note → transcription brute, au bon passage.
        .onChange(of: vm.transcriptJump) { _, ms in
            guard ms != nil else { return }
            transcriptType = 0
            selectedTab = 2
        }
        .onChange(of: vm.selectedRecording?.id) { _, _ in
            selectedTab = 0
            transcriptType = 0
        }
    }

    @ViewBuilder
    private var transcriptTab: some View {
        VStack(spacing: 0) {
            // Sous-picker de type de transcription
            Picker("", selection: $transcriptType) {
                Text(settings.t("tr_raw")).tag(0)
                Text(settings.t("tr_polished")).tag(1)
                Text(settings.t("tr_outline")).tag(2)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)

            Divider()

            ZStack {
                if vm.isLoadingDetail && transcriptType != 1 {
                    ProgressView(settings.t("loading_transcript"))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if vm.isLoadingPolished && transcriptType == 1 {
                    ProgressView(settings.t("loading_polished"))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    switch transcriptType {
                    case 0:
                        TranscriptView(segments: vm.transcriptSegments, jumpTo: $vm.transcriptJump)
                    case 1:
                        TranscriptView(segments: vm.polishedSegments)
                    case 2:
                        OutlineView(segments: vm.outlineSegments, transcript: vm.transcriptSegments)
                    default:
                        EmptyView()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - Valeurs de scène pour les commandes de menu (par fenêtre)

extension FocusedValues {
    /// View model de la fenêtre active (actualiser, synchroniser).
    @Entry var recordingsVM: RecordingsViewModel?
    /// Onglet affiché dans le détail de la fenêtre active.
    @Entry var detailTab: Binding<Int>?
}
