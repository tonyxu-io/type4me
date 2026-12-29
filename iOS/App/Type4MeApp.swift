import AVFoundation
import SwiftUI
import Type4MeTransferCore

@main
struct Type4MeApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        SharedSettings.keepEarlierRecordsOn()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(model.session)
                .environmentObject(model.history)
                .environmentObject(model.log)
                .onOpenURL { model.handle(url: $0) }
                .onChange(of: scenePhase) { _, phase in
                    model.log.add(L("App 状态：\(phase)（会话\(model.session.status)）", "App state: \(phase) (session \(model.session.status))"))
                    SharedSettings.appIsInFront = phase == .active
                    if phase == .active { model.didBecomeActive() }
                    // The go-back screen has done its job once the user
                    // has left; next time the app opens on Home.
                    if phase == .background {
                        model.showsSessionStarted = false
                        ContextRefresh.schedule()
                        CloudSync.shared.appDidLeave()
                    }
                }
        }
        .backgroundTask(.appRefresh(ContextRefresh.identifier)) { await ContextRefresh.run() }
    }
}

@MainActor
final class AppModel: ObservableObject {
    let history = HistoryStore.shared
    let log = DiagnosticsLog()
    let session: VoiceSession

    @Published var onboardingCompleted = AppSettings.onboardingCompleted
    @Published var keyboardSeen = SharedSettings.keyboardLastSeen != nil
    /// A scanned sync waiting for the user to pick what to import.
    @Published var pendingImport: PendingImport?
    @Published var showsSessionStarted = false
    /// Asking to send speech and text to the configured services (`AIConsent`).
    @Published var showsAIConsent = false
    /// Asking about iCloud Sync, once and before anything syncs.
    @Published var showsSyncNotice = false
    private var pendingSessionStart: (trigger: String, confirm: Bool)?
    @Published var configVersion = 0
    @Published var tab: AppTab = .home
    /// Pages pushed on the Settings tab, so other tabs can open one directly.
    @Published var settingsPath: [SettingsRoute] = []
    @Published var showsScanner = false
    /// A code already scanned by the system camera, handed to the scanner.
    @Published var scannerSeed: String?
    /// Changing it rebuilds the interface in the new language.
    @Published private(set) var language = AppLanguage.current

    init() {
        // Before the keyboard's setup is written for the first time.
        AIConsent.separateAssist()
        AIConsent.resumeOnHold()
        session = VoiceSession(history: history, log: log)
        collectFromKeyboard()
        ConfigStore.refreshSharedFlags()
        DarwinNotifier.shared.observe(DarwinName.inbox) { [weak self] in self?.collectFromKeyboard() }
        // Before the keyboard next reads the library.
        ModeLibrary.addIntelliSenseIfNeeded()
        SharedSettings.convertSelectedModeIfNeeded()
        NotificationCenter.default.addObserver(forName: CloudSync.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.takeOverSync() }
        }
        DarwinNotifier.shared.observe(DarwinName.keyboardAppeared) { [weak self] in
            guard let self else { return }
            self.keyboardSeen = true
            Task { await ContextSync.shared.refreshIfDue() }
            Task { await CloudSync.shared.syncIfDue() }
            // A keyboard that shows up mid-run is usually a new keyboard
            // process after the old one died.
            let status = self.session.status
            if status == .recording || status == .processing {
                self.log.add(L("\(status) 时键盘重新出现了", "The keyboard reappeared while \(status)"))
            }
        }
        // Goes on in the background for as long as a voice session keeps the
        // app running.
        Task { await ContextSync.shared.keepUpdated() }
        #if DEBUG
        DemoSeed.apply(to: self)
        #endif
    }

    var hasConfig: Bool { ConfigStore.asr != nil }

    var micGranted: Bool { AVAudioApplication.shared.recordPermission == .granted }

    func handle(url: URL) {
        guard url.scheme == SharedContainer.urlScheme else { return }
        switch url.host {
        case Type4MeTransferCodec.urlHost:
            // A whole setup in one code goes straight to the import page. One
            // code of a series, or one that can't be read, continues in the
            // scanner, which collects the rest and explains failures.
            if let payload = try? Type4MeTransferCodec.decode(url.absoluteString) {
                pendingImport = PendingImport(payload: payload)
            } else {
                scannerSeed = url.absoluteString
                showsScanner = true
            }
        case "session":
            startSession(trigger: L("从键盘跳转", "opened from the keyboard"), confirm: true)
        case "settings":
            tab = .settings
            settingsPath = url.path == "/assist" ? [.assist] : []
        default:
            break
        }
    }

    /// Opening the app is enough to arm dictation: the session starts here,
    /// in the foreground, and the keyboard can use it after the user leaves.
    /// nil follows the system language.
    func setLanguage(_ override: AppLanguage?) {
        AppLanguage.override = override
        language = AppLanguage.current
    }

    /// What the keyboard dictated and learned without the app.
    private func collectFromKeyboard() {
        let items = KeyboardInbox.drain()
        guard !items.isEmpty else { return }
        history.merge(items.compactMap(\.entry))
        for update in items.compactMap(\.delivery) { history.update(id: update.entryID, delivery: update.outcome) }
        let added = items.compactMap(\.hotword).filter { VocabularyStore.shared.addHotword($0) }.count
        log.add(L(
            "收到键盘独立完成的 \(items.compactMap(\.entry).count) 条听写、\(added) 个热词",
            "Took in \(items.compactMap(\.entry).count) dictations and \(added) hotwords from the keyboard"
        ))
    }

    /// Settings › Record in Keyboard. On, the keyboard gets its own copy of
    /// the setup and the voice session has nothing left to do.
    func setKeyboardRecording(_ on: Bool) {
        SharedSettings.keyboardRecording = on
        KeyboardSetupMirror.refresh()
        guard on else {
            startSessionIfDue()
            return
        }
        askKeyboardConsentIfNeeded()
        if AVAudioApplication.shared.recordPermission == .undetermined {
            // WebKit records under this app's permission, and the keyboard
            // can't ask for it.
            AVAudioApplication.requestRecordPermission { _ in }
        }
        endSessionIfKeyboardDictates()
    }

    private func endSessionIfKeyboardDictates() {
        guard session.isActive, KeyboardSetupMirror.isInPlace else { return }
        session.endSession(reason: L("键盘自己听写，不需要会话", "the keyboard dictates by itself"))
    }

    /// Without the user's OK the keyboard has no copy of the setup, so ask
    /// here rather than when they next want to talk.
    func askKeyboardConsentIfNeeded() {
        guard SharedSettings.keyboardRecording, onboardingCompleted, hasConfig, pendingImport == nil,
              !AIConsent.isGranted
        else { return }
        showsAIConsent = true
    }

    private func startSessionIfDue() {
        guard onboardingCompleted, hasConfig, micGranted, !session.isActive, !KeyboardSetupMirror.isInPlace else { return }
        startSession(trigger: L("打开 App", "app opened"))
    }

    func didBecomeActive() {
        // The system language may have changed while we were away.
        if language != AppLanguage.current { language = AppLanguage.current }
        keyboardSeen = SharedSettings.keyboardLastSeen != nil
        TypingHistoryStore.shared.reload()
        session.appDidBecomeActive()
        // A copy that couldn't be saved before gets another chance.
        KeyboardSetupMirror.refresh()
        UpdateCheck.shared.checkIfDue()
        Task { await ContextSync.shared.refreshIfDue() }
        collectFromKeyboard()
        Task { await CloudSync.shared.sync() }
        startSessionIfDue()
        askKeyboardConsentIfNeeded()
        askAboutSyncIfNeeded()
    }

    /// Not on top of another question.
    func askAboutSyncIfNeeded() {
        guard CloudSync.shared.needsNotice, onboardingCompleted, pendingImport == nil,
              !showsAIConsent, !showsSessionStarted, !showsScanner
        else { return }
        showsSyncNotice = true
    }

    func answerSyncNotice(syncs: Bool) {
        CloudSync.shared.answerNotice(syncs: syncs)
        showsSyncNotice = false
    }

    /// Another iPhone changed something. Withdrawn there, it ends here too.
    private func takeOverSync() {
        if language != AppLanguage.current { language = AppLanguage.current }
        if session.isActive, hasConfig, !AIConsent.isGranted {
            session.endSession(reason: L("在另一台 iPhone 上撤回了第三方 AI 服务授权", "third-party AI permission withdrawn on another iPhone"))
        }
        endSessionIfKeyboardDictates()
        configVersion += 1
    }

    /// Starts the voice session once the user has agreed to send speech and
    /// text to the configured services; otherwise asks first and starts it
    /// from the answer. `confirm` shows the "session on" page afterwards.
    func startSession(trigger: String, confirm: Bool = false) {
        guard AIConsent.isGranted else {
            pendingSessionStart = (trigger, confirm)
            showsAIConsent = true
            return
        }
        session.startSession(trigger: trigger)
        if confirm, session.isActive { showsSessionStarted = true }
    }

    func answerAIConsent(agreed: Bool) {
        showsAIConsent = false
        let pending = pendingSessionStart
        pendingSessionStart = nil
        guard agreed else { return }
        AIConsent.grant()
        KeyboardSetupMirror.refresh()
        log.add(L(
            "已同意向 \(AIConsent.recipients.map(\.name).joined(separator: "、")) 发送语音和文字",
            "Agreed to send speech and text to \(AIConsent.recipients.map(\.name).joined(separator: ", "))"
        ))
        endSessionIfKeyboardDictates()
        // Opening the app would have started a session; the keyboard no
        // longer needs one. A link from the keyboard still gets it.
        if let pending, micGranted, !session.isActive, pending.confirm || !KeyboardSetupMirror.isInPlace {
            startSession(trigger: pending.trigger, confirm: pending.confirm)
        }
    }

    func revokeAIConsent() {
        AIConsent.revokeAll()
        KeyboardSetupMirror.refresh()
        session.endSession(reason: L("撤回第三方 AI 服务授权", "third-party AI permission withdrawn"))
        configVersion += 1
    }

    func completeOnboarding() {
        AppSettings.onboardingCompleted = true
        onboardingCompleted = true
        didBecomeActive()
    }

    func importConfig(_ payload: Type4MeTransferPayload) throws {
        try importConfig(payload, selection: ConfigStore.ImportSelection(all: payload))
    }

    func importConfig(_ payload: Type4MeTransferPayload, selection: ConfigStore.ImportSelection) throws {
        try ConfigStore.save(payload, selection: selection)
        let modes = (payload.modes ?? []).filter { selection.modes.contains($0.id) }
        if !modes.isEmpty { ModeStore.shared.applySync(modes) }
        let hotwords = selection.hotwords ? payload.hotwords ?? [] : []
        let snippets = selection.snippets ? payload.snippets ?? [] : []
        if !hotwords.isEmpty || !snippets.isEmpty {
            VocabularyStore.shared.applySync(hotwords: hotwords, snippets: snippets)
        }
        if selection.textOutput, let textOutput = payload.textOutput {
            TextOutputSettings.apply(textOutput)
        }
        KeyboardSetupMirror.refresh()
        AppSettings.syncedFromMac = true
        configVersion += 1
        let asrCount = payload.allASRs.filter { selection.asrs.contains($0.provider) }.count
        let llmCount = payload.allLLMs.filter { selection.llms.contains($0.provider) }.count
        log.add(L(
            "已从 \(payload.sourceName ?? "Mac") 同步：识别服务 \(asrCount) 个，处理模型 \(llmCount) 个，模式 \(modes.count) 个，热词 \(hotwords.count) 个，片段替换 \(snippets.count) 条",
            "Synced from \(payload.sourceName ?? "Mac"): \(asrCount) speech services, \(llmCount) text models, \(modes.count) modes, \(hotwords.count) hotwords, \(snippets.count) snippets"
        ))
        if onboardingCompleted { didBecomeActive() }
    }
}

enum AppTab: Hashable {
    case home, settings
}

struct PendingImport: Identifiable {
    let id = UUID()
    let payload: Type4MeTransferPayload
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Group {
            if model.onboardingCompleted {
                // The Mac window's sidebar (Home, Settings) as the iOS 26
                // Liquid Glass tab bar.
                TabView(selection: $model.tab) {
                    Tab(L("首页", "Home"), systemImage: "house", value: AppTab.home) {
                        NavigationStack { HomeView() }
                    }
                    Tab(L("设置", "Settings"), systemImage: "gearshape", value: AppTab.settings) {
                        NavigationStack(path: $model.settingsPath) {
                            SettingsView()
                                .navigationDestination(for: SettingsRoute.self) { $0.destination }
                        }
                        // Forms stay a reading width on iPhone Duo's inner display.
                        .readableScrollWidth()
                    }
                }
            } else {
                OnboardingView()
            }
        }
        .tint(T4.accent)
        .toggleStyle(T4SwitchStyle())
        .id(model.language)
        .environment(\.locale, model.language.locale)
        .sheet(item: $model.pendingImport) { pending in
            NavigationStack { ImportView(payload: pending.payload) }
        }
        .fullScreenCover(isPresented: $model.showsSessionStarted) {
            SessionStartedView()
        }
        .sheet(isPresented: $model.showsAIConsent, onDismiss: { model.askAboutSyncIfNeeded() }) {
            AIConsentView()
                .interactiveDismissDisabled()
        }
        .sheet(isPresented: $model.showsSyncNotice) {
            CloudSyncNotice { model.answerSyncNotice(syncs: $0) }
                .interactiveDismissDisabled()
        }
        .sheet(isPresented: $model.showsScanner, onDismiss: { model.scannerSeed = nil }) {
            ConfigScannerSheet(seed: model.scannerSeed) { payload in
                model.showsScanner = false
                model.scannerSeed = nil
                model.pendingImport = PendingImport(payload: payload)
            }
        }
    }
}
