import Foundation

/// Shared storage identity between the app and its extensions.
///
/// One constant for the App Group suite and the Keychain access group: they
/// must match each other and the entitlements in `project.yml`, and they were
/// previously spelled out in more than one Core type.
public enum AppGroup {
    /// App Group identifier, exactly as declared in the entitlements.
    public static let identifier = "group.com.thisjellyfix"

    /// `UserDefaults` suite backed by the App Group, falling back to the
    /// standard domain when the entitlement is missing (unsigned builds,
    /// tests). Callers that need a specific store should still inject one.
    public static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: identifier) ?? .standard
    }
}
