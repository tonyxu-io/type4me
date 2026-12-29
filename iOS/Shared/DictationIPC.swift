import Foundation

// The keyboard process cannot open the microphone, so every dictation runs in
// the app while it sits in the background. The two processes talk through files in the App
// Group container, with Darwin notifications as the doorbell:
//
//   keyboard ── command file + "command" ──▶ app
//   keyboard ◀──── state.json + "state" ──── app
//
// With the experimental in-keyboard recording on, a web view in the keyboard
// records and the keyboard recognizes, processes and inserts by itself; the
// app needn't run. What it did waits for the app in `KeyboardInbox`. Only
// when recognition fails, or the keyboard has no copy of the setup, does the
// audio go to the app, if its session is on:
//
//   keyboard ── audio files + "audio" ──▶ app      (KeyboardAudio.swift)
//
// A Darwin notification carries no payload and is only delivered to a process
// that is running, which is exactly the liveness test the keyboard needs: if a
// ping gets no answer, the app is not in the background and the keyboard has
// to open it.

/// Darwin notifications reach every app on the iPhone, so the names carry the
/// App Group: another copy of the app must not answer this one's keyboard.
enum DarwinName {
    static let command = SharedContainer.appGroupID + ".command"
    static let state = SharedContainer.appGroupID + ".state"
    static let audio = SharedContainer.appGroupID + ".audio"
    /// Something new in `KeyboardInbox`.
    static let inbox = SharedContainer.appGroupID + ".inbox"
    static let keyboardAppeared = SharedContainer.appGroupID + ".keyboardAppeared"
}

struct KeyboardCommand: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        /// Begin recording for `requestID`.
        case start
        /// Stop recording and deliver the text.
        case stop
        /// Drop the recording without output.
        case cancel
        /// The keyboard's own recording broke off: carry `requestID` on
        /// with the app's microphone.
        case takeOver
        /// The mic was held: what `requestID` records is a command. The words
        /// come back as they were said and stay out of the history.
        case command
        /// Are you there? The app answers with a state write carrying `pongFor`.
        case ping
        /// The keyboard reports what it did with the text for `requestID`.
        case delivered
        /// Add `hotword` to the vocabulary; answered with `rememberedHotword`.
        case rememberHotword
    }

    enum Delivery: String, Codable, Sendable {
        case inserted
        /// Copied by the user, from the review of what wasn't inserted.
        case copied
        /// The text field changed while processing; the user decides.
        case pending

        /// `HistoryEntry.Delivery` is synced, so it gets no new case that an
        /// older version couldn't read.
        var outcome: HistoryEntry.Delivery {
            switch self {
            case .inserted: return .inserted
            case .copied: return .copied
            case .pending: return .failed
            }
        }
    }

    var id = UUID()
    var kind: Kind
    var requestID: UUID?
    var mode: DictationMode?
    /// On start: the language the keyboard was typing in. nil when it showed
    /// no language key; the speech service's own setting then applies.
    var language: InputLanguage?
    var delivery: Delivery?
    /// Intelli Sense only, on start and again on stop: what the keyboard
    /// can see of the text field.
    var field: FieldContext?
    /// On start: correct this selection instead of dictating.
    var correction: CorrectionRequest?
    /// On start: as `command`, when that is known already.
    var isCommand: Bool?
    /// On start: the keyboard records and sends the audio; leave the
    /// microphone closed.
    var audioFromKeyboard: Bool?
    /// On start: the recording is already complete, sent again because the
    /// keyboard couldn't recognize it.
    var replaysAudio: Bool?
    var hotword: String?
    var sentAt = Date()
}

/// The part of the text field a keyboard can see. iOS doesn't tell a
/// keyboard which app it's in, so the field's own traits stand in for it.
struct FieldContext: Codable, Equatable, Sendable {
    /// Up to `beforeLimit` characters before the cursor and `afterLimit`
    /// after it, the same window the Mac reads; empty when reading context
    /// is off or the field looks sensitive.
    var before = ""
    var after = ""
    /// `UIKeyboardType`, `UIReturnKeyType` and `UITextContentType` raw values.
    var keyboardType = 0
    var returnKeyType = 0
    var textContentType: String?
    /// Passwords, one-time codes, card numbers and the like.
    var isSensitive = false

    static let beforeLimit = 300
    static let afterLimit = 100
}

struct DictationState: Codable, Equatable, Sendable {
    enum Phase: String, Codable, Sendable {
        case idle
        case recording
        case processing
        case done
        case failed
    }

    /// Changes on every app launch; lets the keyboard notice a restart.
    var instanceID: UUID
    var sessionActive: Bool
    var sessionExpiresAt: Date?
    var phase: Phase = .idle
    var requestID: UUID?
    var isStreaming: Bool?
    var mode: DictationMode?
    var liveText = ""
    var finalText: String?
    /// What was said, when `finalText` is something else; undo offers it.
    var spokenText: String?
    /// The history entry `finalText` went into.
    var historyID: UUID?
    /// A finished correction, in place of `finalText`.
    var correction: CorrectionOutcome?
    var errorMessage: String?
    /// The app could not open the microphone from the background; the keyboard
    /// should bring the app forward once so it can.
    var needsForeground = false
    /// 0…1 input level for the waveform while recording.
    var level: Float = 0
    var pongFor: UUID?
    var rememberedHotword: String?
    var updatedAt = Date()
}

enum DictationChannel {
    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }()

    private static var queue: CommandQueue? { SharedContainer.commandsDirectory.map(CommandQueue.init) }

    // MARK: Keyboard side

    @discardableResult
    static func send(_ command: KeyboardCommand, notify: Bool = true) -> Bool {
        guard let queue, queue.add(command) else { return false }
        if notify { DarwinNotifier.post(DarwinName.command) }
        return true
    }

    /// In order, so an older ping never takes the place of a newer one.
    private static let pings = DispatchQueue(label: "com.type4me.pings", qos: .userInitiated)

    /// Asks whether the app is there and clears what it left to expire. Sent
    /// on every appearance, so not from the caller's thread.
    static func ping(_ command: KeyboardCommand) async {
        await withCheckedContinuation { sent in
            pings.async {
                send(command)
                sent.resume()
                guard let swept = queue?.sweep(), swept > 0 else { return }
                SharedLog.add(L("清掉 App 没来得及收的过期指令 \(swept) 条", "Cleared \(swept) expired commands the app never took"))
            }
        }
    }

    static func readState() -> DictationState? {
        guard let file = SharedContainer.stateFile,
              let data = try? Data(contentsOf: file)
        else { return nil }
        return try? decoder.decode(DictationState.self, from: data)
    }

    // MARK: App side

    static func drainCommands() -> CommandQueue.Drained { queue?.drain() ?? CommandQueue.Drained() }

    static func write(_ state: DictationState) {
        guard let file = SharedContainer.stateFile,
              let data = try? encoder.encode(state)
        else { return }
        try? data.write(to: file, options: .atomic)
        DarwinNotifier.post(DarwinName.state)
    }
}

/// Thin wrapper over the Darwin notify center with closure observers.
final class DarwinNotifier {
    static let shared = DarwinNotifier()

    private var handlers: [String: [() -> Void]] = [:]
    private let lock = NSLock()

    static func post(_ name: String) {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(name as CFString),
            nil, nil, true
        )
    }

    /// Handlers run on the main queue.
    func observe(_ name: String, handler: @escaping () -> Void) {
        lock.lock()
        let isFirst = handlers[name] == nil
        handlers[name, default: []].append(handler)
        lock.unlock()
        guard isFirst else { return }
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            { _, observer, name, _, _ in
                guard let observer, let name else { return }
                let notifier = Unmanaged<DarwinNotifier>.fromOpaque(observer).takeUnretainedValue()
                notifier.fire(name.rawValue as String)
            },
            name as CFString,
            nil,
            .deliverImmediately
        )
    }

    func removeAll() {
        lock.lock()
        handlers.removeAll()
        lock.unlock()
        CFNotificationCenterRemoveEveryObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque()
        )
    }

    private func fire(_ name: String) {
        lock.lock()
        let current = handlers[name] ?? []
        lock.unlock()
        DispatchQueue.main.async {
            current.forEach { $0() }
        }
    }
}
