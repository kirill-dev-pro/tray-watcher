import AppKit

struct Tab: Equatable {
    let id: String, title: String, url: String
    var host: String {
        guard let u = URL(string: url) else { return url }
        return u.host.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 } ?? (u.isFileURL ? u.lastPathComponent : url)
    }
}

/// A browser whose page processes can be named by their tabs.
///
/// No browser says which process a tab is in. A tab does say how much CPU time its process has used, and `ps` says the same for
/// every process, so equal numbers are the same process. Asking may wake a tab for a moment, so it's done only when page
/// processes without a name are busy or big.
class Browser {
    let name: String
    private(set) var appPath: String
    private(set) var tabs: [pid_t: [Tab]] = [:]
    private var asked: [pid_t: Date] = [:]
    private var lastAsked = Date.distantPast

    init(name: String, appPath: String) { self.name = name; self.appPath = appPath }

    // What each browser answers in its own way.
    func isPage(_ path: String) -> Bool { false }
    var canAsk: Bool { false }
    /// Every open tab by a handle of the browser's choice; wakes nothing.
    func open() -> [String: Tab]? { nil }
    /// CPU seconds used by each tab's process, by the same handle.
    func times() -> [String: Double]? { nil }
    func activate(_ t: Tab) {}
    func close(_ t: Tab) {}
    /// Called at every look, with whether the browser runs.
    func tick(running: Bool) {}

    func see(_ path: String) { if let p = Naming.appPath(path), p != appPath { appPath = p } }

    /// Frames and extensions never get a name, so each process is asked about once in a while, not at every look.
    func shouldAsk(_ pid: pid_t) -> Bool {
        let now = Date()
        return tabs[pid] == nil && now.timeIntervalSince(asked[pid] ?? .distantPast) > 1800 && now.timeIntervalSince(lastAsked) > 20
    }

    /// Whether asking costs so little that any page may be asked about.
    var cheap: Bool { false }

    /// Page processes without a name, when together they are busy or big enough to be worth asking about.
    func nameless(_ procs: [Proc], since old: [pid_t: Double], dt: Double) -> [pid_t] {
        guard canAsk else { return [] }
        let pages = procs.filter { isPage($0.path) && shouldAsk($0.pid) }
        let cpu = dt > 0.5 ? pages.reduce(0) { $0 + $1.cpu - (old[$1.pid] ?? $1.cpu) } / dt : 0
        return cheap || cpu > 0.1 || pages.reduce(0, { $0 + Double($1.mem) }) > 1 * GB ? pages.map(\.pid) : []
    }

    func resolve(_ new: [pid_t]) {
        guard !new.isEmpty else { return }
        let now = Date()
        lastAsked = now
        let before = Processes.all().filter { isPage($0.path) }
        guard let open = open(), let times = times() else { return NSLog("Tray Watcher: %@ gave no answer", name) }
        let after = Processes.all().filter { isPage($0.path) }
        for p in new { asked[p] = now }
        tabs = Self.match(times, open, before: before, after: after)
    }

    static func match(_ times: [String: Double], _ open: [String: Tab], before: [Proc], after: [Proc]) -> [pid_t: [Tab]] {
        let old = Dictionary(before.map { ($0.pid, $0.cpu) }, uniquingKeysWith: { a, _ in a })
        var found: [pid_t: [Tab]] = [:]
        for (handle, cpu) in times.sorted(by: { $0.key < $1.key }) {
            let fits = after.filter { p in old[p.pid].map { cpu >= $0 - 0.002 && cpu <= p.cpu + 0.002 } ?? false }
            if fits.count == 1, let t = open[handle] { found[fits[0].pid, default: []].append(t) }
        }
        return found
    }

    /// Forgets tabs that were closed or went to another site, and takes new titles.
    func refresh() {
        guard !tabs.isEmpty, canAsk, let now = open() else { return }
        let byId = Dictionary(now.values.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for (pid, old) in tabs {
            let kept = old.compactMap { t in byId[t.id].flatMap { $0.host == t.host ? $0 : nil } }
            tabs[pid] = kept.isEmpty ? nil : kept
            if kept.isEmpty { asked[pid] = nil }
        }
    }

    func forget(except alive: Set<pid_t>) {
        tabs = tabs.filter { alive.contains($0.key) }
        asked = asked.filter { alive.contains($0.key) }
    }
    func forgetAll() { tabs = [:]; asked = [:]; lastAsked = .distantPast }

    func identity(_ p: Proc) -> Identity {
        guard let ts = tabs[p.pid], let t = ts.first else {
            return canAsk
                ? Identity(key: "pages:" + name, name: tr("Extensions and the rest", "Расширения и прочее"), detail: tr("\(name) pages without a tab of their own", "\(name): страницы без своей вкладки"), kind: .app, appPath: appPath)
                : Identity(key: "pages:" + name, name: tr("\(name) tabs", "Вкладки \(name)"), detail: tr("all of them together", "все вместе"), kind: .app, appPath: appPath)
        }
        let more = ts.count > 1 ? tr(" and \(ts.count - 1) more", " и ещё \(ts.count - 1)") : ""
        return Identity(key: "tab:" + t.host, name: t.title.isEmpty ? t.host : t.title, detail: t.host + more, kind: .tab, appPath: appPath, tab: t)
    }
}

final class Ardia: Browser {
    private static let cli = NSHomeDirectory() + "/.local/bin/ardia"

    init() { super.init(name: "Ardia", appPath: "/Applications/Ardia.app") }

    override func isPage(_ path: String) -> Bool { path.contains("/Ardia.app/") && path.hasSuffix("Renderer)") }
    override var canAsk: Bool { FileManager.default.isExecutableFile(atPath: Self.cli) }

    override func open() -> [String: Tab]? {
        struct Window: Decodable { struct T: Decodable { let id: String, title: String?, url: String?, targetId: String? }; let tabs: [T] }
        guard let data = run(Self.cli, ["call", "windows", "--json"]), let w = try? JSONDecoder().decode([Window].self, from: data) else { return nil }
        return Dictionary(w.flatMap(\.tabs).compactMap { t in t.targetId.map { ($0, Tab(id: t.id, title: t.title ?? "", url: t.url ?? "")) } }, uniquingKeysWith: { a, _ in a })
    }

    private static let script = """
    return Object.fromEntries((await Promise.all((await listTabs()).map(async t => { try {
      const p = await attachTab(t.targetId);
      await p.cdp('Performance.enable');
      const m = await p.cdp('Performance.getMetrics');
      await p.cdp('Performance.disable');
      return [t.targetId, m.metrics.find(x => x.name === 'ProcessTime').value];
    } catch { return null } }))).filter(Boolean));
    """
    override func times() -> [String: Double]? {
        struct Reply: Decodable { struct D: Decodable { let value: [String: Double] }; let data: D }
        // `ardia browse` leaves a helper running that holds one of Ardia's few connections, for an hour unless told otherwise.
        guard let data = run(Self.cli, ["browse", "--session", "tray-watcher", "--idle-timeout", "10s", "script", "--close", "--json", "-e", Self.script]) else { return nil }
        return (try? JSONDecoder().decode(Reply.self, from: data))?.data.value
    }

    override func activate(_ t: Tab) { _ = run(Self.cli, ["call", "activate_tab", "-p", "tab=" + t.id]) }
    override func close(_ t: Tab) { _ = run(Self.cli, ["call", "close_tab", "-p", "tab=" + t.id]) }
}

/// Chrome answers over its DevTools port, once the user turns that on in chrome://inspect/#remote-debugging. It asks for
/// permission at every connection, so there is one for as long as Chrome runs, and it's never retried without a click.
final class Chrome: Browser {
    enum State: Equatable { case off, noSwitch, asking, on, refused }

    static let settings = "chrome://inspect/#remote-debugging"
    private let folder = ProcessInfo.processInfo.environment["TRAY_WATCHER_CHROME_DIR"] ?? NSHomeDirectory() + "/Library/Application Support/Google/Chrome"
    private var link: DevTools?
    private var tried = false           // since Chrome started, or since the last click
    private let lock = NSLock()

    init() { super.init(name: "Chrome", appPath: "/Applications/Google Chrome.app") }

    static var wanted: Bool {
        get { UserDefaults.standard.bool(forKey: "chromeTabs") || ProcessInfo.processInfo.environment["TRAY_WATCHER_CHROME_DIR"] != nil }
        set { UserDefaults.standard.set(newValue, forKey: "chromeTabs") }
    }

    override func isPage(_ path: String) -> Bool { path.contains("/Google Chrome Helper (") && path.hasSuffix("Renderer)") }
    override var canAsk: Bool { state == .on }
    override var cheap: Bool { true }

    var state: State {
        guard Self.wanted else { return .off }
        guard let link else { return tried ? .refused : .noSwitch }
        switch link.state {
        case .open: return .on
        case .opening: return .asking
        case .closed: return .refused
        }
    }

    override func tick(running: Bool) {
        guard running, Self.wanted else { drop(); return }
        guard link == nil, !tried, let url = address() else { return }
        tried = true
        link = DevTools(url)
    }
    private func drop() { link?.close(); link = nil; tried = false; forgetAll() }
    /// The user asked again.
    func retry() { drop() }

    /// Chrome writes its port and the browser's path here while the switch is on.
    private func address() -> URL? {
        guard let s = try? String(contentsOfFile: folder + "/DevToolsActivePort", encoding: .utf8) else { return nil }
        let l = s.split(separator: "\n")
        guard l.count >= 2, let port = UInt16(l[0]), l[1].hasPrefix("/devtools/browser") else { return nil }
        return URL(string: "ws://127.0.0.1:\(port)\(l[1])")
    }

    override func open() -> [String: Tab]? {
        guard let r = link?.call("Target.getTargets"), let list = r["targetInfos"] as? [[String: Any]] else { return nil }
        return Dictionary(list.compactMap { t in
            guard t["type"] as? String == "page", let id = t["targetId"] as? String, let url = t["url"] as? String, !url.hasPrefix("devtools://") else { return nil }
            return (id, Tab(id: id, title: t["title"] as? String ?? "", url: url))
        }, uniquingKeysWith: { a, _ in a })
    }

    override func times() -> [String: Double]? {
        guard let link, let ids = open()?.keys else { return nil }
        var found: [String: Double] = [:]
        let group = DispatchGroup()
        for id in ids {
            group.enter()
            link.send("Target.attachToTarget", ["targetId": id, "flatten": true]) { r in
                guard let s = r?["sessionId"] as? String else { return group.leave() }
                link.send("Performance.enable", session: s) { _ in
                    link.send("Performance.getMetrics", session: s) { m in
                        let v = (m?["metrics"] as? [[String: Any]])?.first { $0["name"] as? String == "ProcessTime" }?["value"] as? Double
                        self.lock.withLock { found[id] = v }
                        link.send("Target.detachFromTarget", ["sessionId": s]) { _ in }
                        group.leave()
                    }
                }
            }
        }
        _ = group.wait(timeout: .now() + 4)      // a tab Chrome has put to sleep never answers
        return lock.withLock { found }
    }

    override func activate(_ t: Tab) { _ = link?.call("Target.activateTarget", ["targetId": t.id]) }
    override func close(_ t: Tab) { _ = link?.call("Target.closeTarget", ["targetId": t.id]) }
}

/// One DevTools connection to a browser.
final class DevTools: NSObject, URLSessionWebSocketDelegate {
    enum State { case opening, open, closed }
    private let lock = NSLock()
    private var _state = State.opening
    private var next = 0
    private var waiting: [Int: ([String: Any]?) -> Void] = [:]
    private var session: URLSession!
    private var task: URLSessionWebSocketTask!

    var state: State { lock.withLock { _state } }

    init(_ url: URL) {
        super.init()
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 600       // the connection opens when the user clicks Allow
        session = URLSession(configuration: c, delegate: self, delegateQueue: nil)
        task = session.webSocketTask(with: url)
        task.maximumMessageSize = 64 << 20
        task.resume()
    }

    func close() { task.cancel(with: .goingAway, reason: nil); end() }

    private func end() {
        let w = lock.withLock { () -> [([String: Any]?) -> Void] in _state = .closed; let w = Array(waiting.values); waiting = [:]; return w }
        w.forEach { $0(nil) }
        session.finishTasksAndInvalidate()
    }

    func urlSession(_ s: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol p: String?) {
        lock.withLock { _state = .open }
        receive()
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) { end() }
    func urlSession(_ s: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith c: URLSessionWebSocketTask.CloseCode, reason: Data?) { end() }

    private func receive() {
        task.receive { [weak self] r in
            guard let self, case .success(let m) = r else { return }
            let data: Data
            switch m { case .string(let s): data = Data(s.utf8); case .data(let d): data = d; @unknown default: data = Data() }
            if let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let id = o["id"] as? Int {
                self.lock.withLock { self.waiting.removeValue(forKey: id) }?(o["result"] as? [String: Any])
            }
            self.receive()
        }
    }

    func send(_ method: String, _ params: [String: Any] = [:], session s: String? = nil, then: @escaping ([String: Any]?) -> Void) {
        let id: Int? = lock.withLock { guard _state == .open else { return nil }; next += 1; waiting[next] = then; return next }
        guard let id else { return then(nil) }
        var o: [String: Any] = ["id": id, "method": method, "params": params]
        o["sessionId"] = s
        let text = String(decoding: try! JSONSerialization.data(withJSONObject: o), as: UTF8.self)
        task.send(.string(text)) { [weak self] e in if e != nil { self?.lock.withLock { self?.waiting.removeValue(forKey: id) }?(nil) } }
    }

    func call(_ method: String, _ params: [String: Any] = [:]) -> [String: Any]? {
        let done = DispatchSemaphore(value: 0)
        let box = NSMutableArray()
        send(method, params) { r in if let r { box.add(r) }; done.signal() }
        return done.wait(timeout: .now() + 4) == .success ? box.firstObject as? [String: Any] : nil
    }
}
