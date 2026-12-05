import Foundation

/// User-facing product name. The app was called Typester until 1.26 and is
/// now Alir ("flow" in Indonesian).
///
/// Only what people see changes. Everything macOS or existing installs key on
/// stays on the old name so permissions, API keys, settings and self-updates
/// survive the rename: the bundle identifier `com.typester.app`, Keychain
/// service names, UserDefaults keys, the executable name `Typester`, the
/// "Typester Developer" signing identity, Swift module names, `TYPESTER_*`
/// environment variables and the GitHub repository slug.
public enum AppBrand {
    /// Name shown in menus, alerts, window titles and the Finder.
    public static let name = "Alir"
    /// Name the app shipped under up to 1.25.x.
    public static let legacyName = "Typester"
    /// File name of the app bundle in the release disk image.
    public static let bundleFileName = "Alir.app"
    /// File name of bundles installed before the rename.
    public static let legacyBundleFileName = "Typester.app"
}
