import SwiftUI

/// Takes the place of the bar and the letters while the mic is on. The row
/// with the mic stays where it was, under the finger.
struct RecordingPanel: View {
    @ObservedObject var model: KeyboardModel

    private var isProcessing: Bool { model.phase == .processing }
    private var isLocked: Bool { model.phase == .recording(locked: true) }

    var body: some View {
        VStack(spacing: 0) {
            status
                .frame(height: TypingMetrics.barHeight)
            if model.shownText.isEmpty {
                waveform
                    .frame(height: 120)
            } else {
                transcript
                    .frame(height: 84)
                waveform
                    .frame(height: 36)
            }
            hints
                .frame(height: 42)
        }
    }

    private var status: some View {
        HStack(spacing: 12) {
            VoiceModePill(mode: model.voiceMode)
            Spacer(minLength: 0)
            if isProcessing {
                Text(model.processingLabel)
                    .foregroundStyle(Color(TypingColor.ink))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            } else if model.isPreparing {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(L("正在开麦…", "Starting mic…"))
                }
                .foregroundStyle(Color(TypingColor.secondary))
                .accessibilityElement(children: .combine)
            } else {
                let started = model.microphone.since ?? Date()
                HStack(spacing: 6) {
                    Circle().fill(Color(TypingColor.accentOnPlate)).frame(width: 8, height: 8)
                    TimelineView(.periodic(from: started, by: 1)) { context in
                        let seconds = max(0, Int(context.date.timeIntervalSince(started)))
                        Text(String(format: "%02d:%02d", seconds / 60, seconds % 60))
                            .monospacedDigit()
                    }
                    .font(.system(size: 15, weight: .semibold))
                }
                .foregroundStyle(Color(TypingColor.accentOnPlate))
                .accessibilityElement(children: .combine)
                .accessibilityLabel(L("录音中", "Recording"))
            }
        }
        .font(.system(size: 15, weight: .medium))
        .padding(.horizontal, 16)
    }

    private var transcript: some View {
        ScrollView {
            Text(words)
                .font(.system(size: 19))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
        }
        .defaultScrollAnchor(.bottom)
        .defaultScrollAnchor(.top, for: .alignment)
        .scrollEdgeEffectHidden(true, for: .all)
        .accessibilityAddTraits(.updatesFrequently)
    }

    /// Lighter where the service may still change its mind.
    private var words: AttributedString {
        var settled = AttributedString(isProcessing ? model.shownText : model.liveTranscript.settled)
        settled.foregroundColor = Color(TypingColor.ink)
        guard !isProcessing else { return settled }
        var changing = AttributedString(model.liveTranscript.changing)
        changing.foregroundColor = Color(TypingColor.secondary)
        return settled + changing
    }

    private var waveform: some View {
        Waveform(
            meter: model.meter, active: !isProcessing && !model.isPreparing,
            color: Color(TypingColor.voice)
        )
            .padding(.horizontal, 20)
            // Only this fades: the words and what letting go does stay readable.
            .opacity(model.isCancelling ? 0.4 : 1)
    }

    @ViewBuilder
    private var hints: some View {
        if model.isCancelling {
            CancelCapsule()
        } else if let note = model.captureNotice {
            hint(note)
        } else if isProcessing {
            Color.clear
        } else if isLocked {
            hint(model.isCommand
                ? L("说要写、回复或改什么 · 完成后先看预览", "Say what to write, reply or change · You'll see a preview")
                : model.cleanupTitle)
        } else {
            HStack {
                Label(L("左滑取消", "Slide to cancel"), systemImage: "arrow.left")
                Spacer()
                Text(model.isCommand
                    ? L("松手继续说命令", "Let go and keep talking")
                    : L("松手继续录音", "Let go to keep recording"))
            }
            .labelStyle(TightLabel())
            .font(.system(size: 13))
            .foregroundStyle(Color(TypingColor.secondary))
            .lineLimit(2)
            .padding(.horizontal, 16)
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(Color(TypingColor.secondary))
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
    }

    fileprivate struct TightLabel: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 4) {
                configuration.icon
                configuration.title
            }
        }
    }
}

/// What letting go does now. Solid, so that it reads over anything.
struct CancelCapsule: View {
    var body: some View {
        Label(L("松手取消", "Let go to cancel"), systemImage: "xmark")
            .labelStyle(RecordingPanel.TightLabel())
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .fixedSize()
            .padding(.horizontal, 16)
            .frame(height: 32)
            .background(Color(TypingColor.submit), in: Capsule())
    }
}

/// The last few seconds of the voice, newest at the right.
private struct Waveform: View {
    let meter: AudioLevelMeter
    let active: Bool
    let color: Color
    @State private var history = History()

    /// Not observed: the drawing reads it on its own clock.
    private final class History {
        private var levels: [Float] = []
        private var last = Date.distantPast

        func levels(at date: Date, adding level: Float, limit: Int) -> [Float] {
            if date.timeIntervalSince(last) >= 0.06 {
                last = date
                levels.append(level)
            }
            if levels.count > limit { levels.removeFirst(levels.count - limit) }
            return levels
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: !active)) { timeline in
            Canvas { context, size in
                let pitch: CGFloat = 6
                let count = Int(size.width / pitch)
                let levels = history.levels(at: timeline.date, adding: meter.current, limit: count)
                var bars = Path()
                for index in 0..<count {
                    let known = index - (count - levels.count)
                    let level = known >= 0 ? CGFloat(max(0, min(1, levels[known]))) : 0
                    let height = max(3, level * size.height * 0.85)
                    bars.addRoundedRect(
                        in: CGRect(x: CGFloat(index) * pitch, y: (size.height - height) / 2, width: 3, height: height),
                        cornerSize: CGSize(width: 1.5, height: 1.5)
                    )
                }
                context.fill(bars, with: .color(color.opacity(active ? 1 : 0.4)))
            }
        }
        .accessibilityHidden(true)
    }
}
