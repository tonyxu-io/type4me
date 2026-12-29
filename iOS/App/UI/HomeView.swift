import SwiftUI

/// Home: the wordmark, the import card until something is synced, totals,
/// then everything dictated or typed, searchable and grouped by day. The voice
/// session runs on its own, so it has no card here.
struct HomeView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var history: HistoryStore
    @ObservedObject private var updates = UpdateCheck.shared
    @ObservedObject private var typing = TypingHistoryStore.shared
    @State private var query = ""
    @State private var source = Source.all
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private enum Source { case all, dictated, typed }

    private var hasBoth: Bool { !history.entries.isEmpty && !typing.entries.isEmpty }

    /// Newest first.
    private var filtered: [HistoryItem] {
        // The other kind may have been deleted since it was left out.
        let source = hasBoth ? source : .all
        let dictated = source == .typed ? [] : history.entries.map(HistoryItem.dictated)
        let typed = source == .dictated ? [] : typing.entries.map(HistoryItem.typed)
        let items = typed.isEmpty ? dictated : (dictated + typed).sorted { $0.date > $1.date }
        guard !query.isEmpty else { return items }
        return items.filter { item in
            [item.text, item.unfixed, item.original].contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    /// Entries grouped by day, newest day first.
    private var days: [(day: Date, entries: [HistoryItem])] {
        var result: [(day: Date, entries: [HistoryItem])] = []
        for entry in filtered {
            let day = Calendar.current.startOfDay(for: entry.date)
            if result.last?.day == day {
                result[result.count - 1].entries.append(entry)
            } else {
                result.append((day, [entry]))
            }
        }
        return result
    }

    var body: some View {
        // Wide screens, such as iPhone Duo open, put the cards and the
        // history side by side, split at the fold so no card straddles it.
        GeometryReader { proxy in
            if horizontalSizeClass == .regular, let split = ColumnSplit(proxy: proxy, minimumColumn: 320) {
                HStack(alignment: .top, spacing: split.gap) {
                    column { overview }
                        .frame(width: split.leading)
                    // Down by the wordmark's top padding, so the search
                    // field starts level with it.
                    column(top: 6) { historySection }
                        .frame(width: split.trailing)
                }
            } else {
                column {
                    overview
                    historySection
                }
            }
        }
        // No navigation bar on Home, so supply the soft scroll-edge blur
        // under the status bar ourselves.
        .safeAreaBar(edge: .top) { Color.clear.frame(height: 0) }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .background(DottedCanvas())
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { typing.reload() }
    }

    /// One scrolling column, centred at a reading width when the screen is
    /// wider than that.
    private func column(top: CGFloat = 0, @ViewBuilder _ content: () -> some View) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) { content() }
                .padding(.top, top)
                .padding(.horizontal, 16)
                .padding(.bottom, 28)
                .frame(maxWidth: ReadableWidth.page)
                .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.immediately)
    }

    @ViewBuilder
    private var overview: some View {
        HStack(spacing: 8) {
            BrandMark(size: 30)
            Text(Brand.name)
                .scaledFont(28, weight: .heavy)
                .foregroundStyle(T4.ink)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)

        if let update = updates.available {
            UpdateCard(update: update) { updates.dismiss() }
        }
        if !AppSettings.syncedFromMac {
            ImportCard()
        }
        StatsCard()
    }

    @ViewBuilder
    private var historySection: some View {
        if history.entries.isEmpty, typing.entries.isEmpty {
            EmptyHistoryCard()
        } else {
            searchField
            if hasBoth {
                Picker(L("来源", "Source"), selection: $source) {
                    Text(L("全部", "All")).tag(Source.all)
                    Text(L("听写", "Dictated")).tag(Source.dictated)
                    Text(L("打字", "Typed")).tag(Source.typed)
                }
                .pickerStyle(.segmented)
            }
            results
        }
    }

    /// Every day's card, or a note when the search matches nothing.
    private var results: some View {
        VStack(alignment: .leading, spacing: 14) {
            if days.isEmpty {
                Text(L("没有找到", "No matches")).foregroundStyle(T4.secondary).padding(.top, 40)
                    .frame(maxWidth: .infinity)
            }
            ForEach(days, id: \.day) { group in
                VStack(alignment: .leading, spacing: 8) {
                    Text(dayTitle(group.day))
                        .scaledFont(13, weight: .semibold)
                        .foregroundStyle(T4.tertiary)
                        .padding(.leading, 4)
                        .accessibilityAddTraits(.isHeader)
                    LazyVStack(spacing: 0) {
                        ForEach(Array(group.entries.enumerated()), id: \.element.id) { index, entry in
                            if index > 0 { Divider().overlay(T4.border) }
                            HistoryRow(item: entry)
                        }
                    }
                    .t4Card(padding: 16)
                }
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(T4.tertiary)
                .accessibilityHidden(true)
            TextField(L("搜索说过、打过的内容", "Search your history"), text: $query)
                .textFieldStyle(.plain)
                .submitLabel(.search)
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(T4.tertiary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("清除搜索", "Clear search"))
            }
        }
        .scaledFont(16)
        .padding(.leading, 14)
        .padding(.trailing, query.isEmpty ? 14 : 0)
        .frame(minHeight: 44)
        // Glass as a sibling layer, not wrapping the field: content
        // inside glass gets its own appearance, which forced a light
        // keyboard in dark mode.
        .background { Color.clear.glassEffect(.regular, in: Capsule()) }
    }

    /// 今天, 昨天, then the date; the year only when it isn't this one.
    private func dayTitle(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return L("今天", "Today") }
        if calendar.isDateInYesterday(day) { return L("昨天", "Yesterday") }
        let locale = AppLanguage.current.locale
        if calendar.isDate(day, equalTo: Date(), toGranularity: .year) {
            return day.formatted(.dateTime.month(.wide).day().weekday(.abbreviated).locale(locale))
        }
        return day.formatted(.dateTime.year().month(.wide).day().locale(locale))
    }
}

/// Before anything was dictated or typed: where to.
struct EmptyHistoryCard: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "keyboard")
                .scaledFont(26, weight: .regular)
                .foregroundStyle(T4.tertiary)
                .accessibilityHidden(true)
            Text(L("还没有记录", "Nothing Here Yet"))
                .scaledFont(16, weight: .semibold)
                .foregroundStyle(T4.ink)
            Text(L(
                "在任意 App 里切到 \(Brand.name) 键盘，轻点麦克风听写，记录会出现在这里。打的字要先打开「设置 › 打字 › 记入历史」才会显示。",
                "Switch to the \(Brand.name) keyboard in any app and tap the mic to dictate. It shows up here. What you type shows too once Keep in History is on in Settings › Typing."
            ))
            .scaledFont(14)
            .foregroundStyle(T4.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .t4Card(padding: 20)
    }
}

/// Bringing the Mac setup over is how most people get their services, so it
/// leads Home until something has been synced; Settings keeps the scanner.
struct ImportCard: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "macbook.and.iphone")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(T4.ink)
                    .frame(width: 44, height: 44)
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("已经在用 Mac 版？", "Already Using Type4Me on Mac?"))
                        .scaledFont(17, weight: .bold)
                        .foregroundStyle(T4.ink)
                    Text(L(
                        "扫码就能把识别服务、处理模型和词汇一次同步过来。在 Mac 版侧边栏打开「手机版」，再用下面的按钮扫码。密钥存在这台 iPhone 的钥匙串里，打开 iCloud 同步时也会加密同步到你的其他 iPhone。",
                        "Scan once to bring over your speech service, text model and vocabulary. Open Mobile in the Mac app's sidebar, then scan with the button below. Keys are kept in this iPhone's Keychain and, with iCloud Sync on, sync encrypted to your other iPhones."
                    ))
                        .scaledFont(14)
                        .foregroundStyle(T4.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            Button {
                model.showsScanner = true
            } label: {
                Label(L("扫码同步", "Scan to Sync"), systemImage: "qrcode.viewfinder")
                    .scaledFont(15, weight: .semibold)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.glassProminent)
            .tint(T4.accentFill)
        }
        .t4Card(padding: 18)
    }
}

/// The grey totals card from the Mac Home side column, as glass over the
/// dotted canvas. Today and all time lead; what they are made of follows.
struct StatsCard: View {
    @EnvironmentObject private var history: HistoryStore
    @ObservedObject private var typing = TypingHistoryStore.shared
    /// Goes up at midnight and when the time zone changes, for "Today".
    @State private var dayChanges = 0

    var body: some View {
        let stats = HomeStats(dictations: history.entries, typing: typing.days)
        let today = StatCell(symbol: "sun.max", value: chars(stats.today), label: L("今天", "Today"), lead: lead(stats.today))
        let allTime = StatCell(symbol: "sum", value: chars(stats.total), label: L("累计", "All time"), spoken: HomeStats.spokenRetention, lead: lead(stats.total))
        let dictated = StatCell(symbol: "mic", value: chars(stats.dictated.characters), label: L("听写", "Dictated"), note: times(stats.dictated.times))
        let typed = StatCell(symbol: "keyboard", value: chars(stats.typed.characters), label: L("打字", "Typed"), note: times(stats.typed.times))
        let saved = StatCell(symbol: "hourglass", value: savedText(stats.savedMinutes), label: L("听写约节省", "Time saved by dictating"))
        VStack(alignment: .leading, spacing: 16) {
            // One column where large numbers or text don't fit in two.
            ViewThatFits(in: .horizontal) {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 16) {
                    GridRow { today; allTime }
                    Divider().overlay(T4.border)
                    GridRow { dictated; typed }
                    GridRow { saved.gridCellColumns(2) }
                }
                VStack(alignment: .leading, spacing: 16) {
                    ForEach([today, allTime], id: \.symbol) { $0.wrapping() }
                    Divider().overlay(T4.border)
                    ForEach([dictated, typed, saved], id: \.symbol) { $0.wrapping() }
                }
            }
            Text(HomeStats.retention)
                .scaledFont(12)
                .foregroundStyle(T4.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .id(dayChanges)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in dayChanges += 1 }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular.tint(T4.cardAlt.opacity(0.35)), in: RoundedRectangle(cornerRadius: T4.cornerCard, style: .continuous))
    }

    private func savedText(_ minutes: Int) -> String {
        if minutes < 60 { return L("\(minutes) 分钟", "\(minutes) min") }
        let hours = minutes / 60, rest = minutes % 60
        if rest == 0 { return L("\(hours) 小时", "\(hours) hr") }
        return L("\(hours) 小时 \(rest) 分", "\(hours) hr \(rest) min")
    }

    private func chars(_ count: Int) -> String {
        L("\(count.formatted()) 字", "\(count.formatted()) chars")
    }

    private func lead(_ count: Int) -> StatCell.Lead {
        .init(number: count.formatted(), unit: L("字", "chars"))
    }

    private func times(_ count: Int) -> String {
        L("\(count.formatted()) 次", count == 1 ? "1 time" : "\(count.formatted()) times")
    }
}

private struct StatCell: View {
    /// The value in two sizes, for the totals on top.
    struct Lead {
        let number: String
        let unit: String
    }

    let symbol: String
    let value: String
    let label: String
    /// Goes behind the label, and is read with the value.
    var note: String?
    /// Only read.
    var spoken: String?
    var lead: Lead?
    private var wraps = false

    init(symbol: String, value: String, label: String, note: String? = nil, spoken: String? = nil, lead: Lead? = nil) {
        self.symbol = symbol
        self.value = value
        self.label = label
        self.note = note
        self.spoken = spoken
        self.lead = lead
    }

    /// Otherwise it keeps to one line each and never gets narrower than that.
    func wrapping() -> StatCell {
        var cell = self
        cell.wraps = true
        return cell
    }

    var body: some View {
        content
            .lineLimit(wraps ? nil : 1)
            .fixedSize(horizontal: !wraps, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue([value, note, spoken].compactMap { $0 }.joined(separator: L("，", ", ")))
    }

    @ViewBuilder
    private var content: some View {
        if let lead {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .scaledFont(13, weight: .medium)
                    .foregroundStyle(T4.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(lead.number)
                        .scaledFont(28, weight: .bold)
                        .monospacedDigit()
                        .foregroundStyle(T4.ink)
                    Text(lead.unit)
                        .scaledFont(13)
                        .foregroundStyle(T4.secondary)
                }
            }
        } else {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .scaledFont(14, weight: .medium)
                    .foregroundStyle(T4.secondary)
                    .frame(minWidth: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(value)
                        .scaledFont(15, weight: .semibold)
                        .foregroundStyle(T4.ink)
                    Text([label, note].compactMap { $0 }.joined(separator: " · "))
                        .scaledFont(12)
                        .foregroundStyle(T4.tertiary)
                }
            }
        }
    }
}

extension DictationMode {
    /// One-line description, worded like the Mac built-in modes. Custom
    /// modes show the start of their prompt.
    var summary: String {
        switch kind {
        case .intelliSense: return L("结合当前输入框的场景和上下文，智能整理口述内容", "Polishes dictation using the text field's scene and context")
        case .quick: return L("快速转写，不进行后处理", "Fast transcription, no post-processing")
        case .formalWriting: return L("将口语整理成清晰、可读的文字", "Turns speech into clear, readable writing")
        case .translation:
            let target = ModePrompts.translationTarget(of: self).displayName
            return L("自动识别口述语言，翻译为\(target)", "Detects the spoken language and translates it into \(target)")
        case .agentMode: return L("说出需求，直接生成可用成品", "Speak a request and get a ready-to-use result")
        case .custom:
            let prompt = definition?.prompt
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return prompt.isEmpty ? L("自定义 Prompt", "Custom prompt") : prompt
        }
    }
}

/// One dictation or typed text. Tap to expand and see the original words.
struct HistoryRow: View {
    let item: HistoryItem
    @EnvironmentObject private var history: HistoryStore
    @State private var copied = false
    @State private var expanded = false
    @State private var confirmDelete = false
    @State private var deleteFailed = false
    @State private var isFixing = false

    private var dictation: HistoryEntry? {
        if case .dictated(let entry) = item { entry } else { nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .top, spacing: 0) {
                Text(item.text)
                    .scaledFont(16)
                    .foregroundStyle(T4.ink)
                    .lineLimit(expanded ? nil : 2)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityActions {
                        if item.original != item.text {
                            Button(expanded ? L("收起原文", "Hide original") : L("显示原文", "Show original")) { expanded.toggle() }
                        }
                    }
                Button {
                    UIPasteboard.general.string = item.text
                    withAnimation(.easeInOut(duration: 0.15)) { copied = true }
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        withAnimation { copied = false }
                    }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(copied ? T4.success : T4.secondary)
                        .frame(width: 32, height: 32)
                        .glassEffect(.regular.interactive(), in: Circle())
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 44, height: 44, alignment: .topTrailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("复制", "Copy"))
            }

            HStack(spacing: 6) {
                Text(dictation?.mode.title ?? L("打字", "Typed"))
                Text("·")
                Text(item.date, style: .time)
                if dictation?.delivered == .copied {
                    Text(L("· 已复制到剪贴板", "· Copied to clipboard"))
                } else if dictation?.delivered == .failed {
                    Text(L("· 尚未插入", "· Not inserted"))
                }
                if item.text != item.unfixed {
                    Text(L("· 已改正", "· Fixed"))
                }
                Spacer(minLength: 0)
                Button {
                    isFixing = true
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("改正", "Fix"))
                Button {
                    confirmDelete = true
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.isTyped ? L("删除打字记录", "Delete typed text") : L("删除记录", "Delete dictation"))
            }
            .scaledFont(12)
            .foregroundStyle(T4.tertiary)

            if expanded, item.original != item.text {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.isTyped ? L("原文", "Original") : L("原话", "Original")).scaledFont(12, weight: .semibold).foregroundStyle(T4.tertiary)
                    Text(item.original).scaledFont(14).foregroundStyle(T4.secondary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(T4.control, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            if let note = dictation?.note {
                Text(note).scaledFont(12).foregroundStyle(T4.amber)
            }
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("history-row")
        .sheet(isPresented: $isFixing) {
            NavigationStack { HistoryFixView(item: item) }
        }
        .alert(item.isTyped ? L("删除这条打字记录？", "Delete this typed text?") : L("删除这条听写记录？", "Delete this dictation?"), isPresented: $confirmDelete) {
            Button(L("取消", "Cancel"), role: .cancel) {}
            Button(L("删除", "Delete"), role: .destructive, action: delete)
        }
        .alert(item.isTyped ? L("未能删除记录", "Couldn't Delete Typed Text") : L("未能删除记录", "Couldn't Delete Dictation"), isPresented: $deleteFailed) {
            Button(L("好", "OK"), role: .cancel) {}
        } message: {
            Text(L("请重试。", "Please try again."))
        }
    }

    private func delete() {
        switch item {
        case .dictated(let entry):
            do { try history.delete(id: entry.id) } catch { deleteFailed = true }
        case .typed(let entry):
            deleteFailed = !TypingHistoryStore.shared.delete(entry)
        }
    }
}

/// Shown after the keyboard opened the app to start a session. iOS gives no
/// way to send the user back, so the page points at the system's "◀ App"
/// back link in the top-left corner and acts out the swipe along the home
/// bar. It closes itself once the user leaves.
struct SessionStartedView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var session: VoiceSession

    var body: some View {
        GeometryReader { proxy in
            let insets = proxy.safeAreaInsets
            let top = insets.top
            // iPhone Duo (and any phone held sideways) keeps the status bar
            // out of the top edge, so there is no top-left link to point at.
            let topStatusBar = top > 0 && top >= max(insets.leading, insets.trailing)
            ZStack(alignment: .topLeading) {
                DottedCanvas()
                if topStatusBar {
                    BackLinkPointer(statusBarHeight: top)
                        .ignoresSafeArea()
                }
                content(topStatusBar: topStatusBar)
                    .padding(.top, 96)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 20)
                    // Wide screens keep it to the left half, off the fold.
                    .frame(maxWidth: ReadableWidth.page, alignment: .leading)
                HomeBarSwipeHint()
                    .ignoresSafeArea()
            }
        }
    }

    private func content(topStatusBar: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(topStatusBar
                ? L("点左上角\n回到刚才的 App", "Tap the top-left corner\nto go back")
                : L("点状态栏里的「◀」\n回到刚才的 App", "Tap ◀ in the status bar\nto go back"))
                .scaledFont(34, weight: .heavy)
                .foregroundStyle(T4.ink)
                .accessibilityAddTraits(.isHeader)
            Text(L("回去后轻点键盘上的麦克风听写，长按说命令。", "Then tap the mic on the keyboard to dictate, or hold it for a command."))
                .scaledFont(17)
                .foregroundStyle(T4.secondary)
                .padding(.top, 12)
            HStack(spacing: 8) {
                LiquidGlassOrb(meter: session.meter, size: 18)
                Text(L("语音会话已开启", "Voice session on"))
                    .scaledFont(13, weight: .medium)
            }
            .foregroundStyle(T4.success)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Capsule().fill(T4.success.opacity(0.14)))
            .padding(.top, 22)
            Spacer()
            VStack(spacing: 6) {
                Text(L("或者沿底部横条向右滑", "Or swipe right along the bar at the bottom"))
                    .scaledFont(14)
                    .foregroundStyle(T4.secondary)
                HStack(spacing: 20) {
                    Button { model.showsSessionStarted = false } label: {
                        Text(L("留在 \(Brand.name)", "Stay in \(Brand.name)")).frame(minHeight: 44).contentShape(Rectangle())
                    }
                    Button {
                        session.endSession(reason: L("手动结束", "ended manually"))
                        model.showsSessionStarted = false
                    } label: {
                        Text(L("关闭会话", "End Session")).frame(minHeight: 44).contentShape(Rectangle())
                    }
                }
                .scaledFont(15, weight: .medium)
                .foregroundStyle(T4.secondary)
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 28)
        }
    }
}

/// A ring pulsing around where iOS draws "◀ App" in the status bar, with an
/// arrow swinging towards it.
private struct BackLinkPointer: View {
    let statusBarHeight: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        // The back link sits at the left of the status bar, vertically
        // centred in it (a little low on Dynamic Island phones).
        let link = CGPoint(x: 46, y: max(22, statusBarHeight * 0.55))
        ZStack(alignment: .topLeading) {
            Capsule()
                .stroke(T4.success, lineWidth: 2)
                .frame(width: 80, height: 30)
                .scaleEffect(pulse ? 1.45 : 0.85)
                .opacity(pulse ? 0 : 0.9)
                .position(link)
            BackArrow()
                .stroke(T4.success, style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                .frame(width: 92, height: 82)
                .offset(x: pulse ? -4 : 0, y: pulse ? -4 : 0)
                .position(x: link.x + 52, y: link.y + 58)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) { pulse = true }
        }
    }
}

/// A curved arrow from bottom right to top left, head at the top left.
private struct BackArrow: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let tip = CGPoint(x: rect.minX + 6, y: rect.minY + 6)
        path.move(to: CGPoint(x: rect.maxX - 6, y: rect.maxY - 4))
        path.addQuadCurve(to: tip, control: CGPoint(x: rect.maxX - 18, y: rect.minY + 14))
        path.move(to: tip)
        path.addLine(to: CGPoint(x: tip.x + 18, y: tip.y - 2))
        path.move(to: tip)
        path.addLine(to: CGPoint(x: tip.x + 6, y: tip.y + 17))
        return path
    }
}

/// A dot sliding left to right along the home bar, acting out the swipe
/// that goes back to the previous app.
private struct HomeBarSwipeHint: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var slide = false

    var body: some View {
        Circle()
            .fill(T4.success.opacity(0.85))
            .frame(width: 18, height: 18)
            .offset(x: slide ? 60 : -60)
            .opacity(reduceMotion ? 0.85 : (slide ? 0 : 0.85))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, 4)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeIn(duration: 1.6).repeatForever(autoreverses: false)) { slide = true }
            }
    }
}

/// A newer build is out (`UpdateCheck`): open TestFlight or the App Store.
struct UpdateCard: View {
    let update: UpdateCheck.Available
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(T4.ink)
                    .frame(width: 44, height: 44)
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("新版本 \(update.version) 可以更新", "Version \(update.version) Is Available"))
                        .scaledFont(17, weight: .bold)
                        .foregroundStyle(T4.ink)
                    if let notes = update.notes {
                        Text(notes)
                            .scaledFont(13)
                            .foregroundStyle(T4.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(T4.secondary)
                        .frame(width: 28, height: 28)
                        .glassEffect(.regular.interactive(), in: Circle())
                        .frame(width: 44, height: 44, alignment: .topTrailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("关闭", "Close"))
            }
            Link(destination: update.url) {
                Label(L("去更新", "Update"), systemImage: "arrow.up.forward.app")
                    .scaledFont(15, weight: .semibold)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.glassProminent)
            .tint(T4.accentFill)
        }
        .t4Card(padding: 18)
    }
}
