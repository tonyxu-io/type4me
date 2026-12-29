import AppIntents
import SwiftUI
import WidgetKit

@main
struct Type4MeWidgets: WidgetBundle {
    var body: some Widget {
        VoiceSessionControl()
    }
}

// MARK: - Control Center

/// One tap in Control Center (or on the Action Button) opens TypeX, which
/// starts the voice session; iOS only allows that from the foreground.
struct VoiceSessionControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.type4me.ios.voiceSession") {
            ControlWidgetButton(action: OpenVoiceSessionIntent()) {
                Label("Voice Session", systemImage: "mic")
            }
        }
        // English source strings; Chinese lives in zh-Hans.lproj. Control
        // Center follows the system language.
        .displayName("TypeX Voice Session")
        .description("Opens TypeX and starts a voice session.")
    }
}
