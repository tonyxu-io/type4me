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

/// Decides when the view has to be put back to the keyboard's height. The
/// system may hand it a container as tall as the screen, and may insist.
struct KeyboardHeightKeeper {
    /// Each correction can bring on another layout, so not without end.
    static let limit = 8

    private(set) var corrections = 0

    mutating func shouldCorrect(_ height: Double) -> Bool {
        guard corrections < Self.limit, KeyboardSighting.isWrongHeight(height) else { return false }
        corrections += 1
        return true
    }

    mutating func startOver() { corrections = 0 }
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
    /// In a window, but wholly outside its bounds.
    var isOffScreen = false
    /// The system has told of a text field, so an app is asking for a keyboard.
    var sawField = false
    /// How much longer than asked the wait before looking took.
    var overslept = 0.0
    /// How long the main thread took to answer.
    var mainThreadWait = 0.0

    static let expectedHeight = 268.0

    enum Cause: String, CaseIterable {
        case suspended, mainThreadBusy, neverAttached, attachedElsewhere, collapsed, oversized, offScreen, hidden, notTold, notFinished
    }

    /// The system's own heights differ by less, and even on its side the
    /// smallest phone is taller than this.
    private static let mostExtraHeight = 100.0

    static func isTooLow(_ height: Double) -> Bool { height < expectedHeight / 2 }
    static func isTooHigh(_ height: Double) -> Bool { height > expectedHeight + mostExtraHeight }
    static func isWrongHeight(_ height: Double) -> Bool { isTooLow(height) || isTooHigh(height) }

    static func isWrongSize(width: Double, height: Double) -> Bool {
        width < 1 || isWrongHeight(height)
    }

    /// By what can be seen, whether or not the system said that it appeared.
    var isShown: Bool {
        inWindow && isPrepared && !isHidden && !isOffScreen && !Self.isWrongSize(width: width, height: height)
    }

    /// The first that applies, as the later ones often follow from it.
    var cause: Cause {
        if overslept >= 1 { return .suspended }
        if mainThreadWait >= 0.5 { return .mainThreadBusy }
        if !inWindow { return hasSuperview || wasTold ? .attachedElsewhere : .neverAttached }
        if isHidden { return .hidden }
        if width < 1 || Self.isTooLow(height) { return .collapsed }
        if Self.isTooHigh(height) { return .oversized }
        if isOffScreen { return .offScreen }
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
        case .hidden:
            return L("在窗口里，但被隐藏或全透明", "in a window, but hidden or transparent")
        case .notTold:
            return L("在窗口里，但系统没有通知出现", "in a window, but the system never said that it appears")
        case .notFinished:
            return L("在窗口里且通知过，但出现动画没有结束", "in a window and announced, but it never finished appearing")
        }
    }

    /// The raw values too, in case the explanation is wrong.
    var details: String {
        "window \(inWindow ? 1 : 0), superview \(hasSuperview ? 1 : 0), told \(wasTold ? 1 : 0), prepared \(isPrepared ? 1 : 0), field \(sawField ? 1 : 0), hidden \(isHidden ? 1 : 0), off screen \(isOffScreen ? 1 : 0), size \(Int(width))×\(Int(height)) of \(Int(Self.expectedHeight)), window height \(Int(windowHeight)), rules [\(heightRules)], overslept \(Self.seconds(overslept)) s, main \(Self.seconds(mainThreadWait)) s"
    }

    private static func seconds(_ value: Double) -> String { String(format: "%.1f", value) }
}
