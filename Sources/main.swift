import AppKit
import SwiftUI

setvbuf(stdout, nil, _IOLBF, 0)
let args = CommandLine.arguments

/// --print [seconds]: what the panel would show, as text. --render file.png [demo] [open] [light]: the panel as a picture.
/// --self-test: checks. Any of them with --language en or ru.
let e = Engine(file: nil)
func watch(_ seconds: Double) -> Snapshot {
    let start = ProcessInfo.processInfo.systemUptime
    var s = e.look() ?? Snapshot()
    while ProcessInfo.processInfo.systemUptime - start < seconds {
        Thread.sleep(forTimeInterval: 4)
        s = e.look() ?? s
    }
    NSLog("Tray Watcher: Chrome: %@", "\(e.chrome.state)")
    // --chrome-tab show|close <part of the address>: presses a tab's button.
    if let i = args.firstIndex(of: "--chrome-tab"), args.count > i + 2, let t = s.items.compactMap(\.id.tab).first(where: { $0.url.contains(args[i + 2]) && e.chrome.tabs.values.joined().contains($0) }) {
        args[i + 1] == "close" ? e.chrome.close(t) : e.chrome.activate(t)
        print("\(args[i + 1]): \(t.title)")
    }
    return s
}

/// An invented Mac for pictures, so nobody's tabs are in them.
func demo() -> Snapshot {
    func app(_ id: String) -> String? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.path }
    let chrome = ProcessInfo.processInfo.environment["DEMO_CHROME"] ?? app("com.google.Chrome")
    func item(_ key: String, _ name: String, _ detail: String, _ kind: Identity.Kind, _ path: String?, _ cpu: Double, _ gb: Double, usual: Double? = nil, _ url: String? = nil) -> Item {
        Item(id: Identity(key: key, name: name, detail: detail, kind: kind, appPath: path, tab: url.map { Tab(id: key, title: name, url: $0) }), cpu: cpu, mem: gb * GB, pids: [1], usualCPU: usual, highCPU: usual != nil)
    }
    func own(_ id: String, _ cpu: Double, _ gb: Double) -> Item { let p = app(id) ?? "/Applications"; return item("app:" + p, Naming.appName(p), "", .app, p, cpu, gb) }
    func tab(_ name: String, _ host: String, _ cpu: Double, _ gb: Double, usual: Double? = nil) -> Item { item("tab:" + host, name, host, .tab, chrome, cpu, gb, usual: usual, "https://" + host) }
    var s = Snapshot()
    s.ready = true; s.cpu = 14; s.memUsed = 21 * GB; s.memTotal = 32 * GB
    s.items = [
        tab(tr("Live flight map", "Карта полётов"), "flights.example.com", 104, 1.3, usual: 7),
        item("proc:WindowServer", tr("Screen drawing", "Отрисовка экрана"), "WindowServer", .system, nil, 52, 0.4, usual: 14),
        tab(tr("Sprint board", "Доска задач"), "board.example.com", 6.2, 0.9), tab(tr("Quarterly report", "Отчёт за квартал"), "docs.example.com", 1.8, 0.6),
        tab(tr("Inbox (12)", "Входящие (12)"), "mail.example.com", 0.7, 0.5), tab(tr("Recipe: lemon cake", "Рецепт: лимонный пирог"), "cakes.example.com", 0.2, 0.3),
        item("app:" + (chrome ?? ""), "Google Chrome", "", .app, chrome, 31, 1.6),
        own("com.apple.dt.Xcode", 18, 4.8), own("com.apple.Photos", 3.4, 1.1), own("com.apple.mail", 1.2, 0.9), own("com.apple.finder", 0.4, 0.3),
        item("proc:node:server.js", "server.js", tr("node · via Terminal", "node · через Терминал"), .process, nil, 8.3, 0.7),
    ]
    return s
}

if args.contains("--self-test") { exit(selfTest() ? 0 : 1) }
if let i = args.firstIndex(of: "--print") {
    let s = watch(args.count > i + 1 ? Double(args[i + 1]) ?? 8 : 8)
    print("total cpu \(Int(s.cpu))%  mem \(bytes(s.memUsed))  items \(s.items.count)")
    print("UNUSUAL"); s.unusual.forEach { print("  \($0.id.name) | \($0.id.detail) | \(percent($0.cpu)) \(bytes($0.mem))") }
    print("CPU"); s.items.sorted { $0.cpu > $1.cpu }.prefix(12).forEach { print("  \(percent($0.cpu))  \($0.id.name) | \($0.id.detail) | \($0.pids.count)") }
    print("PAGES"); s.pages.prefix(12).forEach { print("  \(percent($0.cpu)) \(bytes($0.mem))  \($0.id.name.prefix(50)) | \($0.id.detail) | \($0.pids.count)") }
    print("TABS"); for b in e.browsers { for (pid, ts) in b.tabs { for t in ts { print("  \(b.name) \(pid) \(t.host) | \(t.title.prefix(50))") } } }
    print("MEM"); s.items.sorted { $0.mem > $1.mem }.prefix(12).forEach { print("  \(bytes($0.mem))  \($0.id.name) | \($0.id.detail) | \($0.pids.count)") }
    exit(0)
}
if let i = args.firstIndex(of: "--render") {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    let model = Model()
    model.snap = args.contains("demo") ? demo() : watch(8)
    if args.contains("open") { model.open = "unusual" + model.snap.unusual[0].id.key }
    let v = NSHostingView(rootView: Panel(model: model).background(Color(nsColor: .windowBackgroundColor)))
    v.appearance = NSAppearance(named: args.contains("light") ? .aqua : .darkAqua)
    let w = NSWindow(contentRect: .init(origin: .zero, size: v.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
    w.appearance = v.appearance; w.contentView = v
    v.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
    v.cacheDisplay(in: v.bounds, to: rep)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[i + 1]))
    exit(0)
}

// One copy is enough.
if let id = Bundle.main.bundleIdentifier, NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0 != .current }) { exit(0) }
let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.run()
