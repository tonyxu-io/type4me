import AVKit
import UIKit

/// Keeps the PiP session needed to open the microphone from the background,
/// without leaving a visible window: a video-call PiP 0.1 pt tall, the way
/// WeChat's input method does it (seen in a device log on iOS 27.0.1).
///
/// The earlier sample-buffer PiP got the video-on-demand content type, for
/// which iOS 27 draws two glass endpoints; forcing the type to -1 through
/// private Pegasus API hid them but crashed SpringBoard (an out-of-range
/// lookup in `pegasusMetricsForContentType:`). The video-call source is
/// public API and a real content type, so nothing is patched.
/// AudioSessionKeeper owns the silent output; PiP never opens the microphone.
@MainActor
final class PiPKeeper: NSObject {
    var onLog: ((String) -> Void)?
    private(set) var isActive = false

    /// Where the PiP animates from; never drawn.
    private let sourceView = UIView(frame: CGRect(x: 0, y: 0, width: 300, height: 0.1))
    /// The PiP window's content: empty, and as flat as WeChat's.
    private let callViewController: AVPictureInPictureVideoCallViewController = {
        let controller = AVPictureInPictureVideoCallViewController()
        controller.preferredContentSize = CGSize(width: 300, height: 0.1)
        controller.view.backgroundColor = .clear
        return controller
    }()
    private var controller: AVPictureInPictureController?
    private var possibleObservation: NSKeyValueObservation?

    func prepare() {
        guard controller == nil else { return }
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            onLog?(L("这台设备不支持画中画", "Picture in Picture isn't available on this device"))
            return
        }
        guard attachSourceView() else {
            onLog?(L("画中画准备失败", "Couldn't prepare Picture in Picture"))
            return
        }
        let source = AVPictureInPictureController.ContentSource(
            activeVideoCallSourceView: sourceView,
            contentViewController: callViewController
        )
        let controller = AVPictureInPictureController(contentSource: source)
        controller.delegate = self
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        self.controller = controller
        let controllerID = ObjectIdentifier(controller)
        possibleObservation = controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] _, change in
            let possible = change.newValue ?? false
            Task { @MainActor in
                guard let self, self.controller.map(ObjectIdentifier.init) == controllerID else { return }
                if possible { self.ensureRunning() }
            }
        }
        logState(L("已创建", "controller created"))
    }

    // MARK: - Diagnostics

    /// One line with the moment and what PiP looks like then.
    func logState(_ moment: String) {
        guard let controller else { return }
        let app = UIApplication.shared.applicationState == .active ? L("前台", "foreground") : L("后台", "background")
        onLog?(L(
            "画中画 \(moment)：\(controller.isPictureInPictureActive ? "开着" : "没开")，\(controller.isPictureInPicturePossible ? "可开" : "不可开")，App 在\(app)",
            "PiP \(moment): \(controller.isPictureInPictureActive ? "on" : "off"), \(controller.isPictureInPicturePossible ? "possible" : "not possible"), app in the \(app)"
        ))
    }

    func tearDown() {
        possibleObservation = nil
        let oldController = controller
        controller = nil
        isActive = false
        oldController?.delegate = nil
        oldController?.stopPictureInPicture()
        sourceView.removeFromSuperview()
    }

    func ensureRunning() {
        guard let controller,
              !controller.isPictureInPictureActive,
              controller.isPictureInPicturePossible else { return }
        logState(L("由 App 启动前", "about to be started by the app"))
        controller.startPictureInPicture()
    }

    private func attachSourceView() -> Bool {
        if sourceView.superview != nil { return true }
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows)
            .first(where: \.isKeyWindow) else { return false }
        sourceView.isUserInteractionEnabled = false
        window.insertSubview(sourceView, at: 0)
        return true
    }
}

extension PiPKeeper: AVPictureInPictureControllerDelegate {
    /// Also reached when iOS starts PiP on its own as the app leaves, which
    /// skips `ensureRunning()`.
    nonisolated func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        Task { @MainActor in
            guard self.controller === controller else { return }
            self.logState(L("即将开启", "about to start"))
        }
    }

    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        Task { @MainActor in
            guard self.controller === controller else { return }
            self.isActive = true
            self.logState(L("已开启", "started"))
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        Task { @MainActor in
            guard self.controller === controller else { return }
            self.isActive = false
            self.logState(L("已关闭", "stopped"))
        }
    }

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                               failedToStartPictureInPictureWithError error: Error) {
        Task { @MainActor in
            guard self.controller === controller else { return }
            self.isActive = false
            self.onLog?(L("画中画开启失败：\((error as NSError).domain) \((error as NSError).code)", "Picture in Picture failed: \((error as NSError).domain) \((error as NSError).code)"))
        }
    }
}
