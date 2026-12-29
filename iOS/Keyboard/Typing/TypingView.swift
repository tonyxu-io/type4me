import SwiftUI
import UIKit

/// The typing layer: a 48 pt bar over four rows of keys. Everything else
/// (emoji, recording, all candidates, the assistant) takes their room, so the
/// keyboard never changes height.
struct TypingView: View {
    @ObservedObject var model: KeyboardModel
    let typing: TypingModel
    let keys: TypingKeys
    let width: CGFloat

    var body: some View {
        let recording = self.recording
        let plane = typing.plane(width: width, globe: model.needsGlobeKey, mic: mic, recording: recording)
        let covered = typing.panel != nil
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                if recording != .none {
                    RecordingPanel(model: model)
                        .frame(height: KeyboardMetrics.height - TypingMetrics.bottomRowHeight)
                } else if typing.face == .emoji {
                    EmojiPanel(model: model, typing: typing, width: width)
                        .frame(height: KeyboardMetrics.height - TypingMetrics.bottomRowHeight)
                } else {
                    TypingBar(model: model, typing: typing)
                        .frame(height: TypingMetrics.barHeight)
                }
                Spacer(minLength: 0)
            }
            // Never replaced, only given other keys: a finger holding the
            // mic must keep its touch when recording takes over the screen.
            KeyPlaneRepresentable(plane: plane, delegate: keys)
                .frame(width: plane.layout.size.width, height: plane.layout.size.height)
                .opacity(covered ? 0 : 1)
                .allowsHitTesting(!covered)
                .accessibilityHidden(covered)
            if let panel = typing.panel {
                Group {
                    switch panel {
                    case .candidates: AllCandidates(typing: typing, width: width)
                    default: AssistPanels(model: model, typing: typing, panel: panel)
                    }
                }
                .frame(height: TypingMetrics.keysHeight)
            }
        }
        .frame(width: width, height: KeyboardMetrics.height)
        // The system drops touches where a keyboard has drawn nothing, before
        // any `contentShape` is asked: see `KeyPlaneView`. Without this only
        // the strokes of a bare symbol, like the candidates' chevron, respond.
        .background(Color.white.opacity(0.001))
    }

    private var recording: KeyPlane.Recording {
        switch model.phase {
        case .idle: return .none
        case .recording(let locked): return locked ? .locked : (model.isCommand ? .commanding : .held)
        case .processing: return .processing
        }
    }

    private var mic: KeyPlane.MicState {
        model.hasFullAccess && model.micState != .needsApp ? .ready : .unavailable
    }
}
