import AppKit
import ServiceManagement

/// The first start: the app settles in Applications and opens at login from then on.
enum FirstLaunch {
    static func isInstalled(_ app: URL) -> Bool {
        let folder = app.deletingLastPathComponent().path
        return folder == "/Applications" || folder == NSHomeDirectory() + "/Applications"
    }

    /// False when the app is about to restart from its new place.
    static func settle() -> Bool {
        let app = Bundle.main.bundleURL
        guard isInstalled(app) else { return !move(app) }
        // Once: whoever turns it off later has it off.
        if !UserDefaults.standard.bool(forKey: "addedToLogin") {
            do {
                try SMAppService.mainApp.register()
                UserDefaults.standard.set(true, forKey: "addedToLogin")
            } catch { NSLog("Tray Watcher: open at login: %@", error.localizedDescription) }
        }
        return true
    }

    /// An app opened from Downloads runs from a temporary place: it can neither open at login nor update itself there.
    private static func move(_ app: URL) -> Bool {
        guard Updater.team(of: app) != nil else { return false }        // a build being worked on stays where it is
        guard Updater.ask(tr("Move Tray Watcher to Applications?", "Перенести Tray Watcher в «Программы»?"),
                          tr("From there it can open at login and keep itself up to date.", "Оттуда оно сможет запускаться при входе и само обновляться."),
                          [tr("Move", "Перенести"), tr("Not Now", "Не сейчас")]) else { return false }
        let to = URL(fileURLWithPath: "/Applications/Tray Watcher.app"), files = FileManager.default
        do {
            let work = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: to, create: true)
            defer { try? files.removeItem(at: work) }
            let copy = work.appendingPathComponent(to.lastPathComponent)
            try files.copyItem(at: app, to: copy)
            // The user has already let it run; with the mark on, macOS would go on running it from a temporary place.
            _ = run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", copy.path])
            if files.fileExists(atPath: to.path) { _ = try files.replaceItemAt(to, withItemAt: copy) } else { try files.moveItem(at: copy, to: to) }
        } catch {
            _ = Updater.ask(tr("Couldn't move it", "Не получилось перенести"), error.localizedDescription, ["OK"])
            return false
        }
        Updater.restart(to)
        return true
    }
}
