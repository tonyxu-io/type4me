import AVFoundation
import SwiftUI
import Type4MeTransferCore

/// First-run guide. Typing comes first and is enough to finish: it needs no
/// microphone, Mac or service. Voice is a route of its own beside it.
struct OnboardingView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var step: Step = Self.initialStep
    @State private var micStatus = AVAudioApplication.shared.recordPermission
    @State private var trialText = ""
    @State private var openedSettings = false
    @ScaledMetric(relativeTo: .footnote) private var badge: CGFloat = 24
    @FocusState private var trialFocused: Bool

    /// The numbers are for `T4M_STEP`.
    enum Step: Int {
        case typing, importConfig, tryIt, permissions

        static let voiceRoute: [Step] = [.permissions, .importConfig, .tryIt]
    }

    private static var initialStep: Step {
        #if DEBUG
        if let raw = DemoSeed.onboardingStep, let step = Step(rawValue: raw) { return step }
        #endif
        return .typing
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            topRow
            switch step {
            case .typing: typingStep
            case .permissions: permissionsStep
            case .importConfig: importStep
            case .tryIt: tryItStep
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 16)
        .frame(maxWidth: ReadableWidth.page, maxHeight: .infinity, alignment: .topLeading)
        .frame(maxWidth: .infinity)
        .background(DottedCanvas())
        // Tapping anywhere outside the field puts the keyboard away.
        .contentShape(Rectangle())
        .onTapGesture { trialFocused = false }
        .animation(.easeInOut(duration: 0.2), value: step)
        .onChange(of: model.configVersion) { _, _ in
            if step == .importConfig, model.hasConfig { step = .tryIt }
        }
        .onChange(of: scenePhase) { _, phase in
            // Back from Settings: pick up a microphone change made there.
            if phase == .active { micStatus = AVAudioApplication.shared.recordPermission }
        }
        // The keyboard can close itself (its own hide key) without SwiftUI
        // focus noticing; keep the in-app button in step with it.
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            trialFocused = false
        }
    }

    /// Steps are only counted on the voice route: typing is a single page.
    private var topRow: some View {
        HStack(spacing: 6) {
            if let index = Step.voiceRoute.firstIndex(of: step) {
                HStack(spacing: 6) {
                    ForEach(Step.voiceRoute.indices, id: \.self) { item in
                        Capsule()
                            .fill(item <= index ? T4.accentFill : T4.ink.opacity(0.12))
                            .frame(width: 22, height: 5)
                    }
                    Text(L("语音 · 第 \(index + 1) 步，共 \(Step.voiceRoute.count) 步", "Voice · Step \(index + 1) of \(Step.voiceRoute.count)"))
                        .scaledFont(13)
                        .foregroundStyle(T4.secondary)
                        .padding(.leading, 6)
                }
                .accessibilityElement(children: .combine)
            }
            Spacer(minLength: 0)
            Button(step == .typing ? L("跳过", "Skip") : L("先只打字", "Just Type")) {
                trialFocused = false
                if step == .typing { model.completeOnboarding() } else { step = .typing }
            }
            .scaledFont(15, weight: .medium)
            .foregroundStyle(T4.ink)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .buttonStyle(.plain)
            .accessibilityIdentifier(step == .typing ? "onboarding.skip" : "onboarding.justType")
        }
        .frame(minHeight: 44)
    }

    // MARK: Typing

    private var hasTyped: Bool { !trialText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var typingStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("试试打字", "Try typing"))
                        .font(.title.bold())
                        .foregroundStyle(T4.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text(L("只要打开键盘就能打字，不需要麦克风，也不需要完全访问。", "Turn on the keyboard and type. It needs neither the microphone nor Full Access."))
                        .font(.body)
                        .foregroundStyle(T4.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 0) {
                    numbered(1, L("在设置里进入「键盘」，打开 \(Brand.name)", "In Settings, tap Keyboards and turn on \(Brand.name)"), symbol: "switch.2")
                    Divider().overlay(T4.separator)
                    numbered(2, switchHint, symbol: "globe")
                }
                .padding(.horizontal, 16)
                .background(T4.card, in: RoundedRectangle(cornerRadius: T4.cornerCard, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: T4.cornerCard, style: .continuous).strokeBorder(T4.border, lineWidth: 1))

                trialField(L("在这里打「你好 \(Brand.name)」", "Type “Hello \(Brand.name)” here"))
                if hasTyped {
                    Text(L("能打字了。键盘左上角有 ✦，用的就是 \(Brand.name)。", "Typing works. If ✦ is at the top left of the keyboard, you're on \(Brand.name)."))
                        .font(.subheadline)
                        .foregroundStyle(T4.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                lastSeen
                dataSummary
            }
            .padding(.bottom, 8)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            // The keyboard needs the room until something was typed.
            if hasTyped || !trialFocused {
                VStack(spacing: 6) {
                    typingAction
                        .buttonStyle(PrimaryButtonStyle())
                        .accessibilityIdentifier("onboarding.primary")
                    if !trialFocused {
                        Button(L("设置语音（可选）", "Set Up Voice (Optional)")) { step = .permissions }
                            .scaledFont(16, weight: .medium)
                            .foregroundStyle(T4.ink)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                            .buttonStyle(.plain)
                            .accessibilityHint(L("需要麦克风和识别服务，也可以以后再设置", "Needs the microphone and a speech service. You can also do it later"))
                            .accessibilityIdentifier("onboarding.voice")
                    }
                }
                .padding(.top, 8)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: trialFocused)
    }

    @ViewBuilder
    private var typingAction: some View {
        if hasTyped {
            Button(L("完成", "Finish")) { finish() }
        } else if openedSettings || model.keyboardSeen {
            Button(L("试试打字", "Try Typing")) { tryTyping() }
        } else {
            Button(L("打开设置", "Open Settings")) {
                openedSettings = true
                openSettings()
            }
        }
    }

    /// With Full Access the keyboard opens on voice alone until the user has
    /// chosen; asking to type here is choosing.
    private func tryTyping() {
        if SharedSettings.keyboardTyping == nil {
            SharedSettings.keyboardTyping = true
            KeyboardSetupMirror.refresh()
        }
        trialFocused = true
    }

    private func finish() {
        trialFocused = false
        model.completeOnboarding()
    }

    private var switchHint: String {
        L("点输入框，长按键盘上的 🌐，选 \(Brand.name)", "Tap the field, hold 🌐 on the keyboard and pick \(Brand.name)")
    }

    /// Only what was seen: Full Access may have been taken back since, and
    /// without it the keyboard can't leave word.
    @ViewBuilder
    private var lastSeen: some View {
        if model.keyboardSeen, let date = SharedSettings.keyboardLastSeen {
            let time = date.formatted(.dateTime.month().day().hour().minute().locale(AppLanguage.current.locale))
            Label(L("上次检测到 \(Brand.name) 键盘：\(time)", "\(Brand.name) keyboard last seen \(time)"), systemImage: "clock")
                .scaledFont(14)
                .foregroundStyle(T4.secondary)
        }
    }

    private func trialField(_ label: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(T4.ink)
                .accessibilityHidden(true)
            TextField("", text: $trialText, axis: .vertical)
                .focused($trialFocused)
                .lineLimit(3...6)
                .font(.body)
                .accessibilityLabel(label)
                .padding(16)
                .background(T4.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(T4.border, lineWidth: 1))
            if trialFocused {
                Button {
                    trialFocused = false
                } label: {
                    Label(L("收起键盘", "Hide Keyboard"), systemImage: "keyboard.chevron.compact.down")
                        .scaledFont(14, weight: .medium)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.glass)
                .tint(T4.ink)
                .accessibilityIdentifier("onboarding.hideKeyboard")
                .frame(maxWidth: .infinity, alignment: .trailing)
                .transition(.opacity)
            }
        }
    }

    /// What is kept and sent, before anything is turned on in Settings.
    private var dataSummary: some View {
        VStack(alignment: .leading, spacing: 12) {
            DataPoint(
                symbol: "iphone",
                title: L("本机", "On this iPhone"),
                detail: L("打字历史和诊断报告默认不保存，可以在设置里打开。学到的用词留在本机，可以随时清空", "Typing history and reports aren't kept unless you turn them on in Settings. Words it learns stay here, and you can clear them")
            )
            DataPoint(
                symbol: "text.bubble",
                title: L("你的服务商", "Your provider"),
                detail: L("整理听写时会发送光标附近的文字。打的字只在你另外同意智能排序或 AI 辅助后才发送", "Cleaning up dictation sends text near the cursor. What you type is sent only if you separately agree to Smart Ranking or AI Assist")
            )
            DataPoint(
                symbol: "arrow.triangle.2.circlepath.icloud",
                title: L("其他 iPhone", "Other iPhones"),
                detail: L("设置完成后会问你要不要用自己的 iCloud 同步。诊断报告留在本机", "After setup you'll be asked whether to sync through your own iCloud. Typing reports stay here")
            )
            DataDetails(
                title: L("详细说明", "Details"),
                text: L(
                    "有了完全访问，键盘才能让 \(Brand.name) App 录音。它还会记住你的用词，存在这台 iPhone 上，可以在设置里关掉和清空。打字历史和最近 \(TypingTraces.limit) 次输入的诊断报告默认不保存，要你在设置里打开；设置完成后会问你要不要用自己的 iCloud 同步到其他 iPhone，诊断报告除外。密码、验证码、银行卡输入框不记录。\n\n整理听写时，光标附近的文字会发给你选的文本模型，关掉「读取输入框上下文」就不会发。你打的字只在你另外同意智能排序或 AI 辅助后才会发给它。我们收不到任何内容。",
                    "Full Access lets the keyboard have the \(Brand.name) app record. It also lets it learn your words. They are stored on this iPhone; turn that off or clear them in Settings. A history of what you type and reports on your last \(TypingTraces.limit) inputs are kept only if you turn them on in Settings. After setup you'll be asked whether to sync them, except the reports, to your other iPhones through your own iCloud. Password, one-time-code and card fields are never recorded.\n\nWhen your dictation is cleaned up, text near the cursor can go to the text model you choose; turn off Read Field Context to stop that. Your typing is sent only if you separately agree to Smart Ranking or AI Assist. We never receive any of it."
                )
            )
        }
        .t4Card(padding: 16)
    }

    // MARK: Voice 1 · Permissions

    private var permissionsStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header(
                    L("设置语音", "Set Up Voice"),
                    L("\(Brand.name) App 负责录音和识别，键盘负责出字。", "The \(Brand.name) app records and recognizes, and the keyboard types the text.")
                )
                dataSummary
                VStack(alignment: .leading, spacing: 0) {
                    numbered(1, L("在设置里进入「键盘」，打开 \(Brand.name) 和「允许完全访问」", "In Settings, tap Keyboards, then turn on \(Brand.name) and Allow Full Access"), symbol: "switch.2")
                    Divider().overlay(T4.separator)
                    numbered(2, L("允许麦克风。按下键盘上的麦克风才录音，点完成就停", "Allow the microphone. It records only once you press the mic on the keyboard, and stops when you tap Done"), symbol: "mic")
                }
                .padding(.horizontal, 16)
                .background(T4.card, in: RoundedRectangle(cornerRadius: T4.cornerCard, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: T4.cornerCard, style: .continuous).strokeBorder(T4.border, lineWidth: 1))
                lastSeen
                if micStatus == .granted {
                    Label(L("麦克风已允许", "Microphone allowed"), systemImage: "checkmark.circle.fill")
                        .scaledFont(15, weight: .semibold)
                        .foregroundStyle(T4.success)
                } else if micStatus == .denied {
                    Label(L("麦克风被拒绝了，需要到设置里打开。不用语音也可以打字。", "Microphone access was denied. Turn it on in Settings. Typing works without it."), systemImage: "mic.slash")
                        .scaledFont(15)
                        .foregroundStyle(T4.recording)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.bottom, 8)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                switch micStatus {
                case .granted:
                    Button(L("下一步", "Next")) { step = .importConfig }
                        .buttonStyle(PrimaryButtonStyle())
                    Button(L("打开设置", "Open Settings")) { openSettings() }
                        .buttonStyle(SecondaryButtonStyle())
                case .denied:
                    Button(L("打开设置", "Open Settings")) { openSettings() }
                        .buttonStyle(PrimaryButtonStyle())
                default:
                    // App Review 5.1.1(iv): the button ahead of the system
                    // prompt says Continue, not Allow.
                    Button(L("继续", "Continue")) {
                        AVAudioApplication.requestRecordPermission { _ in
                            Task { @MainActor in micStatus = AVAudioApplication.shared.recordPermission }
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                }
            }
            .padding(.top, 8)
        }
    }

    // MARK: Voice 2 · Import

    private var importStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header(
                    L("从 Mac 同步配置", "Sync Your Setup from Mac"),
                    L("把 Mac 上的识别服务和处理模型带过来，不用在手机上再填一遍 API Key。", "Bring over the speech service and text model from your Mac. No need to type your API keys again.")
                )

                VStack(alignment: .leading, spacing: 0) {
                    numbered(1, L("在 Mac 版 Type4Me 的侧边栏打开「手机版」", "In Type4Me on your Mac, open Mobile in the sidebar"))
                    Divider().overlay(T4.separator)
                    numbered(2, L("点下面的「扫码同步」，对准 Mac 上的二维码", "Tap Scan to Sync below and point it at the code on your Mac"))
                    Divider().overlay(T4.separator)
                    numbered(3, L("码会自动轮播时保持对准，扫齐后选择要导入的内容", "If the codes cycle, keep pointing until all are in, then choose what to import"))
                }
                .padding(.horizontal, 16)
                .background(T4.card, in: RoundedRectangle(cornerRadius: T4.cornerCard, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: T4.cornerCard, style: .continuous).strokeBorder(T4.border, lineWidth: 1))

                if model.hasConfig {
                    Label(L("已导入配置", "Setup imported"), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(T4.success)
                        .scaledFont(15, weight: .semibold)
                }
            }
            .padding(.bottom, 8)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                if !model.hasConfig {
                    Button {
                        model.showsScanner = true
                    } label: {
                        Label(L("扫码同步", "Scan to Sync"), systemImage: "qrcode.viewfinder")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                }
                Button(model.hasConfig ? L("下一步", "Next") : L("稍后再导入", "Import Later")) { step = .tryIt }
                    .buttonStyle(model.hasConfig ? AnyButtonStyle(PrimaryButtonStyle()) : AnyButtonStyle(SecondaryButtonStyle()))
            }
            .padding(.top, 8)
        }
    }

    // MARK: Voice 3 · Try it

    private var tryItStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                LiquidGlassOrb(meter: model.session.meter, size: 72)
                    .padding(.top, 4)
                header(
                    L("试一试", "Try It"),
                    model.hasConfig
                        ? L("点下面的输入框，按 🌐 切到 \(Brand.name)，轻点麦克风说一句，点完成就出字。长按麦克风可以说命令，先预览再插入。打完字还能点左上角的 ✦ 纠错、翻译或改写，这些和命令要先在「设置 › AI 辅助」里打开。", "Tap the field below, press 🌐 to switch to \(Brand.name), then tap the mic, say something and tap Done. Hold the mic to speak a command and preview the result first. After typing, tap ✦ at the top left to correct, translate or rewrite; turn on these and commands under Settings › AI Assist.")
                        : L("还没导入配置，现在说话识别不了。可以随时在首页的「从 Mac 同步」里导入。", "Nothing is imported yet, so speech can't be recognized. You can import anytime from Sync from Mac on the Home tab.")
                )
                trialField(L("在这里试用键盘", "Try the keyboard here"))
                lastSeen
            }
            .padding(.bottom, 8)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .bottom) {
            Button(L("开始使用", "Get Started")) { finish() }
                .buttonStyle(PrimaryButtonStyle())
                .padding(.top, 8)
        }
        .animation(.easeInOut(duration: 0.15), value: trialFocused)
        .onAppear { startSessionForTrial() }
    }

    /// The try-it field only works with a live session; normally it starts
    /// once onboarding is finished.
    private func startSessionForTrial() {
        guard model.hasConfig, micStatus == .granted, !model.session.isActive, !KeyboardSetupMirror.isInPlace else { return }
        model.startSession(trigger: L("引导试用", "onboarding try-it"))
    }

    // MARK: Pieces

    private func header(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .scaledFont(30, weight: .heavy)
                .foregroundStyle(T4.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .scaledFont(16)
                .foregroundStyle(T4.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func numbered(_ number: Int, _ text: String, symbol: String? = nil) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .scaledFont(13, weight: .bold)
                .foregroundStyle(.white)
                .frame(width: badge, height: badge)
                .background(T4.accentFill, in: Circle())
                .accessibilityHidden(true)
            Text(text)
                .scaledFont(15)
                .foregroundStyle(T4.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
            Spacer(minLength: 0)
            if let symbol {
                Image(systemName: symbol)
                    .scaledFont(20, weight: .medium)
                    .foregroundStyle(T4.ink)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 11)
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }
}

/// Lets one call site switch between two button styles.
struct AnyButtonStyle: ButtonStyle {
    private let make: (Configuration) -> AnyView

    init<S: ButtonStyle>(_ style: S) {
        make = { AnyView(style.makeBody(configuration: $0)) }
    }

    func makeBody(configuration: Configuration) -> some View {
        make(configuration)
    }
}
