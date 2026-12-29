import Foundation

/// The app's name wherever people read it. The Mac app this one syncs with
/// keeps its own name, Type4Me; so do the modules and stored formats.
enum Brand {
    /// `T4M_DISPLAY_NAME` from Signing.xcconfig, so instructions match the
    /// Home Screen and the keyboard list in a development copy as well.
    static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "TypeX"
}
