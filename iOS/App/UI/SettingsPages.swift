import SwiftUI

/// The look every page under Settings shares.
private extension View {
    func settingsPage(_ title: String) -> some View {
        scrollContentBackground(.hidden)
            .background(DottedCanvas(base: T4.formBackground))
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// A switch with what it does under its name.
private struct DetailToggle: View {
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

private struct StatusText: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 13))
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

    private var hasOwn: Bool { modes.modes.contains(where: \.isOwnCleanup) }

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
                if hasOwn {
                    NavigationLink(L("管理自定义整理", "Manage Custom Cleanups"), value: SettingsRoute.modes)
                }
            } header: {
                Text(L("听写整理", "Dictation Cleanup")).foregroundStyle(T4.secondary)
            } footer: {
                Text(selection.wrappedValue.mode.usesLLM && !SharedSettings.llmConfigured
                    ? L("没有处理模型，目前原样输出。", "There's no text model, so what you say goes in as spoken for now.")
                    : L("轻点麦克风听写，按这里的设置整理。翻译、改写和回复在键盘顶栏。", "Tap the mic to dictate, cleaned up as chosen here. Translate, Rewrite and Reply are in the keyboard's top bar."))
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
                    .onChange(of: keyboardRecording) { _, on in model.setKeyboardRecording(on) }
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

/// Settings › AI Assist: what the keyboard asks the text model only when told to.
struct AssistSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var isOn = AIConsent.assists
    /// On, but not for everything it could do by now.
    @State private var hasNews = AIConsent.assistNoticeChanged
    @State private var awaitsConsent = AppSettings.assistAwaitsConsent
    @State private var asks = false
    @State private var target = SharedSettings.translationTarget
    @State private var keyboardClipboard = SharedSettings.keyboardClipboard

    private var service: String { textModelService }

    var body: some View {
        Form {
            Section {
                DetailToggle(
                    L("AI 辅助", "AI Assist"),
                    detail: ConfigStore.llm == nil
                        ? L("先配置处理模型才能使用", "Set up a text model first")
                        : L("在键盘上翻译、改写、拟回复，按住麦克风说命令。只在你点了或说了时才发送", "Translate, rewrite and draft replies on the keyboard, and hold the mic to speak a command. Text is sent only when you ask"),
                    isOn: Binding { isOn } set: { on in
                        if on { asks = true } else { set(false) }
                    }
                )
                .disabled(ConfigStore.llm == nil)
                if ConfigStore.llm == nil {
                    NavigationLink(L("配置处理模型", "Set Up a Text Model"), value: SettingsRoute.llm)
                } else if awaitsConsent, !isOn {
                    StatusText(L("处理模型换了服务商或地址，AI 辅助已停。同意把要处理的内容发给 \(service) 后继续", "AI Assist stopped because the text model has another provider or address. It goes on once you agree to send what it works on to \(service)"))
                    Button(L("查看并同意", "Review and Agree")) { asks = true }
                } else if isOn, hasNews {
                    StatusText(L("AI 辅助照常工作。它现在还能做更多，会多发送一些内容，你同意之前这部分不发送", "AI Assist keeps working. It can now do more, which sends more; that part stays off until you agree"))
                    Button(L("查看并同意", "Review and Agree")) { asks = true }
                }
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
        .alert(L("打开 AI 辅助？", "Turn on AI Assist?"), isPresented: $asks) {
            Button(L("暂不", "Not Now"), role: .cancel) {
                AppSettings.assistAwaitsConsent = false
                read()
            }
            Button(L("同意", "Agree")) { set(true) }
        } message: {
            Text(L(
                "只在你点翻译、改写、回复，或按住麦克风说命令时发送，由 \(service) 按自己的隐私政策处理。平时打字不会因此发送。\n\n点“改写”里的更礼貌、更简短或翻译时，会发送选中的文字，没有选中时发送光标前的文字，最多 1000 个字。结果先给你预览，点“替换”才会改动输入框。\n\n点“回复”时，会读取剪贴板，发送你复制的那条消息（最多 2000 个字）、光标前最多 300 个字，以及最近用这个键盘打过的最多 5 句话和常用词（智能排序打开时），用来按你的语气拟回复。如果复制的是聊天截图，先在本机识别里面的文字，再把缩小后的整张截图发出去，包括里面的群名、名字、头像和所有消息；处理模型看不了图片时，会再发送识别出的文字（最多 2000 个字）。对方写的内容也会因此发给 \(service)。点了草稿才会插入，不会自动发送。\n\n长按麦克风说命令时，会发送识别出的命令、选中的文字（最多 2000 个字）和光标前的文字（最多 1000 个字）；命令里说到回复或复制的内容时，还会读取剪贴板，发送你复制的文字（最多 2000 个字）。结果先给你预览，点一下才会插入，不会自动发送。\n\n会消耗少量用量。密码、验证码、银行卡输入框不发送。",
                "Text is sent only when you tap Translate, Rewrite or Reply, or hold the mic and speak a command, and \(service) handles it under its own privacy policy. Ordinary typing isn't sent by this.\n\nWhen you tap Politer, Shorter or Translate under Rewrite, it sends the text you selected or, with none selected, the text before the cursor, up to 1,000 characters. You see the result first; the field changes only when you tap Replace.\n\nWhen you tap Reply, it reads the clipboard and sends the message you copied (up to 2,000 characters), up to 300 characters before the cursor, and up to 5 sentences you recently typed with this keyboard and phrases you often use (with Smart Ranking on), to draft replies in your voice. If you copied a screenshot of a chat, its text is first read on this iPhone, then the whole screenshot is sent in a smaller size, with the chat's title, names, pictures and every message in it. If the text model can't view pictures, the text read in it is sent as well (up to 2,000 characters). This means \(service) also receives what the other person wrote. A draft goes in only when you tap it, and is never sent for you.\n\nWhen you hold the mic and speak a command, it sends the command as recognized, the text you selected (up to 2,000 characters) and the text before the cursor (up to 1,000). If the command is about replying or about what you copied, it also reads the clipboard and sends the copied text (up to 2,000 characters). You see the result first; it goes in only when you tap it, and is never sent for you.\n\nThis uses a little of your quota. Nothing is sent from password, one-time-code or card fields."
            ))
        }
    }

    private func set(_ on: Bool) {
        AIConsent.setAssists(on)
        read()
        KeyboardSetupMirror.refresh()
    }

    private func read() {
        isOn = AIConsent.assists
        hasNews = AIConsent.assistNoticeChanged
        awaitsConsent = AppSettings.assistAwaitsConsent
    }
}

/// Settings › Typing. Everything but the switch and the keys' feel is there
/// only with typing on.
struct TypingSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var keyboardTyping = SharedSettings.keyboardTyping ?? false
    @State private var ranksCandidates = AIConsent.ranksCandidates
    @State private var rankingHasNews = AIConsent.typingNoticeChanged
    @State private var rankingAwaitsConsent = AppSettings.rankingAwaitsConsent
    @State private var asksToRank = false
    @State private var remembersText = SharedSettings.keyboardRemembersText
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
                }
            }

            if keyboardTyping {
                Section {
                    DetailToggle(L("智能排序", "Smart Ranking"), detail: rankingDetail, isOn: ranking)
                        .disabled(ConfigStore.llm == nil)
                    if rankingAwaitsConsent, !ranksCandidates, ConfigStore.llm != nil {
                        statusRow([L("处理模型换了服务商或地址，智能排序已停。同意把输入内容发给 \(service) 后继续", "Smart Ranking stopped because the text model has another provider or address. It goes on once you agree to send what you type to \(service)")])
                        Button(L("查看并同意", "Review and Agree")) { asksToRank = true }
                    }
                    if ranksCandidates {
                        statusRow(rankingStatus)
                        if rankingHasNews {
                            statusRow([L("智能排序照常工作。它现在还能做更多，会多发送一些内容，你同意之前这部分不发送", "Smart Ranking keeps working. It can now do more, which sends more; that part stays off until you agree")])
                            Button(L("查看并同意", "Review and Agree")) { asksToRank = true }
                        }
                        DetailToggle(L("参考打过的内容", "Use Recent Typing"), detail: L("记住最近用这个键盘打的句子，不分 App，随请求发给处理模型作参考，也用来推荐整句。最多 200 句、30 天，关掉即删除", "Remembers sentences you recently typed with this keyboard, in any app, sends a few along for the text model to go by, and suggests them again. Up to 200, for 30 days; turning this off deletes them"), isOn: $remembersText)
                            .onChange(of: remembersText) { _, on in
                                SharedSettings.keyboardRemembersText = on
                                guard !on else { return }
                                do { try SharedContainer.clearTypedText() } catch { clearFailed = true }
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
        .onChange(of: scenePhase) { _, phase in
            // After the app has brought the keyboard's setup up to date.
            if phase == .active { Task { readRanking(); readStatus() } }
        }
        .alert(L("把输入内容发给 \(service)？", "Send what you type to \(service)?"), isPresented: $asksToRank) {
            Button(L("暂不", "Not Now"), role: .cancel) {
                AppSettings.rankingAwaitsConsent = false
                readRanking()
            }
            Button(L("同意", "Agree")) { setRanking(true) }
        } message: {
            Text(L(
                "打中文时，键盘会边打边把正在输入的拼音、这次输入中已经选好的字、最多 10 个候选词和光标前的文字（连同选好的字最多 40 个）发给你配置的 \(service)，由它改正整句、调整候选顺序，并按自己的隐私政策处理。打英文时发送正在打的词和光标前最多 40 个字，用来改正拼写；App 标明用途或关掉自动更正的输入框除外。如果打开了推荐词，键盘弹出时和每次输入后，也会发送光标前最多 40 个字，用来推荐接下来的内容。\n\n为了贴合你的习惯，还会附上键盘记住的内容：最近用这个键盘打过的最多 5 句话，不分在哪个 App 里打的，合计最多 120 个字（可以关掉“参考打过的内容”）；最多 8 个常用词（打开推荐词时）和 8 条选词记录，即拼音和选中的词（打开记住选词时）。关掉“读取输入框上下文”后不附上。\n\n会消耗少量用量。密码、验证码、银行卡输入框不发送。",
                "As you type Chinese, the keyboard sends the pinyin, characters already picked for what you're typing, up to 10 candidates and the text before the cursor (up to 40 characters, picked ones included) to \(service), the service you set up, which corrects the sentence, reorders the candidates and handles them under its own privacy policy. As you type English, it sends the word you're typing and up to 40 characters before the cursor to correct the spelling, except in fields an app labels or turns autocorrection off for. With Suggested Phrases on, up to 40 characters before the cursor are also sent when the keyboard opens and after each thing you enter, to suggest what comes next.\n\nTo fit how you write, what the keyboard has learned goes along: up to 5 sentences you recently typed with it in any app, 120 characters in all (turn this off with Use Recent Typing); up to 8 phrases you often use (with Suggested Phrases on) and 8 picks, meaning the pinyin and the word you chose (with Learn My Picks on). With Read Field Context off, it stays here.\n\nThis uses a little of your quota. Nothing is sent from password, one-time-code or card fields."
            ))
        }
        .alert(L("打字记录没有清空", "Typing history wasn't cleared"), isPresented: $clearFailed) {
            Button(L("好", "OK"), role: .cancel) {}
        } message: {
            Text(L("请稍后再试一次。", "Try again in a moment."))
        }
    }

    /// On only once the user has agreed to this service.
    private var ranking: Binding<Bool> {
        Binding { ranksCandidates } set: { on in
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
        ranksCandidates = AIConsent.ranksCandidates
        rankingHasNews = AIConsent.typingNoticeChanged
        rankingAwaitsConsent = AppSettings.rankingAwaitsConsent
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
                DetailToggle(L("邻键纠错", "Nearby Key Correction"), detail: L("按到旁边的键、打反、漏打或多打字母时，也给出你可能想打的词", "Finds the word you meant when you hit the key next to it, or swap, miss or add a letter"), isOn: $correctsKeys)
                    .onChange(of: correctsKeys) { _, on in SharedSettings.keyboardCorrectsKeys = on }
                NavigationLink(value: SettingsRoute.fuzzyPinyin) {
                    ValueRow(L("模糊音", "Fuzzy Pinyin"), value: fuzzyCount == 0 ? L("关", "Off") : L("\(fuzzyCount) 组", fuzzyCount == 1 ? "1 pair" : "\(fuzzyCount) pairs"))
                }
                DetailToggle(L("本机排序", "On-Device Ranking"), detail: L("用键盘自带的小模型，按上文把更合适的词排到最前，内容不离开这台 iPhone。打开智能排序后，短词由它决定，长句、混合输入和人名等才问处理模型", "A small model inside the keyboard puts the word that fits the context first. Nothing leaves this iPhone. With Smart Ranking on, it decides short words, and the text model is only asked about long or mixed input and names"), isOn: $ranksHere)
                    .onChange(of: ranksHere) { _, on in SharedSettings.keyboardRanksHere = on }
            }
            Section {
                DetailToggle(L("记住选词", "Learn My Picks"), detail: L("选过的词，下次打同样的拼音或简拼时排在最前；打开智能排序后由处理模型结合上文决定。记在这台 iPhone 上，需要完全访问", "What you pick comes first the next time you type the same pinyin or its initials; with Smart Ranking on, the text model decides from the context. Kept on this iPhone; needs Full Access"), isOn: $learnsPicks)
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
    }
}

/// Settings › Vocabulary.
struct VocabularyView: View {
    @ObservedObject private var vocabulary = VocabularyStore.shared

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
        }
        .settingsPage(L("词汇", "Vocabulary"))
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
    private var hasAgreed: Bool { !AppSettings.aiConsentKeys.isEmpty || !AppSettings.assistConsentKeys.isEmpty }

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
        .alert(L("清空全部历史？", "Clear all history?"), isPresented: $confirmClearHistory) {
            Button(L("取消", "Cancel"), role: .cancel) {}
            Button(L("清空", "Clear"), role: .destructive) { history.clear() }
        } message: {
            Text(L("这台 iPhone 上的所有听写记录都会删除，无法恢复。", "Every dictation on this iPhone will be deleted. This can't be undone."))
        }
        .alert(L("清空打字记录？", "Clear typing history?"), isPresented: $confirmClearPhrases) {
            Button(L("取消", "Cancel"), role: .cancel) {}
            Button(L("清空", "Clear"), role: .destructive) { clearPhrases() }
        } message: {
            Text(L("键盘记住的常用词、选词、改正和最近打过的句子会从这台 iPhone 上删除，无法恢复。屏蔽的词会保留。", "The phrases, picks, corrections and recent sentences the keyboard has kept will be deleted from this iPhone. This can't be undone. Blocked words stay blocked."))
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
                "识别服务和处理模型的密钥会从这台 iPhone 上删除；自己建的和从 Mac 同步的模式也会删除，内置模式恢复默认。之后需要重新填写或从 Mac 同步。",
                "The speech service and text model keys will be removed from this iPhone. Modes you made or synced from your Mac are deleted too, and the built-in modes go back to their defaults. You'll need to set things up again or sync from your Mac."
            ))
        }
    }

    private func clearPhrases() {
        do { try SharedContainer.clearTypingHistory() } catch { clearPhrasesFailed = true }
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
                "AI 辅助也是：关掉后，翻译和改写只发送你选中的文字，拟回复只发送你复制的消息或截图，命令只发送你说的话、选中的文字和用到的复制内容。",
                " So does AI Assist: when off, Translate and Rewrite send only text you select, Reply only the message or screenshot you copied, and commands only what you say, the text you select and any copied text they need."
            )
        }
        if suggestsPhrases {
            text += L(
                "推荐词会在这台 iPhone 上记住你打过的中文词和短句、次数和使用场景，可以在「清除数据」里清空。密码、验证码、银行卡输入框，以及 App 标明用途的姓名、地址等输入框不记录。",
                " Suggested Phrases remembers the Chinese words and short sentences you type, how often and in what kind of place, on this iPhone. You can clear it under Erase Data. Password, one-time-code and card fields are never remembered, nor are fields an app marks as names, addresses and the like."
            )
        }
        if suggestsPhrases, ranksCandidates {
            text += L(
                "智能排序打开时，光标前最多 40 个字和最多 8 个最常用的词会发给处理模型；关掉上面的开关后不发送。",
                " With Smart Ranking on, up to 40 characters before the cursor and your 8 most used phrases at most go to the text model; turn off the switch above and they aren't sent."
            )
        }
        guard !AppSettings.aiConsentKeys.isEmpty else { return text }
        return text + L(
            "撤回授权会关闭语音会话，下次听写前重新询问。",
            " Withdrawing ends the voice session; you'll be asked again before the next dictation."
        )
    }
}

/// Settings › General & About.
struct AboutSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var appIcon = AppIconStore.shared
    @State private var language = AppLanguage.override?.rawValue ?? "system"

    var body: some View {
        Form {
            Section {
                Picker(L("语言", "Language"), selection: $language) {
                    Text(L("跟随系统", "System")).tag("system")
                    Text("中文").tag(AppLanguage.zh.rawValue)
                    Text("English").tag(AppLanguage.en.rawValue)
                }
                if appIcon.isSupported {
                    NavigationLink(value: SettingsRoute.appIcon) {
                        ValueRow(L("应用图标", "App Icon"), value: appIcon.current.title)
                    }
                }
                Button(L("打开系统设置", "Open iOS Settings")) { openSystemSettings() }
            }
            Section {
                Link(L("帮助与反馈", "Help & Feedback"), destination: AppLinks.support)
                Link(L("隐私政策", "Privacy Policy"), destination: AppLinks.privacyPolicy)
                NavigationLink(L("诊断记录", "Diagnostics"), value: SettingsRoute.diagnostics)
                ValueRow(L("版本", "Version"), value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
            }
        }
        .settingsPage(L("通用与关于", "General & About"))
        .onChange(of: language) { _, value in model.setLanguage(AppLanguage(rawValue: value)) }
    }
}
