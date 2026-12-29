import SwiftUI
import Type4MeIntelliSenseCore
import Type4MeTransferCore

/// Pages under Settings. Value based, so Home can open one directly.
enum SettingsRoute: Hashable {
    case dictation, assist, typing, typingAdvanced, vocabulary, privacy, about
    case asr, llm, modes, hotwords, contextFile, snippets, quickPhrases, corrections, blockedWords, fuzzyPinyin, preferences, diagnostics, acknowledgements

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
        case .contextFile: ContextFileView()
        case .snippets: SnippetSettingsView()
        case .quickPhrases: QuickPhrasesView()
        case .corrections: CorrectionsView()
        case .blockedWords: BlockedWordsView()
        case .fuzzyPinyin: FuzzyPinyinView()
        case .preferences: PreferencesView()
        case .diagnostics: DiagnosticsView()
        case .acknowledgements: AcknowledgementsView()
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
                    .scaledFont(31, weight: .heavy)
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
                NavigationLink(value: SettingsRoute.privacy) { plainRow("hand.raised", L("隐私与数据", "Privacy & Data")) }
                NavigationLink(value: SettingsRoute.about) { plainRow("gearshape", L("通用与关于", "General & About")) }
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
                    .scaledFont(16, weight: .semibold)
                    .foregroundStyle(T4.ink)
                Text(L("听写、AI 辅助和快捷短语都需要它。打开后用一次 \(Brand.name) 键盘，这条提示就会消失。", "Dictation, AI Assist and Quick Phrases need it. Turn it on and use the \(Brand.name) keyboard once, and this goes away."))
                    .scaledFont(14)
                    .foregroundStyle(T4.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(L("前往设置", "Open Settings")) { openSystemSettings() }
                    .buttonStyle(PrimaryButtonStyle())
            }
            .padding(.vertical, 4)
        }
    }

    /// On without a text model, it can't do anything yet.
    private var assistStatus: String {
        AIConsent.wantsAssist && AIConsent.typingRecipient == .missing ? L("待设置", "Needs setup") : onOff(AIConsent.wantsAssist)
    }

    private var keyboardSection: some View {
        Section {
            NavigationLink(value: SettingsRoute.dictation) {
                ValueRow(L("听写", "Dictation"), value: SharedSettings.dictationCleanup.title, symbol: "mic")
            }
            NavigationLink(value: SettingsRoute.assist) {
                ValueRow(L("AI 辅助", "AI Assist"), value: assistStatus, symbol: "sparkles")
            }
            NavigationLink(value: SettingsRoute.typing) {
                ValueRow(L("打字", "Typing"), value: onOff(SharedSettings.keyboardTyping ?? false), symbol: "keyboard")
            }
            NavigationLink(value: SettingsRoute.quickPhrases) {
                let count = SharedSettings.quickPhrases.count
                ValueRow(L("快捷短语", "Quick Phrases"), value: L("\(count) 条", "\(count)"), symbol: "text.quote")
            }
            NavigationLink(value: SettingsRoute.vocabulary) {
                ValueRow(
                    L("词汇", "Vocabulary"),
                    value: L("热词 \(vocabulary.hotwords.count) · 片段 \(vocabulary.snippets.count)", "\(vocabulary.hotwords.count) hotwords · \(vocabulary.snippets.count) snippets"),
                    symbol: "character.book.closed"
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

    private func plainRow(_ symbol: String, _ title: String) -> some View {
        HStack(spacing: 12) {
            RowSymbol(symbol)
            Text(title).foregroundStyle(T4.ink)
        }
    }

    private func serviceRow(symbol: String, title: String, value: String?, ok: Bool) -> some View {
        HStack(spacing: 12) {
            RowSymbol(symbol)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(T4.ink)
                Text(value ?? L("未配置", "Not set up"))
                    .scaledFont(13)
                    .foregroundStyle(T4.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            // A shape as well as a color.
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle")
                .foregroundStyle(ok ? T4.success : T4.amber)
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
            TypingReportSection()
            Section {
                Picker(L("来源", "Source"), selection: $source) {
                    Text(L("全部（含键盘）", "All (with keyboard)")).tag(Source.all)
                    Text(L("仅本次 App", "This app run")).tag(Source.app)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
            }
            if source == .app ? log.lines.isEmpty : sharedLines.isEmpty {
                Text(L("还没有记录", "Nothing logged yet")).foregroundStyle(T4.secondary)
            }
            switch source {
            case .app:
                ForEach(log.lines) { line in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.date, style: .time).scaledFont(11).foregroundStyle(T4.secondary)
                        Text(line.text).scaledFont(14)
                    }
                }
            case .all:
                ForEach(Array(sharedLines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .scaledFont(12, design: .monospaced)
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

/// How the last inputs went from the keys to the text, one tap away from
/// being pasted somewhere.
private struct TypingReportSection: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppLanguage.storageKey, store: SharedContainer.defaults) private var language = ""
    @State private var traces: [TypingTrace] = []
    @State private var isOn = SharedSettings.keyboardKeepsTraces
    @State private var keepsHistory = SharedSettings.keyboardKeepsHistory
    @State private var isCopied = false
    @State private var confirmsClear = false
    @State private var failed = false

    var body: some View {
        Section {
            if let latest = traces.first {
                Button(isCopied ? L("已复制", "Copied") : L("复制最近一次的报告", "Copy Latest Report"), systemImage: isCopied ? "checkmark" : "doc.on.doc") {
                    UIPasteboard.general.string = latest.checkedReport()
                    isCopied = true
                }
                ShareLink(item: latest.checkedReport()) {
                    Label(L("分享最近一次的报告", "Share Latest Report"), systemImage: "square.and.arrow.up")
                }
                NavigationLink(L("最近 \(traces.count) 次输入", "Last \(traces.count) Inputs")) { TypingReportList(traces: traces) }
                Button(L("清空输入诊断", "Clear Typing Reports"), systemImage: "trash", role: .destructive) { confirmsClear = true }
                    .confirmationDialog(L("清空输入诊断？", "Clear the typing reports?"), isPresented: $confirmsClear, titleVisibility: .visible) {
                        Button(L("清空", "Clear"), role: .destructive) { clear() }
                    } message: {
                        Text(L("只删除诊断报告。历史和键盘学到的内容会保留，可以在「隐私与数据」里清空。", "Only the reports are deleted. Your history and what the keyboard has learned stay; clear those in Privacy & Data."))
                    }
            } else {
                Text(!keepsHistory ? L("「设置 › 打字 › 记入历史」已关闭，不记录输入。", "Keep in History is off in Settings › Typing, so no inputs are recorded.") : L("还没有输入记录。用 \(Brand.name) 键盘在别的 App 里打几个字再回来。", "No inputs yet. Type something in another app with the \(Brand.name) keyboard, then come back."))
                    .foregroundStyle(T4.secondary)
            }
            Toggle(L("记录最近的输入", "Keep Recent Inputs"), isOn: keepsHistory ? $isOn : .constant(false))
                .disabled(!keepsHistory)
                .onChange(of: isOn) { _, on in
                    SharedSettings.keyboardKeepsTraces = on
                    if !on { clear() }
                }
        } header: {
            Text(L("输入诊断", "Typing Reports")).foregroundStyle(T4.secondary)
        } footer: {
            Text(L(
                "报告里有你打的字母、候选、上屏的字和处理模型的原始回复，分享前请看一眼。不含光标前的文字、个人习惯的内容和密钥，但原始回复里可能仍有其中很短的片段，比如人名。密码、验证码、银行卡、姓名地址等输入框不记录。只在这台手机上保留最近 \(TypingTraces.limit) 次、30 天；关闭或清空历史会一起删除。需要打开「记入历史」和完全访问。",
                "A report has the letters you typed, the candidates, what went in and the text model's raw reply, so look it over before sharing. It leaves out the text before the cursor, what your habits say and keys, but short pieces of these, such as a name, may still be in the raw reply. Fields for passwords, codes, cards, names and addresses aren't recorded. The last \(TypingTraces.limit) stay on this iPhone only, for 30 days; turning this off or clearing the history deletes them. Needs Keep in History and Full Access."
            ))
            .foregroundStyle(T4.secondary)
        }
        .onAppear { reload() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { reload() } }
        .alert(L("没能清空，请再试一次", "Couldn't clear them. Try again."), isPresented: $failed) {}
    }

    private func clear() {
        do { try SharedContainer.clearTypingTraces() } catch { failed = true }
        reload()
    }

    private func reload() {
        isCopied = false
        keepsHistory = SharedSettings.keyboardKeepsHistory
        traces = SharedContainer.typingTracesFile.flatMap { try? TypingTraces.read($0) } ?? []
    }
}

private extension TypingTrace {
    func checkedReport(expected: String? = nil) -> String {
        report(expected: expected, isSensitive: IntelliSenseSensitiveTextScanner.containsSensitiveContent)
    }
}

private struct TypingReportList: View {
    let traces: [TypingTrace]

    var body: some View {
        List(traces) { trace in
            NavigationLink {
                TypingReportPage(trace: trace)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(trace.result ?? L("（没有上屏）", "(nothing went in)"))
                    Text(trace.letters).scaledFont(13, design: .monospaced).foregroundStyle(T4.secondary)
                    Text(trace.date, style: .time).scaledFont(11).foregroundStyle(T4.secondary)
                }
                .lineLimit(1)
            }
        }
        .navigationTitle(L("最近的输入", "Recent Inputs"))
    }
}

private struct TypingReportPage: View {
    let trace: TypingTrace
    @State private var expected = ""
    @State private var isCopied = false

    var body: some View {
        let report = trace.checkedReport(expected: expected)
        List {
            Section {
                TextField(L("本来想打的字（可不填）", "What you meant to type (optional)"), text: $expected)
                Button(isCopied ? L("已复制", "Copied") : L("复制报告", "Copy Report"), systemImage: isCopied ? "checkmark" : "doc.on.doc") {
                    UIPasteboard.general.string = report
                    isCopied = true
                }
                ShareLink(item: report) { Label(L("分享报告", "Share Report"), systemImage: "square.and.arrow.up") }
            } footer: {
                Text(L("填了以后，断点会指出它是在哪一步丢掉的。它会写进报告，但不会保存；像密钥的内容不写。", "With it, the breakpoint says at which step it was lost. It goes into the report but isn't saved. Anything that looks like a secret is left out.")).foregroundStyle(T4.secondary)
            }
            Section {
                Text(report).scaledFont(12, design: .monospaced).textSelection(.enabled)
            }
        }
        .onChange(of: expected) { isCopied = false }
        .navigationTitle(L("输入报告", "Typing Report"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
