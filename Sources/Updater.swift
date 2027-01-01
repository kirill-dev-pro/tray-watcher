import AppKit
import Security

struct Problem: LocalizedError { let errorDescription: String?; init(_ s: String) { errorDescription = s } }

/// New versions from GitHub's releases: found, downloaded, checked and put in this one's place.
///
/// A new version is installed only when it's signed by the same developer as the running one, so someone else's file in a
/// release goes nowhere. A build without a developer's signature never updates itself.
final class Updater: ObservableObject {
    static let repository = "https://github.com/kirill-dev-pro/tray-watcher"
    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"

    @Published private(set) var busy = false
    /// Whether now is a bad moment for a restart that nobody asked for.
    var notNow: () -> Bool = { false }
    private var timer: Timer?
    private var ready: URL?             // downloaded, and waiting for a better moment
    private let team = Updater.team(of: Bundle.main.bundleURL)
    var possible: Bool { team != nil }

    static var automatic: Bool {
        get { UserDefaults.standard.object(forKey: "updateAutomatically") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "updateAutomatically") }
    }

    func start() {
        guard possible else { return }
        let now = CommandLine.arguments.contains("--install-update")
        DispatchQueue.main.asyncAfter(deadline: .now() + (now ? 1 : 30)) { self.checkQuietly() }
        let t = Timer(timeInterval: 3600 * 6, repeats: true) { [weak self] _ in self?.checkQuietly() }
        t.tolerance = 600
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func checkQuietly() {
        guard Self.automatic, !busy else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                guard let new = try await Self.latest(), Self.isNewer(new, than: Self.version) else { return }
                let app = try await fetch(new)
                ready = app
                defer { ready = nil }
                while notNow() { try await Task.sleep(nanoseconds: 60_000_000_000) }
                try Self.replace(with: app)
            } catch { NSLog("Tray Watcher: update: %@", error.localizedDescription) }
        }
    }

    /// The user asked: every outcome is told.
    func check() {
        if let app = ready {
            guard Self.ask(tr("A new version is ready", "Новая версия готова"), tr("The app will restart.", "Приложение перезапустится."), [tr("Update", "Обновить"), tr("Later", "Позже")]) else { return }
            do { try Self.replace(with: app) } catch { _ = Self.ask(tr("Couldn't update", "Не получилось обновиться"), error.localizedDescription, ["OK"]) }
            return
        }
        guard !busy else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                guard possible else { throw Problem(tr("This build isn't signed by its developer, so it can't update itself.", "Эта сборка не подписана разработчиком, поэтому сама не обновляется.")) }
                guard let new = try await Self.latest() else { throw Problem(tr("GitHub didn't say which version is the latest.", "GitHub не сказал, какая версия последняя.")) }
                guard Self.isNewer(new, than: Self.version) else {
                    _ = Self.ask(tr("You have the latest version, \(Self.version).", "У тебя последняя версия, \(Self.version)."), "", ["OK"])
                    return
                }
                guard Self.ask(tr("Tray Watcher \(new) is out", "Вышла версия Tray Watcher \(new)"), tr("You have \(Self.version). The app will restart.", "У тебя \(Self.version). Приложение перезапустится."), [tr("Update", "Обновить"), tr("Later", "Позже")]) else { return }
                try Self.replace(with: try await fetch(new))
            } catch { _ = Self.ask(tr("Couldn't update", "Не получилось обновиться"), error.localizedDescription, ["OK"]) }
        }
    }

    static func ask(_ title: String, _ text: String, _ buttons: [String]) -> Bool {
        let a = NSAlert()
        a.messageText = title; a.informativeText = text
        buttons.forEach { a.addButton(withTitle: $0) }
        NSApp.activate(ignoringOtherApps: true)
        return a.runModal() == .alertFirstButtonReturn
    }

    // MARK: finding

    /// releases/latest leads to releases/tag/v1.2.3. Unlike GitHub's API, it has no limit to run into.
    static func latest() async throws -> String? {
        var r = URLRequest(url: URL(string: repository + "/releases/latest")!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        r.httpMethod = "HEAD"
        let (_, answer) = try await URLSession.shared.data(for: r)
        return answer.url.flatMap(version(in:))
    }
    static func version(in url: URL) -> String? {
        let p = url.pathComponents
        guard p.count >= 2, p[p.count - 2] == "tag", let tag = p.last, tag.hasPrefix("v") else { return nil }
        let v = String(tag.dropFirst())
        return v.split(separator: ".").allSatisfy { Int($0) != nil } ? v : nil
    }
    /// 1.10.0 is newer than 1.9.1.
    static func isNewer(_ a: String, than b: String) -> Bool { a.compare(b, options: .numeric) == .orderedDescending }

    // MARK: installing

    /// Downloads and unpacks a version beside the app, on the same disk, and checks that it is what it says.
    private func fetch(_ new: String) async throws -> URL {
        let target = Bundle.main.bundleURL
        guard let team else { throw Problem("no team") }
        guard !target.path.contains("/AppTranslocation/"), FileManager.default.isWritableFile(atPath: target.deletingLastPathComponent().path) else {
            throw Problem(tr("The app can't be replaced where it is now. Move it to Applications.", "Там, где приложение лежит сейчас, его нельзя заменить. Перенеси его в «Программы»."))
        }
        let (file, answer) = try await URLSession.shared.download(from: URL(string: Self.repository + "/releases/download/v\(new)/Tray-Watcher.zip")!)
        defer { try? FileManager.default.removeItem(at: file) }
        guard (answer as? HTTPURLResponse)?.statusCode == 200 else { throw Problem(tr("The new version didn't download.", "Новая версия не скачалась.")) }
        let work = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
        do {
            guard run("/usr/bin/ditto", ["-x", "-k", file.path, work.path], timeout: 60) != nil else { throw Problem(tr("The archive didn't unpack.", "Архив не распаковался.")) }
            let app = work.appendingPathComponent("Tray Watcher.app")
            guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")), info["CFBundleShortVersionString"] as? String == new else {
                throw Problem(tr("The archive holds another version.", "В архиве другая версия."))
            }
            guard let id = Bundle.main.bundleIdentifier, Self.isSigned(app, team: team, id: id) else {
                throw Problem(tr("The new version isn't signed by its developer, so it wasn't installed.", "Новая версия не подписана разработчиком, поэтому не установлена."))
            }
            return app
        } catch { try? FileManager.default.removeItem(at: work); throw error }
    }

    private static func replace(with app: URL) throws {
        let target = Bundle.main.bundleURL
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
        _ = try FileManager.default.replaceItemAt(target, withItemAt: app)
        restart(target)
    }

    /// Opens an app once this one has quit.
    static func restart(_ app: URL) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"", app.path]
        try? p.run()
        NSApp.terminate(nil)
    }

    // MARK: signatures

    static func isSigned(_ app: URL, team: String, id: String) -> Bool {
        var code: SecStaticCode?, need: SecRequirement?
        // Developer ID, as Apple words it: issued by Apple, for apps outside the App Store, to this team.
        let text = "identifier \"\(id)\" and anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"\(team)\""
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(text as CFString, [], &need) == errSecSuccess, let need else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode), need) == errSecSuccess
    }
    static func team(of app: URL) -> String? {
        var code: SecStaticCode?, info: CFDictionary?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }
}
