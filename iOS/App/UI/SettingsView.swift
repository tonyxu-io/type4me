import SwiftUI
import Type4MeTransferCore

/// Pages under Settings. Value based, so Home can open one directly.
enum SettingsRoute: Hashable {
    case dictation, assist, typing, typingAdvanced, vocabulary, privacy, about
    case asr, llm, modes, hotwords, snippets, quickPhrases, corrections, blockedWords, fuzzyPinyin, preferences, appIcon, diagnostics

    @MainActor @ViewBuilder var destination: some View {
        switch self {
        case .dictation: DictationSettingsView()
        case .assist: AssistSettingsView()
        case .typing: TypingSettingsView()
        case .typingAdvanced: AdvancedTypingSettingsView()
        case .vocabulary: VocabularyView()
        case .privacy: PrivacySettingsView()
        case .about: AboutSettingsView()
        case .asr: ASRSettingsView()
        case .llm: LLMSettingsView()
        case .modes: ModeSettingsView()
        case .hotwords: HotwordSettingsView()
        case .snippets: SnippetSettingsView()
        case .quickPhrases: QuickPhrasesView()
        case .corrections: CorrectionsView()
        case .blockedWords: BlockedWordsView()
        case .fuzzyPinyin: FuzzyPinyinView()
        case .preferences: PreferencesView()
        case .appIcon: AppIconSettingsView()
        case .diagnostics: DiagnosticsView()
        }
    }
}

/// Four groups. Each row tells how it is set, so most of the time there is no
/// need to open it.
struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var modes = ModeStore.shared
    @ObservedObject private var vocabulary = VocabularyStore.shared
    @Environment(\.scenePhase) private var scenePhase
    /// The rows read their values as they are drawn: coming back from a page
    /// draws them again.
    @State private var round = 0

    var body: some View {
        // Read here so that a new round draws the rows again, without losing
        // the place in the list as a new `id` would.
        let _ = round
        Form {
            // The title sits in the content, as Home's wordmark does, so both
            // tabs scroll under the same soft fade. Pages pushed from here
            // keep their navigation bar for the back button.
            Section {
                Text(L("设置", "Settings"))
                    .font(.system(size: 31, weight: .heavy))
                    .foregroundStyle(T4.ink)
                    .accessibilityAddTraits(.isHeader)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 6, leading: 4, bottom: 0, trailing: 0))
            }

            // The keyboard can only leave word with Full Access on.
            if SharedSettings.keyboardLastSeen == nil { accessSection }
            if SharedSettings.asrConfigured {
                keyboardSection
                servicesSection
            } else {
                servicesSection
                keyboardSection
            }

            Section {
                NavigationLink(L("隐私与数据", "Privacy & Data"), value: SettingsRoute.privacy)
                NavigationLink(L("通用与关于", "General & About"), value: SettingsRoute.about)
            }
        }
        .scrollContentBackground(.hidden)
        .background(DottedCanvas(base: T4.formBackground))
        .navigationTitle(L("设置", "Settings"))
        // Kept for the back button only. Inline, so the hidden bar's large
        // title doesn't change the insets mid-bounce at the top.
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaBar(edge: .top) { Color.clear.frame(height: 0) }
        .scrollEdgeEffectStyle(.soft, for: .top)
        // Re-read the Keychain-backed rows after an import or an edit.
        .id(model.configVersion)
        .onChange(of: model.settingsPath) { _, path in if path.isEmpty { round += 1 } }
        .onChange(of: scenePhase) { _, phase in if phase == .active { round += 1 } }
    }

    private var accessSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Text(L("键盘还没有打开完全访问", "The Keyboard Doesn't Have Full Access Yet"))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(T4.ink)
                Text(L("听写、AI 辅助和快捷短语都需要它。打开后用一次 Type4Me 键盘，这条提示就会消失。", "Dictation, AI Assist and Quick Phrases need it. Turn it on and use the Type4Me keyboard once, and this goes away."))
                    .font(.system(size: 14))
                    .foregroundStyle(T4.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(L("前往设置", "Open Settings")) { openSystemSettings() }
                    .buttonStyle(PrimaryButtonStyle())
            }
            .padding(.vertical, 4)
        }
    }

    private var keyboardSection: some View {
        Section {
            NavigationLink(value: SettingsRoute.dictation) {
                ValueRow(L("听写", "Dictation"), value: SharedSettings.dictationCleanup.title)
            }
            NavigationLink(value: SettingsRoute.assist) {
                ValueRow(L("AI 辅助", "AI Assist"), value: onOff(AIConsent.assists))
            }
            NavigationLink(value: SettingsRoute.typing) {
                ValueRow(L("打字", "Typing"), value: onOff(SharedSettings.keyboardTyping ?? false))
            }
            NavigationLink(value: SettingsRoute.quickPhrases) {
                let count = SharedSettings.quickPhrases.count
                ValueRow(L("快捷短语", "Quick Phrases"), value: L("\(count) 条", "\(count)"))
            }
            NavigationLink(value: SettingsRoute.vocabulary) {
                ValueRow(
                    L("词汇", "Vocabulary"),
                    value: L("热词 \(vocabulary.hotwords.count) · 片段 \(vocabulary.snippets.count)", "\(vocabulary.hotwords.count) hotwords · \(vocabulary.snippets.count) snippets")
                )
            }
        } header: {
            Text(L("键盘", "Keyboard")).foregroundStyle(T4.secondary)
        }
    }

    private var servicesSection: some View {
        Section {
            NavigationLink(value: SettingsRoute.asr) {
                serviceRow(
                    symbol: "waveform",
                    title: L("识别服务", "Speech Service"),
                    value: ConfigStore.asr.map(asrSummary),
                    ok: SharedSettings.asrConfigured
                )
            }
            NavigationLink(value: SettingsRoute.llm) {
                serviceRow(
                    symbol: "text.bubble",
                    title: L("处理模型", "Text Model"),
                    value: ConfigStore.llm.map { "\(ProviderNames.llm($0.provider)) · \($0.fields["model"] ?? "")" },
                    ok: SharedSettings.llmConfigured
                )
            }
            Button { model.showsScanner = true } label: {
                ActionRow(
                    symbol: "qrcode.viewfinder",
                    title: L("从 Mac 扫码同步", "Scan to Sync from Mac"),
                    detail: L("在 Mac 版侧边栏打开「手机版」，对准二维码", "Open Mobile in the Mac app's sidebar and point at the code")
                )
            }
        } header: {
            Text(L("服务", "Services")).foregroundStyle(T4.secondary)
        } footer: {
            Text(serviceFooter).foregroundStyle(T4.secondary)
        }
    }

    private func onOff(_ isOn: Bool) -> String { isOn ? L("已开", "On") : L("已关", "Off") }

    private func asrSummary(_ endpoint: Type4MeTransferPayload.Endpoint) -> String {
        let summary = PhoneASR.summary(for: endpoint)
        let name = ProviderNames.asr(endpoint.provider)
        return summary.isEmpty ? name : "\(name) · \(summary)"
    }

    private var serviceFooter: String {
        guard let meta = ConfigStore.meta else {
            return L("可以直接在这里填写，也可以从 Mac 导入。每项里都能测试连接。", "Fill them in here or import them from your Mac. Each one has a connection test.")
        }
        let locale = AppLanguage.current.locale
        if let edited = meta.editedAt {
            let date = edited.formatted(.dateTime.month(.defaultDigits).day().hour().minute().locale(locale))
            return L("\(date) 在 iPhone 上修改。", "Edited on this iPhone · \(date).")
        }
        let source = meta.sourceName ?? "Mac"
        let date = meta.importedAt.formatted(.dateTime.month(.defaultDigits).day().hour().minute().locale(locale))
        return L("\(source) · \(date) 导入。", "Imported from \(source) · \(date).")
    }

    private func serviceRow(symbol: String, title: String, value: String?, ok: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(T4.ink)
                .frame(width: 30, height: 30)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(T4.ink)
                Text(value ?? L("未配置", "Not set up"))
                    .font(.system(size: 13))
                    .foregroundStyle(T4.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Circle()
                .fill(ok ? T4.success : T4.controlOutline)
                .frame(width: 8, height: 8)
                .accessibilityLabel(ok ? L("已配置", "Set up") : L("未配置", "Not set up"))
        }
    }
}

@MainActor
func openSystemSettings() {
    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
}

struct DiagnosticsView: View {
    @EnvironmentObject private var log: DiagnosticsLog

    enum Source: Hashable { case app, all }

    @State private var source: Source = .all
    /// The shared file's lines, newest first; both processes write to it.
    @State private var sharedLines: [String] = []
    /// The whole shared file as last read, for copy and share.
    @State private var sharedText = ""
    @State private var confirmsClear = false

    var body: some View {
        List {
            Section {
                Picker(L("来源", "Source"), selection: $source) {
                    Text(L("全部（含键盘）", "All (with keyboard)")).tag(Source.all)
                    Text(L("仅本次 App", "This app run")).tag(Source.app)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
            }
            switch source {
            case .app:
                ForEach(log.lines) { line in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.date, style: .time).font(.system(size: 11)).foregroundStyle(T4.secondary)
                        Text(line.text).font(.system(size: 14))
                    }
                }
            case .all:
                ForEach(Array(sharedLines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(line.contains("⚠️") ? T4.amber : T4.ink)
                        .textSelection(.enabled)
                }
            }
        }
        .navigationTitle(L("诊断记录", "Diagnostics"))
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Button(L("复制", "Copy"), systemImage: "doc.on.doc") {
                        reload()
                        UIPasteboard.general.string = source == .app ? log.exportText : sharedText
                    }
                    ShareLink(item: source == .app ? log.exportText : sharedText) {
                        Label(L("分享", "Share"), systemImage: "square.and.arrow.up")
                    }
                    Button(L("刷新", "Refresh"), systemImage: "arrow.clockwise") { reload() }
                    Button(L("清空键盘与 App 记录", "Clear keyboard and app log"), systemImage: "trash", role: .destructive) {
                        confirmsClear = true
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .confirmationDialog(L("清空诊断记录？", "Clear the diagnostics log?"), isPresented: $confirmsClear, titleVisibility: .visible) {
            Button(L("清空", "Clear"), role: .destructive) {
                SharedLog.clear()
                reload()
            }
        }
        .refreshable { reload() }
        .onAppear { reload() }
        .overlay {
            if (source == .app ? log.lines.isEmpty : sharedLines.isEmpty) {
                Text(L("还没有记录", "Nothing logged yet")).foregroundStyle(T4.secondary)
            }
        }
    }

    private func reload() {
        // The last 1,500 lines are plenty to read on a phone; copy and share
        // carry the whole file.
        sharedText = SharedLog.readAll()
        sharedLines = sharedText
            .split(separator: "\n", omittingEmptySubsequences: true)
            .suffix(1_500)
            .reversed()
            .map(String.init)
    }
}
