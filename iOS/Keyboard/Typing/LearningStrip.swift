import SwiftUI

/// In place of the bar: what to do about one word, then what was done, with a
/// way back. Not a menu: those are cut off at the keyboard's edge.
struct LearningStrip: View {
    let prompt: LearningPrompt
    let typing: TypingModel
    @Environment(\.accessibilityVoiceOverEnabled) private var speaks

    var body: some View {
        HStack(spacing: 0) {
            content
            Button { typing.closeLearning() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(TypingColor.secondary))
                    .frame(width: 44, height: TypingMetrics.barHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(KeyPressStyle(feedback: .modifier))
            .accessibilityLabel(L("返回候选", "Back to the words"))
            .accessibilityIdentifier("typing.learning.close")
        }
        .padding(.leading, 12)
        .frame(height: TypingMetrics.barHeight)
        // Solid, and there at once: over glass or halfway through a fade the
        // words can't be read.
        .background {
            RoundedRectangle(cornerRadius: TypingMetrics.panelRadius, style: .continuous).fill(KB.background).padding(.horizontal, 4).padding(.vertical, 2)
        }
        .transition(.identity)
        .accessibilityElement(children: .contain)
        .onAppear(perform: announce)
        .onChange(of: prompt) { _, _ in announce() }
        .task(id: prompt) {
            // Someone listening needs longer than a glance.
            guard !isChoosing, !speaks else { return }
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            typing.closeLearning()
        }
    }

    private var isChoosing: Bool {
        if case .choosing = prompt.step { return true }
        return false
    }

    @ViewBuilder
    private var content: some View {
        switch prompt.step {
        case let .choosing(actions):
            VStack(alignment: .leading, spacing: 0) {
                Text(prompt.phrase)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color(TypingColor.ink))
                if let learned = Self.learned(actions, besides: prompt.phrase) {
                    Text(L("最近学到：\(learned)", "Last learned: \(learned)"))
                        .font(.system(size: 12))
                        .foregroundStyle(Color(TypingColor.secondary))
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, 6)
            // All of them fit, so nothing scrolls here: a scroll view at the
            // keyboard's top edge gets the system's blur over it.
            ForEach(actions, id: \.self) { action in
                chip(Self.title(action)) { typing.perform(action) }
                    .accessibilityHint(Self.hint(action))
            }
        case let .done(action):
            message(Self.result(action, prompt.phrase))
            if action.canRevert {
                chip(L("撤销", "Undo")) { typing.revertLearning() }
                    .accessibilityIdentifier("typing.learning.undo")
            }
        case .failed:
            message(Self.failure)
        }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(Color(TypingColor.ink))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .medium))
                .lineLimit(1)
                .foregroundStyle(Color(TypingColor.ink))
                .fixedSize()
                .padding(.horizontal, 10)
                .frame(minWidth: 44)
                .frame(height: 32)
                .surface(TypingColor.key, in: Capsule())
                .padding(.horizontal, 3)
                .frame(height: TypingMetrics.barHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(KeyPressStyle(feedback: .modifier))
    }

    private func announce() {
        let text: String
        switch prompt.step {
        case .choosing: text = L("处理「\(prompt.phrase)」", "Options for “\(prompt.phrase)”")
        case let .done(action): text = Self.result(action, prompt.phrase)
        case .failed: text = Self.failure
        }
        AccessibilityNotification.Announcement(text).post()
    }

    // MARK: - Words

    /// What Undo would take back, when that isn't the word that was held.
    private static func learned(_ actions: [LearningAction], besides phrase: String) -> String? {
        for case let .undo(learned) in actions where learned != phrase { return short(learned) }
        return nil
    }

    private static func title(_ action: LearningAction) -> String {
        switch action {
        case .undo: L("撤销", "Undo")
        case .forget: L("忘记", "Forget")
        case .block: L("屏蔽", "Block")
        }
    }

    private static func hint(_ action: LearningAction) -> String {
        switch action {
        case let .undo(phrase): L("撤销最近学到的「\(phrase)」，之前学到的保留", "Takes back learning “\(phrase)” the last time; what was learned before stays")
        case .forget: L("删除学习记录，不再默认推荐，打字时仍在候选里", "Deletes what was learned and stops recommending it by default; still a candidate as you type")
        case .block: L("删除学习记录，以后不再出现", "Deletes what was learned and never offers it again")
        }
    }

    private static func result(_ action: LearningAction, _ phrase: String) -> String {
        switch action {
        case let .undo(phrase): L("已撤销最近学到的「\(short(phrase))」", "Unlearned “\(short(phrase))”")
        case .forget: L("已忘记「\(short(phrase))」", "Forgot “\(short(phrase))”")
        case .block: L("以后不再出现「\(short(phrase))」", "“\(short(phrase))” is blocked")
        }
    }

    private static var failure: String { L("现在改不了，请稍后再试", "Couldn't change it. Try again soon.") }

    private static func short(_ text: String) -> String { text.count > 8 ? text.prefix(7) + "…" : text }
}

extension View {
    /// Holding a word asks what to do about it. VoiceOver has an action for it.
    func decidesOnHold(_ typing: TypingModel, ask: @escaping (_ isTouch: Bool) -> Bool) -> some View {
        simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in
            if ask(true) { KeyFeedback.play(.modifier) }
        })
        .accessibilityActions {
            if typing.mayDecide {
                Button(L("删除记录或屏蔽", "Forget or block")) { _ = ask(false) }
            }
        }
    }
}
