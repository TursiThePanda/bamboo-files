import Foundation

/// The bundle identifier every saved thing hangs on: settings (UserDefaults), Keychain services,
/// cache folders, the XPC services, the phone agent and its LaunchAgent. It is read from the
/// running app's Info.plist, so a development build (scripts/build.sh --dev, id
/// cz.red-panda.bamboo.dev) has all of them of its own and never touches the installed app's.
/// The release id is app/bundle-id.txt; the literal below is only for programs without a bundle
/// (the tests), and scripts/test.sh checks that the two agree.
enum AppIdentity {
    static let releaseID = "cz.red-panda.bamboo"
    static let id = Bundle.main.bundleIdentifier ?? releaseID
    /// A development or test build: no updates, no change of Finder's defaults.
    static let isDevelopment = id != releaseID

    /// "<id>.<suffix>": the id of a part of the app (decoder, archiver, phones) or a name of its own.
    static func sub(_ suffix: String) -> String { id + "." + suffix }
}
