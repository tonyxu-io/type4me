/// Whether to tell other apps, when our audio session ends, that they may
/// carry on. iOS passes that on even to an app the user paused, and many
/// start playing, so it is only for playback that our recording stopped.
struct OtherAudio {
    private var wasPlaying = false
    private var stoppedByUs = false

    /// Right before the session or the microphone starts.
    mutating func willStart(isPlaying: Bool) {
        wasPlaying = isPlaying
        if isPlaying { stoppedByUs = false }
    }

    /// Once started, and again right before the microphone closes.
    mutating func isRunning(isPlaying: Bool) {
        if isPlaying {
            stoppedByUs = false
        } else if wasPlaying {
            stoppedByUs = true
            wasPlaying = false
        }
    }

    /// Between recordings, silence is the user's own doing.
    mutating func didStop() {
        wasPlaying = false
    }

    /// The answer for a session that ends now; the next one starts afresh.
    mutating func shouldResume(isPlaying: Bool) -> Bool {
        defer { self = OtherAudio() }
        return stoppedByUs && !isPlaying
    }
}
