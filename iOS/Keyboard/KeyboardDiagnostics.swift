import Foundation
import os

/// What the keyboard writes to the shared diagnostics log during the test
/// period. Never the dictated text itself: lengths, phases and ids only.
///
/// iOS puts the previous keyboard back when an extension dies, with no
/// callback, so a recording leaves a marker in the App Group with a
/// heartbeat, cleared once the recording ends. A keyboard that starts and
/// finds the marker knows the last one went away mid-recording and logs
/// how long ago, and how much memory it had then. Coming up leaves one too,
/// from loading until the keyboard is on screen, with the step it got to.
@MainActor
enum KeyboardDiagnostics {
    private static let markerKey = "keyboardDiagnosticsRecording"
    private nonisolated static let pid = ProcessInfo.processInfo.processIdentifier
    /// Set by the first controller in this process.
    private static var processStarted = false
    private static var heartbeat: Task<Void, Never>?

    private static let heartbeatInterval: Duration = .seconds(2)
    /// One heartbeat in this many also writes the memory to the log.
    private static let memoryLogEvery = 5

    static func log(_ text: String) {
        SharedLog.add(text)
    }

    /// The first characters of an id, enough to match lines up.
    static func short(_ id: UUID?) -> String {
        id.map { String($0.uuidString.prefix(8)) } ?? "-"
    }

    // MARK: Controller lifecycle

    /// `look` and `recover` are used when the keyboard is slow to appear.
    /// `look` gives nil once the controller is gone.
    static func controllerLoaded(_ instance: String, fullAccess: Bool, size: CGSize, look: @escaping @MainActor () -> KeyboardSighting?, recover: @escaping @MainActor () -> Void) {
        let fresh = !processStarted
        processStarted = true
        log(L(
            "键盘#\(instance) 加载（进程 \(pid)\(fresh ? "，新进程" : "，复用进程")，完全访问\(fullAccess ? "开" : "关")，尺寸 \(text(size))，\(SharedLog.memorySummary)）",
            "Keyboard #\(instance) loaded (process \(pid)\(fresh ? ", new process" : ", reused process"), full access \(fullAccess ? "on" : "off"), size \(text(size)), \(SharedLog.memorySummary))"
        ))
        checkUnfinishedRecording()
        checkUnfinishedAppearance()
        reached(.loaded, instance, logs: false)
        watch(instance, again: false, look: look, recover: recover)
    }

    // MARK: Appearing

    /// Off the main thread, as every step before the first frame leaves a
    /// marker. One queue, so that they are written and cleared in order.
    private nonisolated static let markers = DispatchQueue(label: "com.type4me.markers", qos: .userInitiated)
    private nonisolated static let appearingKey = "keyboardDiagnosticsAppearing"

    private struct Appearance: Codable {
        var pid: Int32
        var instance: String
        /// Missing in one left by an earlier version.
        var stage: Stage?
        var at: Date
        var footprintMB: Double?
        var availableMB: Double
        /// Missing in one left by an earlier version.
        var attached: Bool?
        var sawField: Bool?
    }

    /// The steps from loading to the first frame, in order.
    enum Stage: String, Codable {
        case loaded, appearing, built, settingsRead, fieldRead, laidOut

        var name: String {
            switch self {
            case .loaded: return L("加载完，等系统显示", "loaded, waiting for the system to show it")
            case .appearing: return L("出现", "appearing")
            case .built: return L("界面已建好", "views built")
            case .settingsRead: return L("设置已读", "settings read")
            case .fieldRead: return L("输入框已读", "field read")
            case .laidOut: return L("按键已就位", "keys in place")
            }
        }
    }

    /// Where each keyboard that isn't on screen yet has got to, and since
    /// when. Read off the main thread, which may be what is stuck.
    private nonisolated static let progress = OSAllocatedUnfairLock<[String: Progress]>(initialState: [:])
    private nonisolated static let slowAfter: Duration = .seconds(2)
    private nonisolated static let lookAgainAfter: Duration = .seconds(3)

    private struct Progress {
        var stage: Stage
        var since: ContinuousClock.Instant
        var loadedAt: ContinuousClock.Instant
        var attached = false
        var sawField = false
    }

    static func reached(_ stage: Stage, _ instance: String, detail: String? = nil, logs: Bool = true) {
        let now = ContinuousClock.now
        let (last, current) = progress.withLock { progress in
            let last = progress[instance]
            var current = last ?? Progress(stage: stage, since: now, loadedAt: now)
            current.stage = stage
            current.since = now
            progress[instance] = current
            return (last, current)
        }
        leaveMarker(instance, current)
        guard logs else { return }
        let time = last.map { " +\(milliseconds($0.since.duration(to: .now))) ms" } ?? ""
        log(L("键盘#\(instance) \(stage.name)\(time)", "Keyboard #\(instance) \(stage.name)\(time)") + (detail.map { " (\($0))" } ?? ""))
    }

    private static func leaveMarker(_ instance: String, _ progress: Progress) {
        let appearance = Appearance(
            pid: pid, instance: instance, stage: progress.stage, at: Date(),
            footprintMB: SharedLog.footprintMB, availableMB: SharedLog.availableMB,
            attached: progress.attached, sawField: progress.sawField
        )
        markers.async { SharedContainer.defaults?.set(try? JSONEncoder().encode(appearance), forKey: appearingKey) }
    }

    private static func update(_ instance: String, _ change: @Sendable (inout Progress) -> Void) {
        let current = progress.withLock { progress in
            if var current = progress[instance] {
                change(&current)
                progress[instance] = current
            }
            return progress[instance]
        }
        if let current { leaveMarker(instance, current) }
    }

    /// `found` is the size before it was put right, just ahead of the window.
    static func attached(_ instance: String, told: Bool, found: CGSize, size: CGSize, window: CGSize, top: Double) {
        update(instance) { $0.attached = true }
        let isPutRight = found != size
        log(L(
            "键盘#\(instance) 进入窗口（键盘 \(text(size))\(isPutRight ? "，进入前是 \(text(found))" : "")，窗口 \(text(window))，顶边 y \(Int(top))，\(told ? "系统已通知出现" : "系统还没通知出现")）",
            "Keyboard #\(instance) is in a window (keyboard \(text(size))\(isPutRight ? ", \(text(found)) before it went in" : ""), window \(text(window)), top at y \(Int(top)), \(told ? "announced" : "not announced yet"))"
        ))
    }

    /// Before the keyboard is on screen, a text field means that an app asked
    /// for it.
    static func sawField(_ instance: String) {
        guard progress.withLock({ $0[instance]?.sawField }) == false else { return }
        update(instance) { $0.sawField = true }
        log(L("键盘#\(instance) 收到输入框", "Keyboard #\(instance) was told of a text field"))
    }

    static func overlooked(_ instance: String, hasDocument: Bool) {
        log(L("⚠️ 键盘#\(instance) 已在窗口里但系统没有通知出现，自己补上准备（\(hasDocument ? "有文档" : "还没有文档")）", "⚠️ Keyboard #\(instance) is in a window without the system saying so; setting itself up (\(hasDocument ? "has a document" : "no document yet"))"))
    }

    static func gaveWay(_ instance: String) {
        log(L("键盘#\(instance) 让给另一个键盘，按键界面已移除", "Keyboard #\(instance) gave way to another one; its keys were removed"))
    }

    static func turnedAway(_ instance: String) {
        log(L("⚠️ 键盘#\(instance) 在窗口里但系统没有通知，另一个键盘正在显示，先不建按键", "⚠️ Keyboard #\(instance) is in a window unannounced while another one is showing; not setting up its keys"))
    }

    static func heightCorrected(_ instance: String, from old: CGSize, to new: CGSize) {
        log(L(
            "⚠️ 键盘#\(instance) 布局时系统给的尺寸是 \(text(old))，改回 \(text(new))",
            "⚠️ Keyboard #\(instance) was given \(text(old)) by the system during layout; put back to \(text(new))"
        ))
    }

    static func heightRestored(_ instance: String, from old: CGSize, to new: CGSize, rules: String) {
        log(L(
            "⚠️ 键盘#\(instance) 尺寸不对（\(text(old))），重设高度后 \(text(new))（高度约束 \(rules)）",
            "⚠️ Keyboard #\(instance) had the wrong size (\(text(old))); \(text(new)) after setting the height again (height rules \(rules))"
        ))
    }

    private static func text(_ size: CGSize) -> String { "\(Int(size.width))×\(Int(size.height))" }

    /// Says where a keyboard that is slow to appear has stopped and why, does
    /// what can be done and says whether that helped. With only the first of
    /// these lines, the main thread never answered or the process stopped.
    static func watch(_ instance: String, again: Bool, look: @escaping @MainActor () -> KeyboardSighting?, recover: @escaping @MainActor () -> Void) {
        let start = ContinuousClock.now
        // By now the same keyboard may have gone and be coming up once more.
        guard let watched = progress.withLock({ $0[instance]?.loadedAt }) else { return }
        Task.detached(priority: .utility) {
            try? await Task.sleep(for: slowAfter)
            let overslept = start.duration(to: .now) - slowAfter
            guard let last = progress.withLock({ $0[instance] }), last.loadedAt == watched else { return }
            SharedLog.add(L("⚠️ 键盘#\(instance) \(again ? "再次出现" : "加载") 2 秒后还没显示，停在“\(last.stage.name)”", "⚠️ Keyboard #\(instance) isn't on screen 2 s after \(again ? "coming back" : "loading"); last step: \(last.stage.name)"))
            let asked = ContinuousClock.now
            guard var seen = await look() else { return }
            seen.overslept = overslept / .seconds(1)
            seen.mainThreadWait = asked.duration(to: .now) / .seconds(1)
            SharedLog.add(L("⚠️ 键盘#\(instance) 没显示的原因：\(seen.explanation)（\(seen.details)）", "⚠️ Keyboard #\(instance) isn't on screen because \(seen.explanation) (\(seen.details))"))
            await recover()
            try? await Task.sleep(for: lookAgainAfter)
            guard progress.withLock({ $0[instance]?.loadedAt }) == watched, let after = await look() else { return }
            SharedLog.add(L("⚠️ 键盘#\(instance) 5 秒后仍没显示：\(after.explanation)（\(after.details)）", "⚠️ Keyboard #\(instance) still isn't on screen after 5 s: \(after.explanation) (\(after.details))"))
        }
    }

    static func recovering(_ instance: String, _ seen: KeyboardSighting) {
        log(L("⚠️ 键盘#\(instance) 这次出现看不到：\(seen.explanation)，开始自己恢复（\(seen.details)）", "⚠️ Keyboard #\(instance) can't be seen this time: \(seen.explanation); trying to recover (\(seen.details))"))
    }

    static func recovered(_ instance: String, tries: Int) {
        log(L("键盘#\(instance) 已自己恢复（试了 \(tries) 次）", "Keyboard #\(instance) recovered by itself (tries: \(tries))"))
    }

    static func gaveUp(_ instance: String, _ seen: KeyboardSighting) {
        log(L("⚠️ 键盘#\(instance) 没能自己恢复：\(seen.explanation)（\(seen.details)）", "⚠️ Keyboard #\(instance) couldn't recover by itself: \(seen.explanation) (\(seen.details))"))
    }

    static func laidOut(_ instance: String, after time: Duration, size: CGSize) {
        reached(.laidOut, instance, logs: false)
        log(L("键盘#\(instance) 按键已就位（用时 \(milliseconds(time)) ms，尺寸 \(text(size))，\(SharedLog.memorySummary)）", "Keyboard #\(instance) keys in place after \(milliseconds(time)) ms (size \(text(size)), \(SharedLog.memorySummary))"))
    }

    static func appeared(_ instance: String, _ seen: KeyboardSighting) {
        appearanceEnded(instance)
        // Without the system's word this rests on what can be seen alone.
        log(seen.wasTold
            ? L("键盘#\(instance) 已显示（\(seen.place)，按键界面 \(seen.roots) 份）", "Keyboard #\(instance) on screen (\(seen.place), sets of keys: \(seen.roots))")
            : L("⚠️ 键盘#\(instance) 看上去已显示，但系统一直没有通知（\(seen.details)）", "⚠️ Keyboard #\(instance) looks to be on screen, but the system never said so (\(seen.details))"))
        if seen.roots > 1 {
            log(L("⚠️ 键盘#\(instance) 有 \(seen.roots) 份按键界面叠在一起", "⚠️ Keyboard #\(instance): \(seen.roots) sets of keys lie on top of each other"))
        }
    }

    static func reached(_ step: KeyboardTimeline.Step, after time: Duration, _ instance: String) {
        log(L("键盘#\(instance) \(step.name) +\(milliseconds(time)) ms", "Keyboard #\(instance) \(step.name) +\(milliseconds(time)) ms"))
    }

    static func ended(_ instance: String, _ timeline: KeyboardTimeline) {
        log(L("键盘#\(instance) 这次出现：\(timeline.summary)", "Keyboard #\(instance) this time: \(timeline.summary)"))
    }

    static func isComingUp(_ instance: String) -> Bool { progress.withLock { $0[instance] != nil } }

    static func appearanceEnded(_ instance: String) {
        progress.withLock { $0[instance] = nil }
        clearAppearance()
    }

    private static func clearAppearance() {
        markers.async { SharedContainer.defaults?.removeObject(forKey: appearingKey) }
    }

    /// Loaded ahead and never shown is no failure of the process, so the next
    /// keyboard needn't report it.
    nonisolated static func released(_ instance: String) {
        guard let last = progress.withLock({ $0.removeValue(forKey: instance) }) else { return }
        let time = String(format: "%.1f", last.loadedAt.duration(to: .now) / .seconds(1))
        SharedLog.add(L(
            "键盘#\(instance) 一直没显示就被系统释放（加载后 \(time) s，停在“\(last.stage.name)”，\(traces(attached: last.attached, sawField: last.sawField))）",
            "Keyboard #\(instance) was released by the system without ever being on screen (\(time) s after loading, last step: \(last.stage.name), \(traces(attached: last.attached, sawField: last.sawField)))"
        ))
        markers.async {
            guard let data = SharedContainer.defaults?.data(forKey: appearingKey),
                  let last = try? JSONDecoder().decode(Appearance.self, from: data), last.instance == instance else { return }
            SharedContainer.defaults?.removeObject(forKey: appearingKey)
        }
    }

    static func loadDictionary() async {
        let start = ContinuousClock.now
        let isLoaded = await AOSPPinyinDecoder.load()
        let time = milliseconds(start.duration(to: .now))
        log(isLoaded
            ? L("词库已就绪（\(time) ms，\(SharedLog.memorySummary)）", "Dictionary ready (\(time) ms, \(SharedLog.memorySummary))")
            : L("⚠️ 词库打不开，只能打英文", "⚠️ The dictionary can't be opened; only English works"))
    }

    private static func checkUnfinishedAppearance() {
        markers.async { reportUnfinishedAppearance() }
    }

    private nonisolated static func reportUnfinishedAppearance() {
        guard let data = SharedContainer.defaults?.data(forKey: appearingKey) else { return }
        SharedContainer.defaults?.removeObject(forKey: appearingKey)
        guard let last = try? JSONDecoder().decode(Appearance.self, from: data) else { return }
        let since = Int(Date().timeIntervalSince(last.at))
        let used = last.footprintMB.map { String(format: "%.1f MB", $0) } ?? "?"
        let left = String(format: "%.1f MB", last.availableMB)
        let stage = last.stage?.name ?? "?"
        let evidence = traces(attached: last.attached, sawField: last.sawField)
        guard last.pid != pid else {
            SharedLog.add(L(
                "⚠️ 上一个键盘#\(last.instance) 还没显示，系统就在同一进程里又加载了一个（停在“\(stage)”，\(since)s 前，\(evidence)）",
                "⚠️ The system loaded another keyboard in this process before #\(last.instance) was on screen (last step: \(stage), \(since)s ago, \(evidence))"
            ))
            return
        }
        SharedLog.add(L(
            "⚠️ 上次键盘进程 \(last.pid) 还没显示出来就结束了（键盘#\(last.instance)，停在“\(stage)”，\(since)s 前，\(evidence)，当时内存 \(used)，剩余 \(left)）",
            "⚠️ Keyboard process \(last.pid) ended before it was on screen (keyboard #\(last.instance), last step: \(stage), \(since)s ago, \(evidence), memory \(used), \(left) left)"
        ))
    }

    private nonisolated static func traces(attached: Bool?, sawField: Bool?) -> String {
        [
            attached.map { $0 ? L("进过窗口", "was in a window") : L("没进过窗口", "never in a window") },
            sawField.map { $0 ? L("收到过输入框", "told of a text field") : L("没收到输入框", "not told of a text field") },
        ].compactMap { $0 }.joined(separator: L("，", ", "))
    }

    private static func milliseconds(_ time: Duration) -> Int { Int(time / .milliseconds(1)) }

    static func memoryWarning(_ instance: String) {
        log(L("键盘#\(instance) 收到内存警告（\(SharedLog.memorySummary)）", "Keyboard #\(instance) got a memory warning (\(SharedLog.memorySummary))"))
    }

    // MARK: Recording marker

    private struct Marker: Codable {
        var pid: Int32
        var instance: String
        var request: String
        var startedAt: Date
        var beatAt: Date
        var phase: String
        var footprintMB: Double?
        var availableMB: Double
    }

    /// A recording or processing run is in flight from this keyboard.
    static func recordingBegan(instance: String, requestID: UUID) {
        let now = Date()
        write(Marker(
            pid: pid, instance: instance, request: short(requestID),
            startedAt: now, beatAt: now, phase: "recording",
            footprintMB: SharedLog.footprintMB, availableMB: SharedLog.availableMB
        ))
        heartbeat?.cancel()
        heartbeat = Task { @MainActor in
            var beats = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: heartbeatInterval)
                guard !Task.isCancelled, var marker = read() else { return }
                beats += 1
                marker.beatAt = Date()
                marker.footprintMB = SharedLog.footprintMB
                marker.availableMB = SharedLog.availableMB
                write(marker)
                if beats % memoryLogEvery == 0 {
                    log(L(
                        "键盘#\(instance) 录音中 \(Int(Date().timeIntervalSince(marker.startedAt)))s，\(SharedLog.memorySummary)",
                        "Keyboard #\(instance) \(Int(Date().timeIntervalSince(marker.startedAt)))s into the run, \(SharedLog.memorySummary)"
                    ))
                }
            }
        }
    }

    static func phaseChanged(to phase: String) {
        guard var marker = read() else { return }
        marker.phase = phase
        write(marker)
    }

    static func recordingEnded() {
        heartbeat?.cancel()
        heartbeat = nil
        SharedContainer.defaults?.removeObject(forKey: markerKey)
    }

    private static func checkUnfinishedRecording() {
        guard let marker = read() else { return }
        SharedContainer.defaults?.removeObject(forKey: markerKey)
        let since = Int(Date().timeIntervalSince(marker.beatAt))
        let length = Int(marker.beatAt.timeIntervalSince(marker.startedAt))
        let used = marker.footprintMB.map { String(format: "%.1f MB", $0) } ?? "?"
        let left = String(format: "%.1f MB", marker.availableMB)
        if marker.pid == pid {
            log(L(
                "⚠️ 上一个键盘#\(marker.instance) 在\(marker.phase == "processing" ? "处理" : "录音")中被同一进程里的新实例替换（请求 \(marker.request)，已进行 \(length)s）",
                "⚠️ Keyboard #\(marker.instance) was replaced by a new instance in the same process while \(marker.phase) (request \(marker.request), \(length)s in)"
            ))
        } else {
            log(L(
                "⚠️ 上次键盘进程 \(marker.pid) 在\(marker.phase == "processing" ? "处理" : "录音")中意外结束（键盘#\(marker.instance)，请求 \(marker.request)，已进行 \(length)s，最后心跳在 \(since)s 前，当时内存 \(used)，剩余 \(left)）",
                "⚠️ Keyboard process \(marker.pid) ended unexpectedly while \(marker.phase) (keyboard #\(marker.instance), request \(marker.request), \(length)s in, last heartbeat \(since)s ago, memory \(used), \(left) left)"
            ))
        }
    }

    private static func read() -> Marker? {
        guard let data = SharedContainer.defaults?.data(forKey: markerKey) else { return nil }
        return try? JSONDecoder().decode(Marker.self, from: data)
    }

    private static func write(_ marker: Marker) {
        guard let data = try? JSONEncoder().encode(marker) else { return }
        SharedContainer.defaults?.set(data, forKey: markerKey)
    }
}
