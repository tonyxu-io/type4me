import Foundation

/// Whether the microphone of a run hears yet. A press starts the run at once,
/// but opening the microphone takes a moment, and what is said until then is
/// lost: so the keyboard says when it is ready.
struct MicrophoneReadiness: Equatable {
    enum Source {
        case keyboard
        case app
        /// The app carries on after the keyboard's microphone failed. Its
        /// state already said "recording" before, so only sound counts.
        case takeOver
    }

    private(set) var source = Source.app
    private(set) var isOpen = false
    /// When it first heard in this run. nil means there can't be any text.
    private(set) var since: Date?

    mutating func begin(_ source: Source) {
        if source != .takeOver { since = nil }
        self.source = source
        isOpen = false
    }

    mutating func keyboardOpened(at date: Date = Date()) {
        if source == .keyboard { open(at: date) }
    }

    /// The app is recording this run, at this level.
    mutating func appRecords(level: Float, at date: Date = Date()) {
        switch source {
        case .keyboard: break
        case .app: open(at: date)
        case .takeOver: if level > 0 { open(at: date) }
        }
    }

    private mutating func open(at date: Date) {
        guard !isOpen else { return }
        isOpen = true
        since = since ?? date
    }
}
