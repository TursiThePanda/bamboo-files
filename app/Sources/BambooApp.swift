import AppKit
import SwiftUI

/// ssh starts Bamboo's own executable to ask for passwords (Askpass.swift); otherwise the app runs.
@main
enum Main {
    @MainActor
    static func main() {
        // A write to a pipe whose reader ended (ssh after a dropped connection, 7zz) must give
        // EPIPE, not kill the whole app with SIGPIPE.
        signal(SIGPIPE, SIG_IGN)
        if Askpass.isAskpassRun { Askpass.run() }
        // Tooltips after 0.5 s instead of the system's 1.5 s, in Bamboo only: most header
        // buttons are icons, and their names should come up about as fast as Finder's.
        // Registered defaults, so a value the user sets with `defaults write` still wins.
        UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 500])
        BambooApp.main()
    }
}

struct BambooApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup("Bamboo Files", id: "browser") {
            MainView()
        }
        .defaultSize(width: 1100, height: 700)
        // Bamboo brings its windows back itself (WindowRestore).
        .restorationBehavior(.disabled)
        // Folders and reveals from other apps open as tabs in a window that is already there
        // (ExternalOpen); SwiftUI would otherwise open a new window for every one of them.
        .handlesExternalEvents(matching: [])
        .commands {
            BambooCommands()
            UpdateCommands()
            PictureCommands()
            HelpCommands()
            // Show Sidebar / Hide Sidebar (⌃⌘S) in the View menu.
            SidebarCommands()
        }

        // One window per folder asked for; closing it ends its scan. Not brought back at launch.
        WindowGroup("Space Map", id: "space-map", for: URL.self) { $url in
            if let url { SpaceMapWindow(root: url).bambooTinted() }
        }
        .defaultSize(width: 900, height: 640)
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])

        SwiftUI.Settings { SettingsView().bambooTinted() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        // Bamboo has its own tabs in each pane. The system's window tabs added a second set of
        // tab commands to the View and Window menus (Show Tab Bar, Merge All Windows...).
        NSWindow.allowsAutomaticWindowTabbing = false
        MainActor.assumeIsolated { ExternalOpen.shared.installHandlers() }
    }

    /// A folder opened with Bamboo from another app (`open -a "Bamboo Files" ~/x`, Open With, or
    /// any folder once Bamboo is the default for folders). A file is shown selected in its folder.
    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            for url in urls where url.isFileURL {
                let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                ExternalOpen.shared.add(isFolder ? .folder(url) : .reveal([url]))
            }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated { QuitGuard.ask() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            WindowRestore.appWillQuit()
            PhoneService.shared.appWillQuit()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            UnfinishedCopies.cleanAfterCrash()
            UnfinishedUploads.watchServers()
            ParkedItem.restoreAfterCrash()
            _ = VolumesStore.shared
            Quarantine.clearOwnBundle()
            _ = Updater.shared
            NSApp.registerUserInterfaceItemSearchHandler(HelpSearch.shared)
            MountKeeper.shared.start()
            PhoneService.shared.apply()
            _ = PhoneDetector.shared
            DigitShortcuts.shared.start()
            // After the window is up, so the question does not come before the app.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                MainActor.assumeIsolated {
                    FileAccess.offerOnce()
                    RemoteEdits.shared.start()
                    RemoteFiles.trimCache()
                    NetworkBrowser.shared.allowed = true
                    NetworkBrowser.shared.start()
                }
            }
        }
    }
}
