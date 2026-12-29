import SwiftUI

/// What was found, in place of the words: one with its fix, several with a
/// button for all, and for a moment what was just fixed. Never says that it is
/// checking or that all is well.
struct ProofreadBar: View {
    let proofreader: Proofreader
    let typing: TypingModel

    var body: some View {
        HStack(spacing: 0) {
            if let done = proofreader.done {
                Label(Self.fixed(done), systemImage: "checkmark")
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.leading, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if proofreader.canUndo {
                    word(L("撤销", "Undo"), symbol: "arrow.uturn.backward") { proofreader.undoInBar() }
                        .accessibilityIdentifier("proofread.undo")
                }
            } else if proofreader.edits.count == 1, let edit = proofreader.edits.first {
                Button { typing.openProofreading(proofreader) } label: {
                    HStack(spacing: 6) {
                        sparkles
                        EditLine(edit: edit)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 12)
                    .frame(maxWidth: .infinity)
                    .frame(height: TypingMetrics.barHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(KeyPressStyle(feedback: .modifier))
                .accessibilityLabel(edit.spoken)
                .accessibilityHint(L("查看详情", "Shows details"))
                if proofreader.obstacle(to: edit) == nil {
                    icon("checkmark", L("改正", "Fix"), isMain: true) { proofreader.acceptInBar(edit) }
                        .accessibilityIdentifier("proofread.accept")
                } else {
                    icon("chevron.down", L("查看详情", "Show Details"), isMain: true) { typing.openProofreading(proofreader) }
                        .accessibilityIdentifier("proofread.details")
                }
                icon("xmark", L("忽略", "Ignore")) { proofreader.dismissInBar(edit) }
                    .accessibilityIdentifier("proofread.dismiss")
            } else {
                HStack(spacing: 6) {
                    sparkles
                    Text(Self.found(proofreader.edits.count))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 12)
                // Numbers, names and the like are looked at one by one.
                if proofreader.fixable.count == proofreader.edits.count {
                    word(L("全部纠正", "Fix All")) { proofreader.fixAllInBar() }
                        .accessibilityIdentifier("proofread.fixAll")
                } else if !proofreader.fixable.isEmpty {
                    word(L("纠正 \(proofreader.fixable.count) 处", "Fix \(proofreader.fixable.count)")) { proofreader.fixAllInBar() }
                        .accessibilityHint(L("数字、金额、人名和地址要逐个确认", "Numbers, amounts, names and addresses are confirmed one by one"))
                        .accessibilityIdentifier("proofread.fixAll")
                }
                icon("chevron.down", L("逐个查看", "Show Each")) { typing.openProofreading(proofreader) }
                    .accessibilityIdentifier("proofread.details")
            }
        }
        .font(.system(size: 14, weight: .medium))
        .foregroundStyle(Color(TypingColor.ink))
        .frame(maxWidth: .infinity)
        .frame(height: TypingMetrics.barHeight)
        .background {
            Color.clear.surface(TypingColor.key, in: Capsule()).frame(height: 36)
        }
        .onAppear(perform: announce)
        .onChange(of: proofreader.done) { announce() }
        .onChange(of: proofreader.edits.map(\.id)) { announce() }
    }

    private var sparkles: some View {
        Image(systemName: "sparkles")
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Color(TypingColor.accentOnPlate))
            .accessibilityHidden(true)
    }

    private func word(_ title: String, symbol: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol).font(.system(size: 12, weight: .semibold)) }
                Text(title).fontWeight(.semibold).lineLimit(1)
            }
            .foregroundStyle(Color(TypingColor.accentOnPlate))
            .padding(.horizontal, 12)
            .frame(minWidth: TypingMetrics.touchTarget)
            .frame(height: TypingMetrics.barHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(KeyPressStyle(feedback: .modifier))
    }

    private func icon(_ symbol: String, _ label: String, isMain: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color(isMain ? TypingColor.accentOnPlate : TypingColor.secondary))
                .frame(width: TypingMetrics.touchTarget, height: TypingMetrics.barHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(KeyPressStyle(feedback: .modifier))
        .accessibilityLabel(label)
    }

    private func announce() {
        let text = proofreader.done.map(Self.fixed) ?? (proofreader.edits.count == 1 ? proofreader.edits[0].spoken : Self.found(proofreader.edits.count))
        AccessibilityNotification.Announcement(text).post()
    }

    static func found(_ count: Int) -> String {
        L("发现 \(count) 处错误", count == 1 ? "1 mistake found" : "\(count) mistakes found")
    }

    /// A single one is shown: it may have been fixed without asking.
    private static func fixed(_ done: Proofreader.Done) -> String {
        guard done.count == 1, let edit = done.edits.first else { return L("已纠正 \(done.count) 处", "Fixed \(done.count)") }
        return L("已改为「\(edit.original)」", "Changed to “\(edit.original)”")
    }
}

private extension TypingModel {
    func openProofreading(_ proofreader: Proofreader) {
        open(.proofread)
        proofreader.open()
    }
}

/// 盐池 → 延迟
private struct EditLine: View {
    let edit: ProofreadingEdit

    var body: some View {
        Text("\(Text(edit.original).foregroundStyle(Color(TypingColor.secondary)).strikethrough()) → \(Text(edit.replacement.isEmpty ? L("删去", "remove") : edit.replacement).fontWeight(.semibold))")
    }
}

private extension ProofreadingEdit {
    var spoken: String {
        replacement.isEmpty ? L("删去「\(original)」？", "Remove “\(original)”?") : L("「\(original)」改成「\(replacement)」？", "Change “\(original)” to “\(replacement)”?")
    }
}

/// Over the keys: every edit in its sentence, or a check the user asks for.
struct ProofreadPanel: View {
    @ObservedObject var model: KeyboardModel
    let typing: TypingModel

    var body: some View {
        Group {
            if let proofreader = model.proofreader {
                ProofreadSteps(proofreader: proofreader, close: { typing.closePanel() }, copy: { model.copyCorrection($0) }) {
                    // Agreed to under AI Assist, once there is a text model.
                    if model.llmConfigured { model.reviewAssist() } else { model.openSettings() }
                }
                .onDisappear { proofreader.closePanel() }
            } else {
                VStack(spacing: 6) {
                    PanelCard { PanelMessage(symbol: "lock", text: L("纠错要在系统设置里打开“允许完全访问”", "Turn on Allow Full Access in Settings to correct text")) }
                    HStack(spacing: 6) {
                        PanelButton(title: L("关闭", "Close")) { typing.closePanel() }
                        PanelButton.missingAssist(model)
                    }
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }
}

private struct ProofreadSteps: View {
    let proofreader: Proofreader
    let close: () -> Void
    let copy: (String) -> Void
    let review: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            PanelCard { content }
            HStack(spacing: 6) {
                PanelButton(title: L("关闭", "Close"), action: close)
                nextStep
            }
        }
        .onChange(of: proofreader.manual) { _, step in
            switch step {
            case .clean: announce(Self.clean)
            case .stopped(let problem): announce(problem.message)
            case nil where !proofreader.edits.isEmpty: announce(ProofreadBar.found(proofreader.edits.count))
            case .choosing, .asking, nil: break
            }
        }
    }

    @ViewBuilder
    private var nextStep: some View {
        switch proofreader.manual {
        case .choosing:
            PanelButton(title: L("发送并检查", "Send & Check"), isMain: true) { proofreader.ask() }
                .accessibilityHint(L("发给 \(proofreader.service)，先看结果再改", "Sends it to \(proofreader.service). You see the result before anything changes"))
                .accessibilityIdentifier("proofread.send")
        case .stopped(.notAgreed):
            PanelButton(title: L("查看授权", "Review Approval"), isMain: true, action: review)
        case .stopped(.failed):
            PanelButton(title: L("再试一次", "Try Again"), isMain: true) { proofreader.choose(proofreader.scope) }
        case .clean, nil:
            if proofreader.edits.isEmpty {
                PanelButton(title: L("再检查", "Check Again")) { proofreader.choose(proofreader.scope) }
            } else {
                PanelButton(title: L("全部忽略", "Ignore All")) {
                    proofreader.dismissAll()
                    close()
                }
                if !proofreader.fixable.isEmpty {
                    PanelButton(title: proofreader.fixable.count == proofreader.edits.count ? L("全部纠正", "Fix All") : L("纠正 \(proofreader.fixable.count) 处", "Fix \(proofreader.fixable.count)"), isMain: true) { proofreader.fixAll() }
                        .accessibilityIdentifier("proofread.panel.fixAll")
                }
            }
        case .asking, .stopped:
            EmptyView()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch proofreader.manual {
        case .choosing(let text):
            VStack(alignment: .leading, spacing: 8) {
                Picker(L("检查范围", "What to Check"), selection: Binding { proofreader.scope } set: { proofreader.choose($0) }) {
                    Text(L("最后一句", "Last Sentence")).tag(ProofreadingScope.lastSentence)
                    Text(L("光标前全部", "All Before Cursor")).tag(ProofreadingScope.all)
                }
                .pickerStyle(.segmented)
                PanelSource(
                    source: proofreader.scope == .all ? L("光标前的文字", "Text before the cursor") : L("最后一句", "Last sentence"),
                    recipient: proofreader.service.isEmpty ? L("处理模型", "text model") : proofreader.service,
                    scope: L("还没有发送。只发下面这段，一次最多 1000 字。改之前先给你看", "Not sent yet. Only the text below is sent, up to 1,000 characters at a time. You see each fix before it's made"),
                    excerpt: text
                )
            }
        case .asking:
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                caption(L("已发给 \(proofreader.service)，正在检查…", "Sent to \(proofreader.service), checking…"))
            }
        case .clean:
            PanelMessage(symbol: "checkmark.circle", text: Self.clean)
        case .stopped(let problem):
            PanelMessage(symbol: problem.symbol, text: problem.message)
        case nil:
            if let done = proofreader.done {
                HStack {
                    PanelMessage(symbol: "checkmark.circle", text: L("已纠正 \(done.count) 处", "Fixed \(done.count)"))
                    Spacer()
                    if proofreader.canUndo {
                        Button(L("撤销", "Undo")) { proofreader.undo() }
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color(TypingColor.accentOnPlate))
                            .frame(minHeight: 44)
                    }
                }
            } else if proofreader.edits.isEmpty {
                PanelMessage(symbol: "checkmark.circle", text: L("都处理完了", "All done"))
            }
            VStack(spacing: 0) {
                ForEach(proofreader.edits) { edit in
                    row(edit)
                    if edit.id != proofreader.edits.last?.id { Divider() }
                }
            }
        }
    }

    private func row(_ edit: ProofreadingEdit) -> some View {
        let around = proofreader.surroundings(of: edit)
        let obstacle = proofreader.obstacle(to: edit)
        let changes = TextChanges(from: around.before + edit.original + around.after, to: around.before + edit.replacement + around.after)
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(changes.highlighted)
                    .font(.system(size: 16))
                    .foregroundStyle(Color(TypingColor.ink))
                caption(edit.action == .confirm ? L("\(edit.kind.title) · 请确认", "\(edit.kind.title) · Please confirm") : edit.kind.title)
                if let obstacle { caption(obstacle.message) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("\(edit.kind.title)。\(edit.spoken)", "\(edit.kind.title). \(edit.spoken)"))
            .accessibilityHint(obstacle?.message ?? "")
            if obstacle == nil {
                icon("checkmark", L("改正「\(edit.original)」", "Fix “\(edit.original)”"), TypingColor.accentOnPlate) { proofreader.accept(edit) }
            } else if !edit.replacement.isEmpty {
                icon("doc.on.doc", L("复制「\(edit.replacement)」", "Copy “\(edit.replacement)”"), TypingColor.accentOnPlate) { copy(edit.replacement) }
            }
            icon("xmark", L("忽略「\(edit.original)」", "Ignore “\(edit.original)”"), TypingColor.secondary) { proofreader.dismiss(edit) }
        }
        .padding(.vertical, 4)
    }

    private func icon(_ symbol: String, _ label: String, _ color: UIColor, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color(color))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(KeyPressStyle(feedback: .modifier))
        .accessibilityLabel(label)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(Color(TypingColor.secondary))
    }

    private static var clean: String { L("没有发现要改的地方", "Nothing to correct") }

    private func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }
}

private extension ProofreadingKind {
    var title: String {
        switch self {
        case .spelling: return L("拼写", "Spelling")
        case .capitalization: return L("大小写", "Capitalization")
        case .properNoun: return L("专有名词", "Proper noun")
        case .homophone: return L("同音词", "Sounds alike")
        case .contextual: return L("用词", "Wrong word")
        case .duplicate: return L("重复", "Repeated")
        case .grammar: return L("语法", "Grammar")
        case .number: return L("数字", "Number")
        case .money: return L("金额", "Amount")
        case .name: return L("人名", "Name")
        case .address: return L("地址", "Address")
        case .spacing: return L("空格", "Spacing")
        case .style: return L("可选润色", "Optional wording")
        }
    }
}

private extension Proofreader.Obstacle {
    var message: String {
        switch self {
        case .tooFar: return L("离光标太远。把光标移到这个词后面再检查，或手动改", "Too far from the cursor. Move the cursor just after it and check again, or change it yourself")
        case .formatting: return L("后面有 @、附件或换行，自动改会弄丢它们，请手动改", "A mention, attachment or line break after it would be lost, so change it yourself")
        }
    }
}

private extension Proofreader.Problem {
    var message: String {
        switch self {
        case .nothing: return L("光标前没有文字。先打几个字，或者选中要纠错的部分", "There's no text before the cursor. Type something, or select what to correct")
        case .mayNotRead: return L("“读取输入框上下文”关着，先选中要纠错的文字", "Read Field Context is off, so select the text to correct first")
        case .privateText: return L("这里可能有私密内容，不会发送", "This may be private, so it isn't sent")
        case .notAgreed: return L("检查会把这段文字发给处理模型。先在设置里的“AI 辅助”下面查看并同意", "Checking sends this text to your text model. Review and agree under AI Assist in Settings first")
        case .failed(let outcome): return outcome.summary
        }
    }

    var symbol: String {
        switch self {
        case .nothing, .mayNotRead: return "text.cursor"
        case .privateText, .notAgreed: return "lock"
        case .failed: return "exclamationmark.circle"
        }
    }
}
