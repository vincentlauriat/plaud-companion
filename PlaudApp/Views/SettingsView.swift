import SwiftUI
#if os(macOS)
import AppKit
#endif

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @State private var testing = false
    @State private var testResult: String?
    @State private var cacheCleared = false
    @State private var plaudInfo: PlaudTokenInfo?
    @State private var refreshingPlaud = false
    @State private var plaudMessage: String?
    @State private var loggingIn = false
    @State private var loginTask: Task<Void, Never>?
    // Brouillon du jeton Notion : rien n'est écrit dans le trousseau avant « Enregistrer ».
    @State private var notionDraft = ""
    @State private var notionTokenError: String?
    @State private var confirmingNotionRemoval = false
    #if os(macOS)
    @State private var obsidianResetMessage: String?
    #endif
    #if os(iOS)
    @State private var tokenInput = ""
    @State private var tokenPresent = false
    @State private var tokenMessage: String?
    #endif

    var body: some View {
        @Bindable var settings = settings

        Form {
            #if os(macOS)
            // Compte Plaud : la connexion se fait hors de l'app (login MCP via Claude
            // Code qui écrit ~/.plaud/tokens-mcp.json) — cette section rend l'état du
            // token visible et permet de le renouveler sans attendre un échec réseau.
            Section(settings.t("settings_plaud_account")) {
                plaudStatusRows
                if PlaudOAuth.isConfigured {
                    HStack {
                        Button(settings.t("plaud_login")) {
                            loginTask = Task { await loginToPlaud() }
                        }
                        .disabled(loggingIn)
                        if loggingIn {
                            ProgressView().scaleEffect(0.6)
                            Text(settings.t("plaud_login_waiting")).font(.caption).foregroundStyle(.secondary)
                            Button(settings.t("cancel")) { loginTask?.cancel() }
                        }
                    }
                }
                Text(settings.t(PlaudOAuth.isConfigured ? "plaud_login_help" : "plaud_reconnect_help"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .task { plaudInfo = await TokenStore.shared.tokenInfo() }
            // Fermer les Réglages abandonne une connexion en cours (libère le port 8199).
            .onDisappear { loginTask?.cancel() }
            #endif

            #if os(iOS)
            // Authentification : sur iOS, pas de fichier ~/.plaud partagé → l'utilisateur
            // colle le contenu de tokens-mcp.json (copié depuis son Mac).
            Section(settings.t("settings_token")) {
                plaudStatusRows
                Text(tokenPresent ? settings.t("token_present") : settings.t("token_absent"))
                    .font(.callout)
                    .foregroundStyle(tokenPresent ? Color.secondary : Color.primary)
                TextEditor(text: $tokenInput)
                    .font(.system(.footnote, design: .monospaced))
                    .frame(minHeight: 90)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Button(settings.t("token_save")) {
                    Task { await saveToken() }
                }
                .disabled(tokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if let tokenMessage {
                    Text(tokenMessage).font(.caption).foregroundStyle(.secondary)
                }
            }
            .task {
                tokenPresent = await TokenStore.shared.hasToken()
                plaudInfo = await TokenStore.shared.tokenInfo()
            }
            #endif

            Section(settings.t("settings_appearance")) {
                Picker(settings.t("settings_appearance"), selection: $settings.appearanceRaw) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Text(settings.t(mode.titleKey)).tag(mode.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            Section(settings.t("settings_language")) {
                Picker(settings.t("settings_language"), selection: $settings.languageRaw) {
                    ForEach(AppLanguage.allCases) { lang in
                        Text(lang == .system ? settings.t("language_system") : lang.nativeName)
                            .tag(lang.rawValue)
                    }
                }
                .labelsHidden()
            }

            Section(settings.t("settings_notion")) {
                notionTokenRows
                TextField(settings.t("notion_database"), text: $settings.notionDatabaseID)
                Toggle(settings.t("notion_autosync"), isOn: $settings.notionAutoSync)

                HStack {
                    Button(settings.t("notion_test")) {
                        Task { await testConnection() }
                    }
                    .disabled(!settings.notionConfigured || testing)
                    .help(settings.t("notion_test_help"))
                    if testing { ProgressView().scaleEffect(0.6) }
                    if let testResult {
                        Text(testResult).font(.callout).foregroundStyle(.secondary)
                    }
                }

                Button(settings.t("notion_reset"), role: .destructive) {
                    Task {
                        await NotionSyncStore.shared.reset()
                        testResult = settings.t("notion_reset_done")
                    }
                }
                .help(settings.t("notion_reset_help"))

                Text(settings.t("notion_help"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            #if os(macOS)
            Section(settings.t("settings_obsidian")) {
                HStack {
                    Text(settings.t("obsidian_vault"))
                    Text(settings.obsidianVaultPath.isEmpty ? "—" : settings.obsidianVaultPath)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button(settings.t("obsidian_choose")) { chooseObsidianVault() }
                }
                TextField(settings.t("obsidian_subfolder"), text: $settings.obsidianSubfolder)
                Toggle(settings.t("obsidian_autosync"), isOn: $settings.obsidianAutoSync)

                Button(settings.t("obsidian_reset"), role: .destructive) {
                    Task {
                        await ObsidianSyncStore.shared.reset()
                        obsidianResetMessage = settings.t("obsidian_reset_done")
                    }
                }
                if let obsidianResetMessage {
                    Text(obsidianResetMessage).font(.callout).foregroundStyle(.secondary)
                }

                Text(settings.t("obsidian_help"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            #endif

            Section(settings.t("settings_cache")) {
                Button(settings.t("cache_clear"), role: .destructive) {
                    Task {
                        await PlaudCache.shared.clearAll()
                        cacheCleared = true
                    }
                }
                .help(settings.t("cache_clear_help"))
                if cacheCleared {
                    Text(settings.t("cache_cleared"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section(settings.t("settings_about")) {
                Text(settings.t("settings_about_text"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        #if os(macOS)
        .frame(width: 460, height: 640)
        #endif
    }

    // MARK: Compte Plaud

    /// Pastille d'état + expiration + bouton de renouvellement du token Plaud.
    @ViewBuilder
    private var plaudStatusRows: some View {
        HStack(spacing: 8) {
            Circle().fill(plaudStatusColor).frame(width: 9, height: 9)
            Text(plaudStatusText).font(.callout)
        }
        if let session = plaudInfo?.refreshExpiresAt {
            Text("\(settings.t(plaudInfo?.sessionStatus == .expired ? "plaud_session_expired_on" : "plaud_session_valid_until")) \(formatDate(session))")
                .font(.caption)
                .foregroundStyle(sessionColor)
        }
        if let expiry = plaudInfo?.expiresAt, plaudInfo?.isExpired == false {
            Text("\(settings.t("plaud_token_valid_until")) \(formatDate(expiry))")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        HStack {
            Button(settings.t("plaud_refresh_now")) {
                Task { await refreshPlaudToken() }
            }
            .disabled(plaudInfo?.hasRefreshToken != true || refreshingPlaud)
            if refreshingPlaud { ProgressView().scaleEffect(0.6) }
            if let plaudMessage {
                Text(plaudMessage).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var sessionColor: Color {
        switch plaudInfo?.sessionStatus {
        case .expiringSoon: return .orange
        case .expired: return .red
        default: return .secondary
        }
    }

    private var plaudStatusColor: Color {
        guard let info = plaudInfo else { return .red }
        if !info.isExpired { return .green }
        return info.hasRefreshToken ? .orange : .red
    }

    private var plaudStatusText: String {
        guard let info = plaudInfo else { return settings.t("plaud_status_absent") }
        if !info.isExpired { return settings.t("plaud_status_connected") }
        return settings.t(info.hasRefreshToken
            ? "plaud_status_expired_refreshable" : "plaud_status_expired")
    }

    private func formatDate(_ date: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: AppLocale.identifier)
        df.dateStyle = .medium
        df.timeStyle = .short
        return df.string(from: date)
    }

    private func refreshPlaudToken() async {
        refreshingPlaud = true
        plaudMessage = nil
        do {
            _ = try await TokenStore.shared.forceRefresh()
            plaudMessage = settings.t("plaud_refresh_ok")
            NotificationCenter.default.post(name: .plaudTokenDidChange, object: nil)
        } catch {
            plaudMessage = error.localizedDescription
        }
        plaudInfo = await TokenStore.shared.tokenInfo()
        refreshingPlaud = false
    }

    #if os(macOS)
    private func loginToPlaud() async {
        loggingIn = true
        plaudMessage = nil
        do {
            try await PlaudOAuth.shared.login()
            plaudMessage = settings.t("plaud_login_ok")
            NotificationCenter.default.post(name: .plaudDidLogin, object: nil)
        } catch is CancellationError {
            plaudMessage = nil
        } catch {
            plaudMessage = error.localizedDescription
        }
        plaudInfo = await TokenStore.shared.tokenInfo()
        loggingIn = false
    }
    #endif

    #if os(iOS)
    private func saveToken() async {
        do {
            try await TokenStore.shared.importToken(json: tokenInput)
            tokenPresent = true
            tokenInput = ""
            tokenMessage = settings.t("token_saved")
            plaudInfo = await TokenStore.shared.tokenInfo()
        } catch {
            tokenMessage = settings.t("token_invalid")
        }
    }
    #endif

    // MARK: Notion

    @ViewBuilder
    private var notionTokenRows: some View {
        if !settings.notionToken.isEmpty {
            HStack {
                Text("\(settings.t("notion_token_saved")) \(NotionTokenValidator.hint(for: settings.notionToken))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(settings.t("notion_token_remove"), role: .destructive) {
                    confirmingNotionRemoval = true
                }
                .confirmationDialog(settings.t("notion_token_remove_confirm"),
                                    isPresented: $confirmingNotionRemoval) {
                    Button(settings.t("notion_token_remove"), role: .destructive) {
                        settings.notionToken = ""
                        notionDraft = ""
                        notionTokenError = nil
                        testResult = nil
                    }
                    Button(settings.t("cancel"), role: .cancel) {}
                }
            }
        }
        HStack {
            SecureField(settings.t(settings.notionToken.isEmpty ? "notion_token" : "notion_token_replace"),
                        text: $notionDraft)
                .onSubmit { Task { await saveNotionToken() } }
                .onChange(of: notionDraft) { _, _ in notionTokenError = nil }
            Button(settings.t("notion_token_save")) {
                Task { await saveNotionToken() }
            }
            .disabled(notionDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        if let notionTokenError {
            Text(notionTokenError).font(.caption).foregroundStyle(.red)
        }
    }

    private func saveNotionToken() async {
        switch NotionTokenValidator.validate(notionDraft) {
        case .empty:
            return
        case .invalid:
            notionTokenError = settings.t("notion_token_invalid")
        case .valid(let token):
            notionTokenError = nil
            settings.notionToken = token
            notionDraft = ""
            if settings.notionConfigured { await testConnection() }
        }
    }

    #if os(macOS)
    private func chooseObsidianVault() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = settings.t("obsidian_choose")
        if !settings.obsidianVaultPath.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: settings.obsidianVaultPath, isDirectory: true)
        }
        if panel.runModal() == .OK, let url = panel.url {
            settings.obsidianVaultPath = url.path
        }
    }
    #endif

    private func testConnection() async {
        testing = true
        testResult = nil
        do {
            _ = try await NotionAPI.shared.resolveTarget(
                id: NotionID.normalize(settings.notionDatabaseID), token: settings.notionToken)
            testResult = settings.t("notion_test_ok")
        } catch {
            testResult = error.localizedDescription
        }
        testing = false
    }
}
