import SwiftUI

/// Settings › Vocabulary › Context File.
struct ContextFileView: View {
    private static let item = KeyboardKeychainItem<ContextSource>(account: "context")

    @Environment(\.scenePhase) private var scenePhase
    @State private var address = ""
    @State private var token = ""
    @State private var saved: ContextSource?
    @State private var snapshot: ContextSnapshot?
    @State private var sendsBackground = false
    @State private var updating = false
    @State private var saveFailed = false
    @State private var confirmRemove = false

    private let sync = ContextSync.shared
    private var entered: ContextSource? { ContextSource(address: address, token: token) }
    private var isEdited: Bool { entered != saved }
    private var llm: LLMEndpointConfig? { ConfigStore.llm.flatMap(LLMEndpointConfig.init(endpoint:)) }

    var body: some View {
        Form {
            Section {
                CredentialInput(title: L("文件地址（https）", "File address (https)"), text: $address, secret: false)
                    .keyboardType(.URL)
                CredentialInput(title: L("访问令牌（可选）", "Access token (optional)"), text: $token, secret: true)
                Button(isEdited ? L("保存并同步", "Save & Sync") : L("立即更新", "Update Now")) { save() }
                    .disabled(entered == nil || updating)
            } footer: {
                Text(footer).foregroundStyle(T4.secondary)
            }

            if let snapshot {
                statusSection(snapshot)
                backgroundSection(snapshot)
                if !snapshot.context.hotwords.isEmpty {
                    Section {
                        ForEach(snapshot.context.hotwords, id: \.self) { Text($0) }
                    } header: {
                        Text(L("文件里的热词", "Hotwords in the File")).foregroundStyle(T4.secondary)
                    }
                }
                Section {
                    Button(L("移除背景文件", "Remove Context File"), role: .destructive) { confirmRemove = true }
                }
            }
        }
        .settingsPage(L("背景文件", "Context File"))
        .onAppear(perform: read)
        // Not over what is being entered.
        .onReceive(NotificationCenter.default.publisher(for: CloudSync.didChange)) { _ in if isEdited, entered != nil { reload() } else { read() } }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task {
                await sync.refreshIfDue()
                reload()
            }
        }
        // An update that ran while the page is open.
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: DispatchQueue.main)) { _ in
            snapshot = sync.snapshot
        }
        .alert(L("没有保存", "Not saved"), isPresented: $saveFailed) {
            Button(L("好", "OK"), role: .cancel) {}
        } message: {
            Text(L("地址和令牌没能存进钥匙串，请再试一次。", "The address and token couldn't be stored in the Keychain. Try again."))
        }
        .alert(L("移除背景文件？", "Remove the context file?"), isPresented: $confirmRemove) {
            Button(L("取消", "Cancel"), role: .cancel) {}
            Button(L("移除", "Remove"), role: .destructive) { remove() }
        } message: {
            Text(L(
                "这台 iPhone 上的地址、令牌和文件副本会删除，打开了 iCloud 同步的其他 iPhone 上也会删除；文件本身和你自己加的热词不受影响。",
                "The address, the token and the copy on this iPhone will be deleted, also on your other iPhones with iCloud Sync on. The file itself and hotwords you added stay."
            ))
        }
    }

    private var footer: String {
        L(
            "UTF-8 纯文本或 Markdown，最大 64 KB。用「热词：张伟, Kubernetes」这样的一行写热词，其余内容当作个人背景。App 或键盘开着时每 10 分钟自动检查更新，App 在后台时由 iOS 安排，不用手动更新；听写不会等它。看起来像密码或密钥的行会跳过。",
            "UTF-8 plain text or Markdown, up to 64 KB. List hotwords on a line like “Hotwords: Kubernetes, Azure”; the rest is personal background. It updates by itself: every 10 minutes while the app or the keyboard is open, and when iOS allows it in the background. Dictation never waits for it. Lines that look like passwords or keys are skipped."
        )
    }

    private func statusSection(_ snapshot: ContextSnapshot) -> some View {
        Section {
            if updating {
                LabeledContent(L("正在更新", "Updating")) { ProgressView() }
            } else {
                ValueRow(L("同步", "Sync"), value: snapshot.status.name)
            }
            LabeledContent(L("上次更新", "Last Updated")) {
                if let date = snapshot.checkedAt {
                    Text(date, format: .dateTime.month().day().hour().minute()).foregroundStyle(T4.secondary)
                } else {
                    Text(L("还没有", "Not yet")).foregroundStyle(T4.secondary)
                }
            }
            ValueRow(L("个人背景", "Background"), value: snapshot.context.backgroundSize)
            ValueRow(L("热词", "Hotwords"), value: L("\(snapshot.context.hotwords.count) 个", "\(snapshot.context.hotwords.count)"))
            ValueRow(L("跳过的行", "Skipped Lines"), value: L("\(snapshot.context.skippedLines) 行", "\(snapshot.context.skippedLines)"))
            if saved == nil {
                StatusText(L("地址不在这台 iPhone 上了，请重新填写。", "The address is no longer on this iPhone. Enter it again."))
            } else if let problem = snapshot.problem {
                StatusText(snapshot.checkedAt == nil ? problem.message : L("\(problem.message)。继续用上次的内容。", "\(problem.message). Still using the last copy."))
            }
            if snapshot.status == .synced, snapshot.context.hotwords.isEmpty, snapshot.context.backgroundCharacters > 0 {
                StatusText(L("文件里没有写热词，个人背景已正常同步。", "The file lists no hotwords. Its background synced normally."))
            }
            if snapshot.context.skippedLines > 0 {
                StatusText(L("跳过的行看起来像密码或密钥，没有保存，也不会发送。", "Skipped lines look like passwords or keys. They are neither kept nor sent."))
            }
            if snapshot.context.isShortened {
                StatusText(L("文件较长，只保留前 \(UserContext.maxBackground) 个字符以内的部分，上面的字符数和行数也只算这部分。", "The file is long. No more than its first \(UserContext.maxBackground) characters are kept, and the counts above are of that part."))
            }
        } header: {
            Text(L("状态", "Status")).foregroundStyle(T4.secondary)
        }
    }

    private func backgroundSection(_ snapshot: ContextSnapshot) -> some View {
        Section {
            DetailToggle(
                L("把背景发给处理模型", "Send Background to the Text Model"),
                detail: llm.map { config in
                    let name = ProviderNames.llm(config.provider)
                    let host = URL(string: config.baseURL)?.host ?? config.baseURL
                    return L("发给 \(name)（\(host)）", "Goes to \(name) (\(host))")
                } ?? L("先设置处理模型", "Set up a text model first"),
                isOn: Binding(get: { sendsBackground }, set: { on in agree(on) })
            )
            .disabled(llm == nil && !sendsBackground)
        } footer: {
            Text(L(
                "打开后，文件内容（最多 \(UserContext.maxBackground) 个字符，包括热词）会附在直接发给它的每个请求里：听写整理、选中纠正、智能排序和 AI 辅助。以后换服务商、模型或地址，这个开关继续有效，内容会发给新的那个。热词不受这个开关影响，听写时发给识别服务。",
                "When on, the file (up to \(UserContext.maxBackground) characters, hotwords included) goes with every request sent directly to it: cleanup, corrections, Smart Ranking and AI Assist. If you change to another provider, model or address later, it stays on and the new one receives the file. Hotwords go to the speech service when you dictate, whatever this is set to."
            ))
            .foregroundStyle(T4.secondary)
        }
    }

    private func read() {
        saved = Self.item.load()
        address = saved?.url.absoluteString ?? ""
        token = saved?.token ?? ""
        reload()
    }

    private func reload() {
        snapshot = sync.snapshot
        sendsBackground = sync.consent != nil
    }

    private func agree(_ on: Bool) {
        sync.consent = on ? llm?.typingConsentKey : nil
        reload()
    }

    private func save() {
        guard let source = entered else { return }
        if source != saved || snapshot == nil {
            guard Self.item.save(source) else { return saveFailed = true }
            saved = source
            address = source.url.absoluteString
            token = source.token
            sync.start()
        }
        updating = true
        reload()
        Task {
            await sync.refresh()
            updating = false
            reload()
        }
    }

    private func remove() {
        sync.stop()
        Self.item.remove()
        saved = nil
        address = ""
        token = ""
        reload()
    }
}
