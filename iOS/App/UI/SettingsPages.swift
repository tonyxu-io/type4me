import SwiftUI

/// The look every page under Settings shares.
extension View {
    func settingsPage(_ title: String) -> some View {
        scrollContentBackground(.hidden)
            .background(DottedCanvas(base: T4.formBackground))
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// A switch with what it does under its name.
struct DetailToggle: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool

    init(_ title: String, detail: String, isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        _isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                StatusText(detail)
            }
        }
        .accessibilityLabel(title)
        .accessibilityHint(detail)
    }
}

struct StatusText: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .scaledFont(13)
            .foregroundStyle(T4.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Settings › Dictation: what a tap on the mic does with the words.
struct DictationSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var modes = ModeStore.shared
    @State private var cleanup = SharedSettings.dictationCleanup
    @State private var timeout = AppSettings.sessionTimeoutMinutes
    @State private var keyboardRecording = SharedSettings.keyboardRecording
    @State private var cjkSpacing = TextOutputSettings.cjkSpacing
    @State private var trailingPunctuation = TextOutputSettings.trailingPunctuation
    @State private var cornerQuotes = TextOutputSettings.cornerQuotes

    /// A mode deleted since is Smart Cleanup.
    private var selection: Binding<DictationCleanup> {
        Binding { DictationCleanup.choices.contains(cleanup) ? cleanup : .smart } set: { new in
            cleanup = new
            SharedSettings.dictationCleanup = new
        }
    }

    var body: some View {
        Form {
            Section {
                Picker(L("听写整理", "Dictation Cleanup"), selection: selection) {
                    ForEach(DictationCleanup.choices, id: \.self) { choice in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(choice.title)
                            StatusText(choice.mode.summary)
                                .lineLimit(2)
                        }
                        .tag(choice)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                // Also without any: the first one is made there.
                NavigationLink(L("管理自定义整理", "Manage Custom Cleanups"), value: SettingsRoute.modes)
            } header: {
                Text(L("听写整理", "Dictation Cleanup")).foregroundStyle(T4.secondary)
            } footer: {
                Text(selection.wrappedValue.mode.usesLLM && !SharedSettings.llmConfigured
                    ? (DictationText.tidiesLocally(selection.wrappedValue.mode)
                        ? L("没有处理模型，目前只在本机做基础整理：补标点，去掉“呃”，按“三点，哦不，四点”这样的口头更正改好。", "There's no text model, so for now only basic cleanup is done on this iPhone: punctuation, no \"um\", and spoken corrections like \"at 3, no wait, 4\".")
                        : L("没有处理模型，目前原样输出。", "There's no text model, so what you say goes in as spoken for now."))
                    : L("轻点麦克风听写，按这里的设置整理。纠错、翻译、改写和回复在键盘顶栏。", "Tap the mic to dictate, cleaned up as chosen here. Correct, Translate, Rewrite and Reply are in the keyboard's top bar."))
                    .foregroundStyle(T4.secondary)
            }

            Section {
                Picker(L("盘古之白", "Pangu Spacing"), selection: $cjkSpacing) {
                    ForEach(CJKSpacingMode.allCases, id: \.self) { Text(TextOutputSettings.name($0)).tag($0) }
                }
                Picker(L("去句末标点", "Strip Trailing Punctuation"), selection: $trailingPunctuation) {
                    ForEach([TrailingPunctuationMode.off, .period, .all], id: \.self) { Text(TextOutputSettings.name($0)).tag($0) }
                }
                Toggle(L("用『』代替‘’", "Use 『』 for ‘’"), isOn: $cornerQuotes)
            } header: {
                Text(L("文本输出", "Text Output")).foregroundStyle(T4.secondary)
            } footer: {
                Text(L("盘古之白会在中文和英文、数字之间加空格。", "Pangu spacing puts a space between Chinese and Latin letters or digits."))
                    .foregroundStyle(T4.secondary)
            }

            Section {
                Picker(L("闲置多久后结束", "End After Idle"), selection: $timeout) {
                    Text(L("15 分钟", "15 min")).tag(15)
                    Text(L("1 小时", "1 hour")).tag(60)
                    Text(L("4 小时", "4 hours")).tag(240)
                    Text(L("一直待命", "Always On")).tag(0)
                }
            } header: {
                Text(L("麦克风待命", "Microphone Standby")).foregroundStyle(T4.secondary)
            }

            Section {
                Toggle(L("键盘内录音", "Record in Keyboard"), isOn: $keyboardRecording)
                    .onChange(of: keyboardRecording) { _, on in
                        // Already so when another iPhone changed it.
                        if on != SharedSettings.keyboardRecording { model.setKeyboardRecording(on) }
                    }
            } header: {
                Text(L("实验功能", "Experimental")).foregroundStyle(T4.secondary)
            } footer: {
                Text(L(
                    "直接在键盘里听写，不用跳转，也不用开启语音会话。录音时会暂停其他 App 的视频和声音。",
                    "Dictate right in the keyboard, with no app switching or voice session. Recording pauses video and audio in other apps."
                ))
                .foregroundStyle(T4.secondary)
            }
        }
        .settingsPage(L("听写", "Dictation"))
        .onAppear { cleanup = SharedSettings.dictationCleanup }
        .onReceive(NotificationCenter.default.publisher(for: CloudSync.didChange)) { _ in
            cleanup = SharedSettings.dictationCleanup
            cjkSpacing = TextOutputSettings.cjkSpacing
            trailingPunctuation = TextOutputSettings.trailingPunctuation
            cornerQuotes = TextOutputSettings.cornerQuotes
            timeout = AppSettings.sessionTimeoutMinutes
            keyboardRecording = SharedSettings.keyboardRecording
        }
        .onChange(of: timeout) { _, value in AppSettings.sessionTimeoutMinutes = value }
        .onChange(of: cjkSpacing) { _, value in TextOutputSettings.cjkSpacing = value; KeyboardSetupMirror.refresh() }
        .onChange(of: trailingPunctuation) { _, value in TextOutputSettings.trailingPunctuation = value; KeyboardSetupMirror.refresh() }
        .onChange(of: cornerQuotes) { _, value in TextOutputSettings.cornerQuotes = value; KeyboardSetupMirror.refresh() }
    }
}

/// The text model the user set up, as it is named when asking for consent.
private var textModelService: String {
    ConfigStore.llm.map { ProviderNames.llm($0.provider) } ?? L("处理模型", "the text model")
}

/// Settings › AI Assist: correcting, rewriting, replies and commands. Only
/// proofreading sends anything without being told to.
struct AssistSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var isOn = AIConsent.wantsAssist
    /// On, but not for everything it could do by now.
    @State private var hasNews = AIConsent.assistNoticeChanged
    @State private var asks = false
    @State private var target = SharedSettings.translationTarget
    @State private var proofreading = SharedSettings.keyboardProofreading
    @State private var keyboardClipboard = SharedSettings.keyboardClipboard

    private var service: String { textModelService }

    var body: some View {
        Form {
            Section {
                DetailToggle(
                    L("AI 辅助", "AI Assist"),
                    detail: ConfigStore.llm == nil
                        ? L("先配置处理模型才能使用", "Set up a text model first")
                        : L("在键盘上纠错、翻译、改写、拟回复，按住麦克风说命令。只在你点了或说了时才发送；把「智能纠错」设为自动检查后，还会发送刚写完的句子", "Correct, translate, rewrite and draft replies on the keyboard, and hold the mic to speak a command. Text is sent only when you ask, unless you set Smart Proofreading to check automatically: then each sentence you finish is sent too"),
                    isOn: Binding { isOn } set: { on in
                        if on { asks = true } else { set(false) }
                    }
                )
                .disabled(ConfigStore.llm == nil && !isOn)
                if ConfigStore.llm == nil {
                    NavigationLink(L("配置处理模型", "Set Up a Text Model"), value: SettingsRoute.llm)
                } else if hasNews {
                    StatusText(L("AI 辅助照常工作。它现在还能做更多，会多发送一些内容，你同意之前这部分不发送", "AI Assist keeps working. It can now do more, which sends more; that part stays off until you agree"))
                    Button(L("查看并同意", "Review and Agree")) { asks = true }
                }
            }

            Section {
                Picker(L("智能纠错", "Smart Proofreading"), selection: $proofreading) {
                    ForEach(ProofreadingMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .onChange(of: proofreading) { _, mode in SharedSettings.keyboardProofreading = mode }
            } footer: {
                Text(proofreading.explanation(isAgreed: isOn && !hasNews))
                    .foregroundStyle(T4.secondary)
            }

            Section {
                Picker(L("翻译成", "Translate To"), selection: $target) {
                    ForEach(TranslationLanguage.allCases) { Text($0.displayName).tag($0) }
                }
                .onChange(of: target) { _, language in SharedSettings.translationTarget = language }
            }

            Section {
                Toggle(L("键盘快捷粘贴", "Keyboard Quick Paste"), isOn: $keyboardClipboard)
                    .onChange(of: keyboardClipboard) { _, on in SharedSettings.keyboardClipboard = on }
                if keyboardClipboard {
                    Button(L("前往系统设置", "Open iOS Settings")) { openSystemSettings() }
                }
            } footer: {
                // iOS asks before every read until the user allows pasting
                // from other apps, a switch only Settings has.
                Text(keyboardClipboard
                    ? L("复制的文字会出现在键盘顶部，点一下就能粘贴。如果每次都弹出「允许粘贴」，请到系统设置里把「从其他 App 粘贴」改为「允许」。", "Copied text appears at the top of the keyboard. Tap it to paste. If iOS asks to allow pasting every time, set Paste from Other Apps to Allow in Settings.")
                    : L("复制的文字会出现在键盘顶部，点一下就能粘贴。关着时，「回复」也会在复制后出现，点了才读取剪贴板。", "Copied text appears at the top of the keyboard. Tap it to paste. With this off, Reply still appears after you copy, and reads the clipboard only when tapped."))
                    .foregroundStyle(T4.secondary)
            }
        }
        .settingsPage(L("AI 辅助", "AI Assist"))
        .onChange(of: model.configVersion) { _, _ in
            asks = false
            read()
        }
        .onChange(of: scenePhase) { _, phase in if phase == .active { Task { read() } } }
        .onAppear(perform: read)
        .onReceive(NotificationCenter.default.publisher(for: CloudSync.didChange)) { _ in
            target = SharedSettings.translationTarget
            proofreading = SharedSettings.keyboardProofreading
            keyboardClipboard = SharedSettings.keyboardClipboard
        }
        .alert(L("打开 AI 辅助？", "Turn on AI Assist?"), isPresented: $asks) {
            Button(L("暂不", "Not Now"), role: .cancel) {}
            Button(L("同意", "Agree")) { set(true) }
        } message: {
            Text(L(
                "内容由 \(service) 按自己的隐私政策处理。除了下面的“智能纠错”，只在你点翻译、改写、回复，或按住麦克风说命令时发送。\n\n“智能纠错”默认为“仅手动”，不会自动发送；手动检查时，最多发送光标前 1000 个字和它前面的 100 个字。你把它改成“智能辅助”或“积极”后，在你停顿、打完标点或说完一段话后，会在后台自动发送刚写完的句子（通常不超过 300 个字；刚说完的话最多 1000 个字）和它前面最多 100 个字，用来找错字。只查普通文字输入框，改动前先给你看，明显的英文拼写错误会直接改正，可以撤销。\n\n点“改写”里的更礼貌、更简短或翻译时，会发送选中的文字，没有选中时发送光标前的文字，最多 1000 个字。选中文字后点“纠错”时，只发送选中的文字，同样最多 1000 个字。结果先给你预览，点“替换”才会改动输入框。\n\n点“回复”时，会读取剪贴板，发送你复制的那条消息（最多 2000 个字）、光标前最多 300 个字，以及最近用这个键盘打过的最多 5 句话和常用词（智能排序打开时），用来按你的语气拟回复。如果复制的是聊天截图，先在本机识别里面的文字，再把缩小后的整张截图发出去，包括里面的群名、名字、头像和所有消息；处理模型看不了图片时，会再发送识别出的文字（最多 2000 个字）。对方写的内容也会因此发给 \(service)。点了草稿才会插入，不会自动发送。\n\n长按麦克风说命令时，会发送识别出的命令、选中的文字（最多 2000 个字）和光标前的文字（最多 1000 个字）；命令里说到回复或复制的内容时，还会读取剪贴板，发送你复制的文字（最多 2000 个字）。结果先给你预览，点一下才会插入，不会自动发送。\n\n以后换服务商、模型或地址，这份同意继续有效，内容会发给新的那个。会消耗少量用量。密码、验证码、银行卡输入框不发送。",
                "\(service) handles what it receives under its own privacy policy. Apart from Smart Proofreading, text is sent only when you tap Translate, Rewrite or Reply, or hold the mic and speak a command.\n\nSmart Proofreading starts on Manual, which sends nothing automatically; a check you start sends up to 1,000 characters before the cursor and 100 before those. If you set it to Assist or Active, the sentence you just wrote is sent automatically, in the background, after you pause, type a mark or finish dictating, to look for mistakes: usually up to 300 characters, or up to 1,000 of what you dictated, with up to 100 characters before it. Only ordinary text fields are checked. You see changes first, except plain English misspellings, which are fixed right away and can be undone.\n\nWhen you tap Politer, Shorter or Translate under Rewrite, it sends the text you selected or, with none selected, the text before the cursor, up to 1,000 characters. With text selected, Correct sends only that, also up to 1,000 characters. You see the result first; the field changes only when you tap Replace.\n\nWhen you tap Reply, it reads the clipboard and sends the message you copied (up to 2,000 characters), up to 300 characters before the cursor, and up to 5 sentences you recently typed with this keyboard and phrases you often use (with Smart Ranking on), to draft replies in your voice. If you copied a screenshot of a chat, its text is first read on this iPhone, then the whole screenshot is sent in a smaller size, with the chat's title, names, pictures and every message in it. If the text model can't view pictures, the text read in it is sent as well (up to 2,000 characters). This means \(service) also receives what the other person wrote. A draft goes in only when you tap it, and is never sent for you.\n\nWhen you hold the mic and speak a command, it sends the command as recognized, the text you selected (up to 2,000 characters) and the text before the cursor (up to 1,000). If the command is about replying or about what you copied, it also reads the clipboard and sends the copied text (up to 2,000 characters). You see the result first; it goes in only when you tap it, and is never sent for you.\n\nIf you change to another provider, model or address later, this stays on and the new one receives it. This uses a little of your quota. Nothing is sent from password, one-time-code or card fields."
            ))
        }
    }

    private func set(_ on: Bool) {
        AIConsent.setAssists(on)
        read()
        KeyboardSetupMirror.refresh()
    }

    private func read() {
        isOn = AIConsent.wantsAssist
        hasNews = AIConsent.assistNoticeChanged
    }
}

private extension ProofreadingMode {
    var title: String {
        switch self {
        case .manual: return L("仅手动", "Manual")
        case .assist: return L("智能辅助", "Assist")
        case .aggressive: return L("积极", "Active")
        }
    }

    func explanation(isAgreed: Bool) -> String {
        let text: String
        switch self {
        case .manual: return L("只在你点键盘上的「纠错」时检查。", "Checks only when you tap Correct on the keyboard.")
        case .assist: text = L("停顿或写完一句后在后台检查。明显的英文拼写错误直接改正，可以撤销；中文只给建议；数字、金额、人名和地址要你确认。", "Checks in the background once you pause or finish a sentence. Plain English misspellings are fixed and can be undone. Chinese is only suggested. Numbers, amounts, names and addresses need your OK.")
        case .aggressive: text = L("除了智能辅助的检查，还会建议更通顺的写法；某类改动你采纳得够多后，会自动改正。数字、金额、人名和地址仍要你确认。", "Does what Assist does, and also suggests better wording. Kinds of fixes you keep accepting are then made automatically. Numbers, amounts, names and addresses still need your OK.")
        }
        return isAgreed ? text : text + L("同意上面的 AI 辅助之前，只在本机检查英文拼写，不发送文字。", " Until you agree to AI Assist above, only English spelling is checked, on this iPhone, and nothing is sent.")
    }
}

/// Settings › Typing. Everything but the switch and the keys' feel is there
/// only with typing on.
struct TypingSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var keyboardTyping = SharedSettings.keyboardTyping ?? false
    @State private var wantsRanking = AIConsent.wantsRanking
    @State private var ranksCandidates = AIConsent.ranksCandidates
    @State private var rankingHasNews = AIConsent.typingNoticeChanged
    @State private var asksToRank = false
    @State private var remembersText = SharedSettings.keyboardRemembersText
    @State private var keepsHistory = SharedSettings.keyboardKeepsHistory
    @State private var suggestsPhrases = SharedSettings.keyboardSuggestions
    @State private var rankingStatus: [String] = []
    @State private var suggestionsStatus: [String] = []
    @State private var keyHaptics = SharedSettings.keyHaptics
    @State private var keySounds = SharedSettings.keySounds
    @State private var clearFailed = false

    private var service: String { textModelService }

    var body: some View {
        Form {
            Section {
                DetailToggle(L("键盘输入", "Keyboard Typing"), detail: L("在键盘上直接打字，支持中英切换和表情", "Type on the keyboard, with Chinese/English switching and emoji"), isOn: $keyboardTyping)
                    .onChange(of: keyboardTyping) { _, on in
                        SharedSettings.keyboardTyping = on
                        KeyboardSetupMirror.refresh()
                    }
                Toggle(L("按键震动", "Key Haptics"), isOn: $keyHaptics)
                    .onChange(of: keyHaptics) { _, on in SharedSettings.keyHaptics = on }
                Toggle(L("按键音", "Key Sounds"), isOn: $keySounds)
                    .onChange(of: keySounds) { _, on in SharedSettings.keySounds = on }
                if keyboardTyping {
                    DetailToggle(L("推荐词", "Suggested Phrases"), detail: suggestionsDetail, isOn: $suggestsPhrases)
                        .onChange(of: suggestsPhrases) { _, on in
                            SharedSettings.keyboardSuggestions = on
                            TypingAssistanceStatus.clear(.suggestions)
                            readStatus()
                        }
                    if suggestsPhrases { statusRow(suggestionsStatus) }
                    DetailToggle(L("记入历史", "Keep in History"), detail: L("用这个键盘打的字也显示在首页的历史里，可以查找和改正，键盘会从改正中学习。最多 300 条、30 天，首页的统计另外只记每天的字数和次数，会一直累计。存在这台 iPhone 上，打开 iCloud 同步时加密同步到你的其他 iPhone，不发给别人。需要完全访问，关掉后打字的记录、统计和输入诊断都会删除，也不再记录", "What you type with this keyboard also shows in the history on Home, to look up and fix; the keyboard learns from fixes. Up to 300 entries, for 30 days; the totals on Home go on counting, and hold only characters and times per day. Kept on this iPhone and, with iCloud Sync on, sealed on your others; nobody else gets it. Needs Full Access; turning this off deletes the typed text, its totals and the typing reports, and stops recording them. It also turns off on iPhones it syncs with"), isOn: $keepsHistory)
                        .onChange(of: keepsHistory) { _, on in
                            // Another iPhone changed it, and sync has done the rest.
                            guard on != SharedSettings.keyboardKeepsHistory else { return }
                            if !on { SharedSettings.keyboardKeepsHistory = false }
                            // Before turning it on too: what couldn't be
                            // deleted when it was turned off must not return.
                            do {
                                try TypingHistoryStore.shared.clear()
                                if on { SharedSettings.keyboardKeepsHistory = true }
                            } catch {
                                clearFailed = true
                                keepsHistory = false
                            }
                        }
                }
            }

            if keyboardTyping {
                Section {
                    DetailToggle(L("智能排序", "Smart Ranking"), detail: rankingDetail, isOn: ranking)
                        .disabled(ConfigStore.llm == nil && !wantsRanking)
                    if ranksCandidates {
                        statusRow(rankingStatus)
                        if rankingHasNews {
                            statusRow([L("智能排序照常工作。它现在还能做更多，会多发送一些内容，你同意之前这部分不发送", "Smart Ranking keeps working. It can now do more, which sends more; that part stays off until you agree")])
                            Button(L("查看并同意", "Review and Agree")) { asksToRank = true }
                        }
                        DetailToggle(L("参考打过的内容", "Use Recent Typing"), detail: L("记住最近用这个键盘打的句子，不分 App，随请求发给处理模型作参考，也用来推荐整句。最多 200 句、30 天，关掉即删除", "Remembers sentences you recently typed with this keyboard, in any app, sends a few along for the text model to go by, and suggests them again. Up to 200, for 30 days; turning this off deletes them"), isOn: $remembersText)
                            .onChange(of: remembersText) { _, on in
                                guard on != SharedSettings.keyboardRemembersText else { return }
                                if !on { SharedSettings.keyboardRemembersText = false }
                                // Before turning it on too, as above.
                                do {
                                    try SharedContainer.clearTypedText()
                                    if on { SharedSettings.keyboardRemembersText = true }
                                } catch {
                                    clearFailed = true
                                    remembersText = false
                                }
                            }
                    }
                }

                Section {
                    NavigationLink(L("高级", "Advanced"), value: SettingsRoute.typingAdvanced)
                }
            }
        }
        .settingsPage(L("打字", "Typing"))
        .onChange(of: model.configVersion) { _, _ in
            asksToRank = false
            readRanking()
            readStatus()
        }
        .onAppear { readRanking(); readStatus() }
        .onReceive(NotificationCenter.default.publisher(for: CloudSync.didChange)) { _ in
            keyboardTyping = SharedSettings.keyboardTyping ?? false
            keyHaptics = SharedSettings.keyHaptics
            keySounds = SharedSettings.keySounds
            remembersText = SharedSettings.keyboardRemembersText
            keepsHistory = SharedSettings.keyboardKeepsHistory
            suggestsPhrases = SharedSettings.keyboardSuggestions
        }
        .onChange(of: scenePhase) { _, phase in
            // After the app has brought the keyboard's setup up to date.
            if phase == .active { Task { readRanking(); readStatus() } }
        }
        .alert(L("把输入内容发给 \(service)？", "Send what you type to \(service)?"), isPresented: $asksToRank) {
            Button(L("暂不", "Not Now"), role: .cancel) {}
            Button(L("同意", "Agree")) { setRanking(true) }
        } message: {
            Text(L(
                "打中文时，键盘会边打边把正在输入的拼音、这次输入中已经选好的字、最多 10 个候选词和光标前的文字（连同选好的字最多 40 个）发给你配置的 \(service)，由它改正整句、调整候选顺序，并按自己的隐私政策处理。打英文时发送正在打的词和光标前最多 40 个字，用来改正拼写；App 标明用途或关掉自动更正的输入框除外。如果打开了推荐词，键盘弹出时和每次输入后，也会发送光标前最多 40 个字，用来推荐接下来的内容。\n\n为了贴合你的习惯，还会附上键盘记住的内容：最近用这个键盘打过的最多 5 句话，不分在哪个 App 里打的，合计最多 120 个字（可以关掉“参考打过的内容”）；最多 8 个常用词（打开推荐词时）和 8 条选词记录，即拼音和选中的词（打开记住选词时）。关掉“读取输入框上下文”后不附上。\n\n以后换服务商、模型或地址，这份同意继续有效，内容会发给新的那个。会消耗少量用量。密码、验证码、银行卡输入框不发送。",
                "As you type Chinese, the keyboard sends the pinyin, characters already picked for what you're typing, up to 10 candidates and the text before the cursor (up to 40 characters, picked ones included) to \(service), the service you set up, which corrects the sentence, reorders the candidates and handles them under its own privacy policy. As you type English, it sends the word you're typing and up to 40 characters before the cursor to correct the spelling, except in fields an app labels or turns autocorrection off for. With Suggested Phrases on, up to 40 characters before the cursor are also sent when the keyboard opens and after each thing you enter, to suggest what comes next.\n\nTo fit how you write, what the keyboard has learned goes along: up to 5 sentences you recently typed with it in any app, 120 characters in all (turn this off with Use Recent Typing); up to 8 phrases you often use (with Suggested Phrases on) and 8 picks, meaning the pinyin and the word you chose (with Learn My Picks on). With Read Field Context off, it stays here.\n\nIf you change to another provider, model or address later, this stays on and the new one receives it. This uses a little of your quota. Nothing is sent from password, one-time-code or card fields."
            ))
        }
        .alert(L("打字记录没有清空", "Typing history wasn't cleared"), isPresented: $clearFailed) {
            Button(L("好", "OK"), role: .cancel) {}
        } message: {
            Text(L("请稍后再试一次。", "Try again in a moment."))
        }
    }

    /// Turned on only by agreeing, and off only by the user.
    private var ranking: Binding<Bool> {
        Binding { wantsRanking } set: { on in
            if on { asksToRank = true } else { setRanking(false) }
        }
    }

    private func setRanking(_ on: Bool) {
        AIConsent.setRanksCandidates(on)
        readRanking()
        KeyboardSetupMirror.refresh()
        readStatus()
    }

    private func readRanking() {
        wantsRanking = AIConsent.wantsRanking
        ranksCandidates = AIConsent.ranksCandidates
        rankingHasNews = AIConsent.typingNoticeChanged
    }

    /// Why Smart Ranking or Suggested Phrases does nothing: the keyboard
    /// itself stays quiet about it.
    private func statusRow(_ lines: [String]) -> some View {
        StatusText(lines.joined(separator: "\n"))
            .listRowSeparator(.hidden, edges: .top)
    }

    private func readStatus() {
        // Known here without the keyboard ever having been up.
        let isMissing = ranksCandidates && KeyboardSetupStore.agreed.ranking == nil
        rankingStatus = isMissing ? [TypingAssistanceOutcome.noSetup.summary] : statusLines(.ranking)
        suggestionsStatus = statusLines(.suggestions)
    }

    private func statusLines(_ feature: TypingAssistanceStatus.Feature) -> [String] {
        let entries = TypingAssistanceStatus.load(feature).entries
        guard !entries.isEmpty else {
            return [SharedSettings.keyboardLastSeen == nil
                ? L("还没有记录：键盘还没有在打开完全访问后用过", "No result yet: the keyboard hasn't been used with Full Access on")
                : L("还没有记录：用键盘打几个字再回来看。没打开完全访问时也不会有记录", "No result yet: type something with the keyboard, then come back. Nothing is recorded without Full Access")]
        }
        let format = Date.FormatStyle.dateTime.month(.defaultDigits).day().hour().minute().locale(AppLanguage.current.locale)
        return entries.map { "\($0.date.formatted(format)) · \($0.outcome.summary)" }
    }

    private var rankingDetail: String {
        ConfigStore.llm == nil
            ? L("先配置处理模型才能使用", "Set up a text model first")
            : L("打字时，让处理模型改正整句，并按上下文调整候选顺序，中英文都可以。会边打边发送；英文词打完才上屏", "As you type Chinese or English, the text model offers corrections and reorders candidates to fit the context. This sends text as you type. English words go in when finished")
    }

    private var suggestionsDetail: String {
        ranksCandidates
            ? L("打字前先推荐可以直接发送的整句，再推荐常用的词，处理模型也会按光标前的文字推荐", "Offers whole sentences to send, then words you often use, before you type, plus ones the text model picks to fit the text before the cursor")
            : L("打字前先推荐可以直接发送的整句，再推荐常用的词。打开智能排序后，处理模型也会参与推荐", "Offers whole sentences to send, then words you often use, before you type. With Smart Ranking on, the text model suggests some too")
    }
}

/// Settings › Typing › Advanced: on by default, and rarely in need of a change.
struct AdvancedTypingSettingsView: View {
    @State private var correctsKeys = SharedSettings.keyboardCorrectsKeys ?? true
    @State private var learnsPicks = SharedSettings.keyboardLearnsPicks
    @State private var ranksHere = SharedSettings.keyboardRanksHere
    @State private var learnsCorrections = SharedSettings.keyboardLearnsCorrections
    @State private var fuzzyCount = SharedSettings.keyboardFuzzyPairs?.count ?? 0

    var body: some View {
        Form {
            Section {
                DetailToggle(L("邻键纠错", "Nearby Key Correction"), detail: L("按到旁边的键、打反、漏打或多打字母，或拼错英文单词时，也给出你可能想打的词", "Finds the word you meant when you hit the key next to it, swap, miss or add a letter, or misspell an English word"), isOn: $correctsKeys)
                    .onChange(of: correctsKeys) { _, on in SharedSettings.keyboardCorrectsKeys = on }
                NavigationLink(value: SettingsRoute.fuzzyPinyin) {
                    ValueRow(L("模糊音", "Fuzzy Pinyin"), value: fuzzyCount == 0 ? L("关", "Off") : L("\(fuzzyCount) 组", fuzzyCount == 1 ? "1 pair" : "\(fuzzyCount) pairs"))
                }
                DetailToggle(L("本机排序", "On-Device Ranking"), detail: L("用键盘自带的小模型，按上文把更合适的词排到最前，内容不离开这台 iPhone。打开智能排序后，短词由它决定，长句、混合输入和人名等才问处理模型", "A small model inside the keyboard puts the word that fits the context first. Nothing leaves this iPhone. With Smart Ranking on, it decides short words, and the text model is only asked about long or mixed input and names"), isOn: $ranksHere)
                    .onChange(of: ranksHere) { _, on in SharedSettings.keyboardRanksHere = on }
            }
            Section {
                DetailToggle(L("记住选词", "Learn My Picks"), detail: L("选过的词，下次打同样的拼音或简拼时排在最前；打开智能排序后由处理模型结合上文决定。记在这台 iPhone 上，打开 iCloud 同步时也同步到你的其他 iPhone。需要完全访问", "What you pick comes first the next time you type the same pinyin or its initials; with Smart Ranking on, the text model decides from the context. Kept on this iPhone and, with iCloud Sync on, your others; needs Full Access"), isOn: $learnsPicks)
                    .onChange(of: learnsPicks) { _, on in SharedSettings.keyboardLearnsPicks = on }
                NavigationLink(value: SettingsRoute.corrections) {
                    ValueRow(L("记住改正", "Learn My Corrections"), value: learnsCorrections ? L("开", "On") : L("关", "Off"))
                }
                NavigationLink(L("屏蔽的词", "Blocked Words"), value: SettingsRoute.blockedWords)
            }
        }
        .settingsPage(L("高级", "Advanced"))
        .onAppear {
            learnsCorrections = SharedSettings.keyboardLearnsCorrections
            fuzzyCount = SharedSettings.keyboardFuzzyPairs?.count ?? 0
        }
        .onReceive(NotificationCenter.default.publisher(for: CloudSync.didChange)) { _ in
            correctsKeys = SharedSettings.keyboardCorrectsKeys ?? true
            learnsPicks = SharedSettings.keyboardLearnsPicks
            ranksHere = SharedSettings.keyboardRanksHere
            learnsCorrections = SharedSettings.keyboardLearnsCorrections
            fuzzyCount = SharedSettings.keyboardFuzzyPairs?.count ?? 0
        }
    }
}

/// Settings › Vocabulary.
struct VocabularyView: View {
    @ObservedObject private var vocabulary = VocabularyStore.shared
    @State private var contextFile = ContextSync.shared.snapshot

    var body: some View {
        Form {
            Section {
                NavigationLink(value: SettingsRoute.hotwords) {
                    ValueRow(L("热词", "Hotwords"), value: L("\(vocabulary.hotwords.count) 个", "\(vocabulary.hotwords.count)"))
                }
                NavigationLink(value: SettingsRoute.snippets) {
                    ValueRow(L("片段替换", "Snippets"), value: L("\(vocabulary.snippets.count) 条", "\(vocabulary.snippets.count)"))
                }
            } footer: {
                Text(L(
                    "热词帮识别服务认准专有名词，片段替换把说出的触发词换成固定内容。",
                    "Hotwords help the speech service get names and terms right; snippets swap a spoken trigger for fixed text."
                ))
                .foregroundStyle(T4.secondary)
            }

            Section {
                NavigationLink(value: SettingsRoute.contextFile) {
                    ValueRow(L("背景文件", "Context File"), value: contextFile?.summary ?? L("关", "Off"))
                }
            } footer: {
                Text(L(
                    "从你放在 Muse 或其他地方的文件里自动更新热词和个人背景。",
                    "Keeps hotwords and personal background up to date from a file you host on Muse or elsewhere."
                ))
                .foregroundStyle(T4.secondary)
            }
        }
        .settingsPage(L("词汇", "Vocabulary"))
        .onAppear { contextFile = ContextSync.shared.snapshot }
        // An update that ran while the page is open.
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: DispatchQueue.main)) { _ in
            contextFile = ContextSync.shared.snapshot
        }
    }
}

/// Settings › Privacy & Data.
struct PrivacySettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var session: VoiceSession
    @EnvironmentObject private var history: HistoryStore
    @ObservedObject private var modes = ModeStore.shared
    @State private var intelliSenseContext = SharedSettings.intelliSenseContext
    @State private var confirmClear = false
    @State private var confirmClearHistory = false
    @State private var confirmClearPhrases = false
    @State private var clearPhrasesFailed = false

    private var ranksCandidates: Bool { AIConsent.ranksCandidates }
    private var suggestsPhrases: Bool { SharedSettings.keyboardSuggestions }
    private var hasAgreed: Bool { !AppSettings.aiConsentKeys.isEmpty || !AppSettings.assistConsentKeys.isEmpty || ContextSync.shared.consent != nil }

    var body: some View {
        Form {
            Section {
                Toggle(L("读取输入框上下文", "Read Field Context"), isOn: $intelliSenseContext)
                    .onChange(of: intelliSenseContext) { _, on in SharedSettings.intelliSenseContext = on }
                if hasAgreed {
                    Button(L("撤回第三方 AI 服务授权", "Withdraw Third-Party AI Permission"), role: .destructive) {
                        model.revokeAIConsent()
                    }
                }
            } footer: {
                Text(privacyFooter).foregroundStyle(T4.secondary)
            }

            CloudSyncSection()

            Section {
                NavigationLink(L("导出与导入", "Export & Import"), value: SettingsRoute.preferences)
            } footer: {
                Text(L(
                    "热词、快捷短语、模糊音和键盘学到的习惯，存成一个文件，换 iPhone 或备份时用。导入只会合并。",
                    "Hotwords, quick phrases, fuzzy pinyin and what the keyboard has learned, in one file for a new iPhone or a backup. Importing only merges."
                ))
                .foregroundStyle(T4.secondary)
            }

            Section {
                Button(L("清空历史", "Clear History"), role: .destructive) { confirmClearHistory = true }
                Button(L("清空打字记录", "Clear Typing History"), role: .destructive) { confirmClearPhrases = true }
                Button(L("删除识别、处理配置和模式", "Delete Speech, Text Setup & Modes"), role: .destructive) { confirmClear = true }
                    .disabled(ConfigStore.asr == nil && ConfigStore.llm == nil && modes.isDefault)
            } header: {
                Text(L("清除数据", "Erase Data")).foregroundStyle(T4.secondary)
            }
        }
        .settingsPage(L("隐私与数据", "Privacy & Data"))
        .onReceive(NotificationCenter.default.publisher(for: CloudSync.didChange)) { _ in intelliSenseContext = SharedSettings.intelliSenseContext }
        .alert(L("清空全部历史？", "Clear all history?"), isPresented: $confirmClearHistory) {
            Button(L("取消", "Cancel"), role: .cancel) {}
            Button(L("清空", "Clear"), role: .destructive) {
                history.clear()
                do { try TypingHistoryStore.shared.clear() } catch { clearPhrasesFailed = true }
            }
        } message: {
            Text(L("这台 iPhone 上的所有听写记录和首页里的打字记录、输入诊断都会删除，首页的统计归零，无法恢复。打开了 iCloud 同步的其他 iPhone 也会清空。键盘学到的词会保留。", "Every dictation, the typed text shown on Home and the typing reports will be deleted from this iPhone, and the totals on Home start again from zero. Your other iPhones with iCloud Sync on are cleared too. This can't be undone. What the keyboard has learned stays."))
        }
        .alert(L("清空打字记录？", "Clear typing history?"), isPresented: $confirmClearPhrases) {
            Button(L("取消", "Cancel"), role: .cancel) {}
            Button(L("清空", "Clear"), role: .destructive) { clearPhrases() }
        } message: {
            Text(L("键盘记住的常用词、选词、改正和最近打过的句子，首页历史里打过的内容和打字的统计，以及输入诊断，会从这台 iPhone 上删除，无法恢复。打开了 iCloud 同步的其他 iPhone 也会清空。屏蔽的词会保留。", "The phrases, picks, corrections and recent sentences the keyboard has kept, the typed text and typing totals on Home, and the typing reports will be deleted from this iPhone. This can't be undone. Your other iPhones with iCloud Sync on are cleared too. Blocked words stay blocked."))
        }
        .alert(L("打字记录没有清空", "Typing history wasn't cleared"), isPresented: $clearPhrasesFailed) {
            Button(L("好", "OK"), role: .cancel) {}
        } message: {
            Text(L("请稍后再试一次。", "Try again in a moment."))
        }
        .alert(L("删除识别、处理配置和模式？", "Delete the speech and text setup and modes?"), isPresented: $confirmClear) {
            Button(L("取消", "Cancel"), role: .cancel) {}
            Button(L("删除", "Delete"), role: .destructive) {
                session.endSession(reason: L("删除配置", "setup deleted"))
                ConfigStore.clearAll()
                modes.resetToDefaults()
                // Bring the import card back on Home for the next setup.
                AppSettings.syncedFromMac = false
                model.configVersion += 1
            }
        } message: {
            Text(L(
                "识别服务和处理模型的密钥会从这台 iPhone 上删除；自己建的和从 Mac 同步的模式也会删除，内置模式恢复默认。打开了 iCloud 同步的其他 iPhone 也会删除。之后需要重新填写或从 Mac 同步。\n\n已经同意的第三方 AI 服务授权会保留：之后设置的服务会直接接收同样的数据，不再询问。不想保留，请用本页的「撤回第三方 AI 服务授权」。",
                "The speech service and text model keys will be removed from this iPhone. Modes you made or synced from your Mac are deleted too, and the built-in modes go back to their defaults. The same goes for your other iPhones with iCloud Sync on. You'll need to set things up again or sync from your Mac.\n\nWhat you agreed to send to third-party AI services stays agreed: a service you set up later gets the same data without asking again. To end that, use Withdraw Third-Party AI Permission on this page."
            ))
        }
    }

    private func clearPhrases() {
        do { try SharedContainer.clearTypingHistory() } catch { clearPhrasesFailed = true }
        TypingHistoryStore.shared.reload()
    }

    private var privacyFooter: String {
        var text = L(
            "打开后，光标前后的少量文字（前 300 字、后 100 字）会一起发给处理模型，帮助校正专有词和语气。密码、验证码、银行卡输入框不读取。",
            "When on, a little text around the cursor (300 characters before, 100 after) goes to the text model with your words, to get names and tone right. Password, one-time-code and card fields are never read."
        )
        if ranksCandidates {
            text += L(
                "智能排序也遵循这个开关：关掉后不发送光标前的文字、最近打过的句子、常用词和选词记录，但仍会发送拼音、正在打的英文词、候选词和这次输入中已经选好的字。",
                " Smart Ranking follows this switch too: when off, the text before the cursor, your recent sentences, phrases and picks aren't sent, but the pinyin, the English word being typed, the candidates and characters already picked for the word you're typing still are."
            )
        }
        if AIConsent.assists {
            text += L(
                "AI 辅助也是：关掉后，不会自动检查，纠错、翻译和改写只发送你选中的文字，拟回复只发送你复制的消息或截图，命令只发送你说的话、选中的文字和用到的复制内容。",
                " So does AI Assist: when off, nothing is checked automatically, Correct, Translate and Rewrite send only text you select, Reply only the message or screenshot you copied, and commands only what you say, the text you select and any copied text they need."
            )
        }
        if suggestsPhrases {
            text += L(
                "推荐词会记住你打过的中文词和短句、次数和使用场景，存在这台 iPhone 上，打开 iCloud 同步时也同步到你的其他 iPhone，可以在「清除数据」里清空。密码、验证码、银行卡输入框，以及 App 标明用途的姓名、地址等输入框不记录。",
                " Suggested Phrases remembers the Chinese words and short sentences you type, how often and in what kind of place, on this iPhone and, with iCloud Sync on, your others. You can clear it under Erase Data. Password, one-time-code and card fields are never remembered, nor are fields an app marks as names, addresses and the like."
            )
        }
        if suggestsPhrases, ranksCandidates {
            text += L(
                "智能排序打开时，光标前最多 40 个字和最多 8 个最常用的词会发给处理模型；关掉上面的开关后不发送。",
                " With Smart Ranking on, up to 40 characters before the cursor and your 8 most used phrases at most go to the text model; turn off the switch above and they aren't sent."
            )
        }
        if ContextSync.shared.consent != nil {
            text += L(
                "「背景文件」里的个人背景会附在发给处理模型的每个请求里，可以在「词汇 › 背景文件」里关掉。",
                " The personal background in your Context File goes with every request to the text model. Turn it off in Vocabulary › Context File."
            )
        }
        guard !AppSettings.aiConsentKeys.isEmpty else { return text }
        return text + L(
            "撤回授权会关闭语音会话，下次听写前重新询问；打开了 iCloud 同步的其他 iPhone 也会撤回。",
            " Withdrawing ends the voice session, and you'll be asked again before the next dictation. It also withdraws on your other iPhones with iCloud Sync on."
        )
    }
}

/// What syncs, wherever the user decides about it. The two lines that matter
/// most come first, everything else is in `what`.
enum CloudSyncText {
    static var consequence: String {
        L("包括 API Key、历史记录和 AI 授权；其他 iPhone 不会再问", "Includes API keys, history and AI permissions; other iPhones won't ask again")
    }
    static var staysHere: String {
        L("输入诊断报告留在本机", "Typing reports stay here")
    }

    static var what: String {
        L(
            "在登录同一个 Apple 账号的 iPhone 之间同步：识别服务和处理模型的配置，包括 API Key；背景文件的地址和令牌；听写和打字的历史、最近打过的句子；热词、片段替换、快捷短语和「我的地址」；自定义整理；键盘学到的习惯；各项设置，以及你对第三方 AI 服务的授权和撤回。授权在其他 iPhone 上同样有效，不会再问。\n\n内容在这台 iPhone 上加密后才存进你自己的 iCloud，密钥在你的 iCloud 钥匙串里，开发者看不到。输入诊断不同步。",
            "Keeps these alike on iPhones signed in to your Apple Account: your speech service and text model setup, API keys included; the context file's address and token; dictation and typing history and recent sentences; hotwords, snippets, quick phrases and My Address; custom cleanups; what the keyboard has learned; settings; and what you agreed to send to third-party AI services, or withdrew. That agreement counts on your other iPhones too, without asking again.\n\nEverything is encrypted on this iPhone before it goes to your own iCloud. The key is in your iCloud Keychain, and the developer can't see any of it. Typing reports don't sync."
        )
    }
}

/// Asked once, before the first sync.
struct CloudSyncNotice: View {
    let answer: (_ syncs: Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Image(systemName: "arrow.triangle.2.circlepath.icloud")
                        .scaledFont(34)
                        .foregroundStyle(T4.ink)
                        .accessibilityHidden(true)
                    Text(L("用 iCloud 同步你的 iPhone？", "Sync Your iPhones with iCloud?"))
                        .scaledFont(26, weight: .bold)
                        .foregroundStyle(T4.ink)
                        .accessibilityAddTraits(.isHeader)
                    VStack(alignment: .leading, spacing: 12) {
                        DataPoint(symbol: "iphone.gen3.radiowaves.left.and.right", title: L("其他 iPhone", "Other iPhones"), detail: CloudSyncText.consequence)
                        DataPoint(symbol: "iphone", title: L("本机", "On this iPhone"), detail: CloudSyncText.staysHere)
                        DataDetails(title: L("同步的全部内容", "Everything That Syncs"), text: CloudSyncText.what)
                    }
                    .t4Card(padding: 16)
                    Text(L("可以随时在「设置 › 隐私与数据」里关掉，或删除 iCloud 里的数据。", "Turn it off or delete what is in iCloud anytime in Settings › Privacy & Data."))
                        .font(.subheadline)
                        .foregroundStyle(T4.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 8)
            }
            // Alike on purpose: neither is suggested.
            Button(L("打开同步", "Turn On Sync")) { answer(true) }
                .buttonStyle(SecondaryButtonStyle())
            Button(L("不同步", "Don't Sync")) { answer(false) }
                .buttonStyle(SecondaryButtonStyle())
        }
        .padding(20)
        .background(DottedCanvas())
    }
}

/// iCloud Sync: the switch, how it last went, and deleting what is in iCloud.
private struct CloudSyncSection: View {
    @ObservedObject private var sync = CloudSync.shared
    @State private var confirmsDelete = false
    @State private var confirmsAccount = false
    @State private var isDeleting = false
    @State private var deleteFailed = false

    var body: some View {
        Section {
            Toggle(isOn: Binding { sync.isOn } set: { sync.set($0) }) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("iCloud 同步", "iCloud Sync"))
                    if let status { StatusText(status) }
                }
            }
            .disabled(isDeleting)
            if sync.isOn, sync.status == .otherAccount {
                Button(L("用现在的账号同步", "Sync with This Account")) { confirmsAccount = true }
                    .disabled(isDeleting)
            }
            DataPoint(symbol: "iphone.gen3.radiowaves.left.and.right", title: L("其他 iPhone", "Other iPhones"), detail: CloudSyncText.consequence)
            DataPoint(symbol: "iphone", title: L("本机", "On this iPhone"), detail: CloudSyncText.staysHere)
            DataDetails(title: L("同步的全部内容", "Everything That Syncs"), text: CloudSyncText.what)
        } footer: {
            Text(L(
                "关掉后，这台 iPhone 的同步数据会从 iCloud 删除，已经同步到其他 iPhone 的内容留在那边和它们的同步数据里。",
                "Turning this off takes this iPhone's synced data out of iCloud. What your other iPhones already have stays there and in their synced data."
            ))
            .foregroundStyle(T4.secondary)
        }
        Section {
            Button(role: .destructive) { confirmsDelete = true } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("删除 iCloud 里的同步数据", "Delete Synced Data in iCloud"))
                    Text(L("所有 iPhone 的同步数据都会删除，同步关掉；各台 iPhone 上的内容不变", "For all your iPhones. Sync turns off; nothing on the iPhones themselves changes"))
                        .font(.subheadline)
                        .foregroundStyle(T4.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .disabled(isDeleting)
        }
        .alert(L("删除 iCloud 里的同步数据？", "Delete synced data in iCloud?"), isPresented: $confirmsDelete) {
            Button(L("取消", "Cancel"), role: .cancel) {}
            Button(L("删除", "Delete"), role: .destructive) { delete() }
        } message: {
            Text(L(
                "所有 iPhone 存在 iCloud 里的同步数据和它的密钥都会删除，同步会关掉；其他 iPhone 下次同步时也会关掉。各台 iPhone 上的内容不变。这台 iPhone 没有联网时，要等联网后才会从 iCloud 删除。",
                "What all your iPhones have put in iCloud for syncing is deleted, with its key, and sync turns off. Your other iPhones turn it off when they next sync. Nothing on the iPhones themselves changes. If this iPhone is offline, iCloud deletes it once you're back online."
            ))
        }
        .alert(L("用现在的账号同步？", "Sync with this account?"), isPresented: $confirmsAccount) {
            Button(L("取消", "Cancel"), role: .cancel) {}
            Button(L("同步", "Sync")) { sync.useThisAccount() }
        } message: {
            Text(L(
                "这台 iPhone 换了 iCloud 账号。继续的话，这里的内容，包括 API Key 和历史记录，会和现在这个账号里的合并。之前账号里的同步数据会留在那里。",
                "This iPhone is signed in to a different iCloud account than before. If you go on, what is here, API keys and history included, is merged with what this account has. The synced data in the earlier account stays there."
            ))
        }
        .alert(L("没有全部删除", "Not everything was deleted"), isPresented: $deleteFailed) {
            Button(L("好", "OK"), role: .cancel) {}
        } message: {
            Text(L("iCloud 里可能还有同步数据。请确认已联网、已登录 iCloud 并打开了 iCloud 云盘，再试一次。", "There may still be synced data in iCloud. Check that you're online and signed in to iCloud with iCloud Drive on, then try again."))
        }
    }

    private var status: String? {
        guard sync.isOn else {
            return sync.wasDeletedElsewhere ? L("同步数据在另一台 iPhone 上删除了，所以这里也关掉了", "Turned off because the synced data was deleted on another iPhone") : nil
        }
        switch sync.status {
        case .signedOut: return L("请在系统设置里登录 iCloud 并打开 iCloud 云盘", "Sign in to iCloud and turn on iCloud Drive in iOS Settings")
        case .unavailable: return L("iCloud 暂时用不了，或这个版本没有 iCloud 权限", "iCloud can't be reached, or this build has no access to it")
        case .waiting: return L("正在等 iCloud 下载其他 iPhone 的数据", "Waiting for iCloud to download your other iPhones' data")
        case .needsKey: return L("正在等 iCloud 钥匙串送来同步的密钥。请在系统设置里打开 iCloud 的「密码与钥匙串」", "Waiting for iCloud Keychain to bring the sync key. Turn on Passwords & Keychain for iCloud in iOS Settings")
        case .otherAccount: return L("已暂停：这台 iPhone 换了 iCloud 账号", "Paused: this iPhone is signed in to a different iCloud account")
        case .syncing: return L("正在同步…", "Syncing…")
        case .failed: return L("上次没有同步成功，稍后会再试", "The last sync failed. It will try again later")
        case .idle: break
        }
        if sync.needsUpdate { return L("另一台 iPhone 上的版本更新，请更新这台上的 App", "Another iPhone has a newer version. Update the app on this one") }
        guard let date = sync.lastSync else { return nil }
        let time = date.formatted(.dateTime.month().day().hour().minute().locale(AppLanguage.current.locale))
        return L("上次同步：\(time)", "Last synced \(time)")
    }

    private func delete() {
        isDeleting = true
        Task {
            do { try await sync.deleteEverything() } catch { deleteFailed = true }
            isDeleting = false
        }
    }
}

/// Settings › General & About.
struct AboutSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var language = AppLanguage.override?.rawValue ?? "system"

    var body: some View {
        Form {
            Section {
                Picker(L("语言", "Language"), selection: $language) {
                    Text(L("跟随系统", "System")).tag("system")
                    Text("中文").tag(AppLanguage.zh.rawValue)
                    Text("English").tag(AppLanguage.en.rawValue)
                }
                Button(L("打开系统设置", "Open iOS Settings")) { openSystemSettings() }
            }
            Section {
                Link(L("帮助与反馈", "Help & Feedback"), destination: AppLinks.support)
                Link(L("隐私政策", "Privacy Policy"), destination: AppLinks.privacyPolicy)
                NavigationLink(L("诊断记录", "Diagnostics"), value: SettingsRoute.diagnostics)
                NavigationLink(L("致谢与许可", "Acknowledgements"), value: SettingsRoute.acknowledgements)
                ValueRow(L("版本", "Version"), value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
            }
        }
        .settingsPage(L("通用与关于", "General & About"))
        .onChange(of: language) { _, value in model.setLanguage(AppLanguage(rawValue: value)) }
        .onReceive(NotificationCenter.default.publisher(for: CloudSync.didChange)) { _ in language = AppLanguage.override?.rawValue ?? "system" }
    }
}
