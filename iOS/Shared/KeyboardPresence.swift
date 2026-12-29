import Foundation

/// Whether the keyboard is on screen, by what the system has said and by what
/// can be seen. The two should agree; when the view is in a window and nobody
/// said so, the keyboard sets itself up. Free of UIKit so it can be tested.
struct KeyboardPresence {
    enum Step: Equatable {
        /// In a window without being set up. The system may still say so.
        case prepareUnlessTold
        /// Set up without being told, so its going isn't told either.
        case leave
    }

    private(set) var isPrepared = false
    /// The system said that the keyboard appears.
    private(set) var wasTold = false
    private(set) var inWindow = false
    private var isLeaving = false

    var isOverlooked: Bool { inWindow && !isPrepared && !isLeaving }

    /// The system says it appears. True if the keys are still to be set up:
    /// not again when the keyboard already did so itself, as something may
    /// have been typed since.
    mutating func willAppear() -> Bool {
        let isReady = isPrepared && !wasTold
        wasTold = true
        isLeaving = false
        isPrepared = true
        return !isReady
    }

    mutating func recovered() {
        isPrepared = true
    }

    mutating func willDisappear() {
        isPrepared = false
        wasTold = false
        isLeaving = true
    }

    /// The view went into a window or out of it.
    mutating func moved(toWindow: Bool) -> Step? {
        inWindow = toWindow
        // Also from one window straight into another, on its way out.
        isLeaving = false
        guard !toWindow else { return isOverlooked ? .prepareUnlessTold : nil }
        guard isPrepared, !wasTold else { return nil }
        isPrepared = false
        return .leave
    }
}

/// One of the keyboards the system has loaded in this process.
@MainActor
protocol StagedKeyboard: AnyObject {
    var presence: KeyboardPresence { get }
    /// Hidden by the system, though it may still be in a window.
    var isHidden: Bool { get }
    /// Both may be called again without anything having changed.
    func mountKeys()
    func unmountKeys()
    /// Its turn after another one left, though the system never announced it.
    func prepareIfOverlooked()
}

/// Sees to it that at most one keyboard in the process has its keys in view.
/// The system may load another one before it has taken the last one away, and
/// they are transparent, so the bars and keys of both would show at once.
@MainActor
final class KeyboardStage {
    static let shared = KeyboardStage()

    private struct Member { weak var keyboard: (any StagedKeyboard)? }

    /// Those that have had the stage, the latest last.
    private var members: [Member] = []
    private weak var owner: (any StagedKeyboard)?

    var keyboards: [any StagedKeyboard] { members.compactMap(\.keyboard) }

    func isTaken(from keyboard: any StagedKeyboard) -> Bool {
        owner.map { $0 !== keyboard } ?? false
    }

    /// Whether one that nobody announced has to wait for one that was, and is
    /// still there. One that left without a word, or that the system has
    /// hidden, holds nobody up.
    func turnsAway(_ keyboard: any StagedKeyboard) -> Bool {
        guard let owner, owner !== keyboard, !keyboard.presence.wasTold else { return false }
        let holds = owner.presence.wasTold && owner.presence.inWindow && !owner.isHidden
        if holds { remember(keyboard, asLatest: false) }
        return holds
    }

    /// The keys of all others go before its own come.
    func enter(_ keyboard: any StagedKeyboard) {
        remember(keyboard, asLatest: true)
        owner = keyboard
        for other in keyboards where other !== keyboard { other.unmountKeys() }
        keyboard.mountKeys()
    }

    /// Its keys stay while it slides away, unless another takes over. One that
    /// gave way and is still in its window gets them back, or it would be blank.
    func leave(_ keyboard: any StagedKeyboard) {
        guard owner === keyboard else { return }
        owner = nil
        handBack(from: keyboard)
    }

    /// Also when the last owner is gone without having left.
    func handBack(from leaving: (any StagedKeyboard)? = nil) {
        guard owner == nil else { return }
        let others = keyboards.reversed().filter { $0 !== leaving && $0.presence.inWindow && !$0.isHidden }
        if let next = others.first(where: { $0.presence.isPrepared }) {
            enter(next)
        } else {
            others.first { $0.presence.isOverlooked }?.prepareIfOverlooked()
        }
    }

    private func remember(_ keyboard: any StagedKeyboard, asLatest: Bool) {
        members.removeAll { $0.keyboard == nil || (asLatest && $0.keyboard === keyboard) }
        guard !members.contains(where: { $0.keyboard === keyboard }) else { return }
        members.insert(Member(keyboard: keyboard), at: asLatest ? members.endIndex : 0)
    }
}

/// Decides when the view has to be put back to the keyboard's height. The
/// system may hand it a container as tall as the screen, and may insist.
struct KeyboardHeightKeeper {
    /// Each correction can bring on another layout, so not without end.
    static let limit = 8
    private static let restoreLimit = 3

    private(set) var corrections = 0
    private var restores = 0
    var canRestore: Bool { restores < Self.restoreLimit }

    mutating func shouldCorrect(_ height: Double) -> Bool {
        guard corrections < Self.limit, KeyboardSighting.isWrongHeight(height) else { return false }
        corrections += 1
        return true
    }

    /// A fresh layout can itself ask for another restore. Bound the whole
    /// appearance, not just one run of the retry task.
    mutating func beginRestore(for seen: KeyboardSighting) -> Bool {
        guard canRestore, seen.isPrepared, seen.inWindow,
              KeyboardSighting.isWrongSize(width: seen.width, height: seen.height) else { return false }
        restores += 1
        corrections = 0
        return true
    }

    mutating func startOver() { self = Self() }
}

/// Looks after a keyboard on every appearance, not only the first, until it
/// is where it should be. A few times only: what helps does so at once.
struct KeyboardWatchdog {
    enum Step: Equatable {
        case shown
        /// Try to put it right.
        case recover(isFirst: Bool)
        case recovered(tries: Int)
        case giveUp
    }

    /// Seconds before each look. The first leaves the system time to finish.
    static let waits = [0.5, 0.5, 1, 2]

    private var looks = 0
    private var tries = 0

    /// nil once it has looked for the last time.
    var wait: Double? { looks < Self.waits.count ? Self.waits[looks] : nil }

    mutating func looked(isShown: Bool) -> Step {
        looks += 1
        if isShown {
            defer { tries = 0 }
            return tries > 0 ? .recovered(tries: tries) : .shown
        }
        guard wait != nil else { return .giveUp }
        tries += 1
        return .recover(isFirst: tries == 1)
    }
}

/// What can be seen of a keyboard that should be on screen by now, and why it
/// may not be.
struct KeyboardSighting: Equatable {
    var inWindow = false
    /// In some view, though not necessarily in a window.
    var hasSuperview = false
    var wasTold = false
    /// The keys are there and set up for this appearance.
    var isPrepared = false
    var width = 0.0
    var height = 0.0
    var windowHeight = 0.0
    /// What sets the view's height, as "height@priority".
    var heightRules = ""
    /// This view or one around it is hidden or fully transparent.
    var isHidden = false
    /// How much of it lies within its window's bounds, from 0 to 1.
    var visible = 1.0
    /// How many of a few keys a touch would get to, as "3/3". Empty when no
    /// keys are there to ask, as in a panel.
    var reachableKeys = ""
    /// How many sets of keys all keyboards of this process have in windows.
    /// More than one would show through each other.
    var roots = 0
    /// Where the view begins in its window.
    var top = 0.0
    /// The system has told of a text field, so an app is asking for a keyboard.
    var sawField = false
    /// The text field can be told from others. Not always so before the system
    /// says that the keyboard appears.
    var hasDocument = false
    /// How much longer than asked the wait before looking took.
    var overslept = 0.0
    /// How long the main thread took to answer.
    var mainThreadWait = 0.0

    static let expectedHeight = 268.0

    enum Cause: String, CaseIterable {
        case suspended, mainThreadBusy, neverAttached, attachedElsewhere, collapsed, oversized, offScreen, clipped, hidden, notTold, notFinished
    }

    /// The system's own heights differ by less, and even on its side the
    /// smallest phone is taller than this.
    private static let mostExtraHeight = 100.0
    /// The narrowest iPhone is 320 points wide.
    private static let leastWidth = 300.0
    /// The bottom row alone is a fifth of the height.
    private static let leastVisible = 0.9

    static func isTooLow(_ height: Double) -> Bool { height < expectedHeight / 2 }
    static func isTooHigh(_ height: Double) -> Bool { height > expectedHeight + mostExtraHeight }
    static func isWrongHeight(_ height: Double) -> Bool { isTooLow(height) || isTooHigh(height) }

    static func isWrongSize(width: Double, height: Double) -> Bool {
        width < leastWidth || isWrongHeight(height)
    }

    private var isOffScreen: Bool { visible <= 0 }

    /// By what can be seen, whether or not the system said that it appeared.
    /// Only a touch proves that it can be used; see `KeyboardTimeline`.
    var isShown: Bool {
        inWindow && isPrepared && !isHidden && visible >= Self.leastVisible && !Self.isWrongSize(width: width, height: height)
    }

    /// The first that applies, as the later ones often follow from it.
    var cause: Cause {
        if overslept >= 1 { return .suspended }
        if mainThreadWait >= 0.5 { return .mainThreadBusy }
        if !inWindow { return hasSuperview || wasTold ? .attachedElsewhere : .neverAttached }
        if isHidden { return .hidden }
        if width < Self.leastWidth || Self.isTooLow(height) { return .collapsed }
        if Self.isTooHigh(height) { return .oversized }
        if isOffScreen { return .offScreen }
        if visible < Self.leastVisible { return .clipped }
        return wasTold ? .notFinished : .notTold
    }

    var explanation: String {
        switch cause {
        case .suspended:
            return L("进程被系统挂起过，多停了 \(Self.seconds(overslept)) s", "the process was suspended for \(Self.seconds(overslept)) s")
        case .mainThreadBusy:
            return L("主线程卡了 \(Self.seconds(mainThreadWait)) s", "the main thread was stuck for \(Self.seconds(mainThreadWait)) s")
        case .neverAttached:
            return sawField
                ? L("系统给了输入框，但没有把键盘视图放进窗口", "the system told of a text field but never put the view in a window")
                : L("系统没有把键盘视图放进窗口，也没给输入框，可能只是预加载", "the system never put the view in a window nor told of a text field; it may only have loaded ahead")
        case .attachedElsewhere:
            return L("系统开始显示了，但视图还不在窗口里", "the system began to show it, but the view is not in a window")
        case .collapsed:
            return L("在窗口里，但尺寸太小", "in a window, but too small")
        case .oversized:
            return L("在窗口里，但高度不对，像是占满了全屏", "in a window, but far too tall, as if it filled the screen")
        case .offScreen:
            return L("在窗口里，尺寸也对，但位置在窗口外面", "in a window at the right size, but outside its bounds")
        case .clipped:
            return L("在窗口里，尺寸也对，但只露出 \(Int(visible * 100))%", "in a window at the right size, but only \(Int(visible * 100))% of it is within its bounds")
        case .hidden:
            return L("在窗口里，但被隐藏或全透明", "in a window, but hidden or transparent")
        case .notTold:
            return L("在窗口里，但系统没有通知出现", "in a window, but the system never said that it appears")
        case .notFinished:
            return L("在窗口里且通知过，但出现动画没有结束", "in a window and announced, but it never finished appearing")
        }
    }

    var place: String { "\(Int(width))×\(Int(height)), y \(Int(top)), window height \(Int(windowHeight))" }

    /// The raw values too, in case the explanation is wrong.
    var details: String {
        "window \(inWindow ? 1 : 0), superview \(hasSuperview ? 1 : 0), told \(wasTold ? 1 : 0), prepared \(isPrepared ? 1 : 0), field \(sawField ? 1 : 0), document \(hasDocument ? 1 : 0), hidden \(isHidden ? 1 : 0), visible \(Int(visible * 100))%, keys \(reachableKeys.isEmpty ? "-" : reachableKeys), roots \(roots), y \(Int(top)), size \(Int(width))×\(Int(height)) of \(Int(Self.expectedHeight)), window height \(Int(windowHeight)), rules [\(heightRules)], overslept \(Self.seconds(overslept)) s, main \(Self.seconds(mainThreadWait)) s"
    }

    private static func seconds(_ value: Double) -> String { String(format: "%.1f", value) }
}

/// How far one appearance got. That the view looks right doesn't prove that
/// the keyboard can be used; a touch does, and the app telling of a change
/// after a key shows that the text arrived.
struct KeyboardTimeline {
    enum Step: Int, CaseIterable {
        case loaded, attached, prepared, laidOut, visible, fieldKnown, touched, typed, answered

        var name: String {
            switch self {
            case .loaded: L("加载", "loaded")
            case .attached: L("进入窗口", "in a window")
            case .prepared: L("开始准备", "setting up")
            case .laidOut: L("按键就位", "keys in place")
            case .visible: L("看上去已显示", "looks shown")
            case .fieldKnown: L("输入框已知", "field known")
            case .touched: L("第一次触摸", "first touch")
            case .typed: L("第一次改字", "first edit")
            case .answered: L("App 有回应", "app answered")
            }
        }
    }

    private var start: ContinuousClock.Instant?
    private var times: [Step: Duration] = [:]
    var tries = 0

    /// The time since the first step, the first time only.
    @discardableResult
    mutating func reached(_ step: Step, at now: ContinuousClock.Instant = .now) -> Duration? {
        // The app also tells of changes that aren't the keyboard's.
        guard times[step] == nil, step != .answered || times[.typed] != nil else { return nil }
        let start = start ?? now
        self.start = start
        let time = start.duration(to: now)
        times[step] = time
        return time
    }

    func has(_ step: Step) -> Bool { times[step] != nil }

    /// Loading ahead is no appearance, nor is being put in a window for less
    /// time than setting up takes.
    var isAppearance: Bool { has(.prepared) }

    var summary: String {
        let missing = Step.allCases.filter { !has($0) && $0 != .loaded }.map(\.name)
        return times.sorted { ($0.value, $0.key.rawValue) < ($1.value, $1.key.rawValue) }
            .map { "\($0.key.name) +\(Int($0.value / .milliseconds(1))) ms" }
            .joined(separator: L("，", ", "))
            + (missing.isEmpty ? "" : L("；没有：", "; never: ") + missing.joined(separator: L("、", ", ")))
            + (tries > 0 ? L("；恢复过 \(tries) 次", "; recovery tries: \(tries)") : "")
    }
}
