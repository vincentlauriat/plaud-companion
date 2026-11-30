import SwiftUI
#if os(macOS)
import Sparkle
#endif

@main
struct PlaudApp: App {
    @State private var settings = AppSettings()

    #if os(macOS)
    private let updaterController: SPUStandardUpdaterController = {
        let controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        // Vérification en arrière-plan OK, mais jamais de téléchargement/installation
        // sans consentement : l'app ne doit pas être tuée/remplacée en pleine session.
        controller.updater.automaticallyChecksForUpdates = true
        controller.updater.automaticallyDownloadsUpdates = false
        return controller
    }()
    #endif

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(settings)
                .preferredColorScheme(settings.appearance.colorScheme)
        }
        #if os(macOS)
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified)
        .defaultSize(width: 960, height: 640)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appInfo) {
                Button(settings.t("check_updates")) {
                    updaterController.checkForUpdates(nil)
                }
            }
            RecordingCommands(settings: settings)
        }
        #endif

        // Réglages via la scène native macOS (⌘,). Sur iOS, les réglages sont
        // présentés en feuille depuis `ContentView` (pas de scène `Settings`).
        #if os(macOS)
        Settings {
            SettingsView()
                .environment(settings)
        }
        #endif
    }
}

#if os(macOS)
/// Menu « Enregistrement » et onglets dans « Présentation », avec raccourcis clavier.
/// Les actions visent la fenêtre active via `focusedSceneValue` (une fenêtre = un view model).
struct RecordingCommands: Commands {
    let settings: AppSettings
    @FocusedValue(\.recordingsVM) private var vm
    @FocusedValue(\.detailTab) private var tab

    var body: some Commands {
        CommandMenu(settings.t("menu_recording")) {
            Button(settings.t("refresh_list")) {
                guard let vm else { return }
                Task {
                    await vm.refresh()
                    if settings.notionAutoSync && settings.notionConfigured {
                        await vm.syncToNotion(settings: settings)
                    }
                }
            }
            .keyboardShortcut("r")
            .disabled(vm == nil || vm?.isLoadingList == true)

            Button(settings.t("refresh_recording")) {
                guard let vm else { return }
                Task { await vm.refreshCurrentRecording() }
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(vm?.selectedRecording == nil || vm?.isLoadingDetail == true)

            if settings.notionConfigured {
                Divider()
                Button(settings.t("sync_notion_cmd")) {
                    guard let vm else { return }
                    Task { await vm.syncToNotion(settings: settings) }
                }
                .keyboardShortcut("s", modifiers: [.command, .option])
                .disabled(vm == nil || vm?.isSyncing == true)
            }
        }
        CommandGroup(before: .toolbar) {
            let tabs = ["tab_summary", "tab_notes", "tab_transcription", "tab_speakers"]
            ForEach(tabs.indices, id: \.self) { i in
                Button(settings.t(tabs[i])) { tab?.wrappedValue = i }
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
                    .disabled(tab == nil)
            }
            Divider()
        }
    }
}
#endif
