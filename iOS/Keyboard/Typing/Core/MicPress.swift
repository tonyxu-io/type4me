import CoreGraphics
import Foundation

/// What a recording is for.
enum VoiceMode: CaseIterable {
    /// The words go into the field.
    case dictation
    /// The words say what to write, and the result is shown before it goes in.
    case command
}

/// One finger on the mic. Recording starts as it comes down, so that nothing
/// said is lost; how long it stays down only decides what the recording is for.
struct MicPress: Equatable {
    static let holdTime: TimeInterval = 0.35
    static let cancelDistance: CGFloat = 70

    enum Release: Equatable {
        /// Recording goes on without the finger.
        case record(VoiceMode)
        case cancel
    }

    private(set) var mode = VoiceMode.dictation
    /// The finger is where letting go drops the recording.
    private(set) var isCancelling = false

    /// True the one time this turns the press into a command.
    mutating func hold(for held: TimeInterval) -> Bool {
        guard mode == .dictation, held >= Self.holdTime else { return false }
        mode = .command
        return true
    }

    /// True when the finger entered or left the place that cancels.
    mutating func move(by dx: CGFloat) -> Bool {
        let cancels = dx <= -Self.cancelDistance
        guard cancels != isCancelling else { return false }
        isCancelling = cancels
        return true
    }

    /// A busy main thread can let go of the finger before its timer is heard,
    /// so the time counts here as well.
    mutating func release(after held: TimeInterval) -> Release {
        if isCancelling { return .cancel }
        _ = hold(for: held)
        return .record(mode)
    }
}
