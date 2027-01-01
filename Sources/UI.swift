import AppKit
import ServiceManagement
import SwiftUI


final class Model: ObservableObject {
    let updater = Updater()
    @Published var snap = Snapshot()
    @Published var open: String?            // the row whose buttons show
    @Published var chrome: Chrome.State?    // nil while Chrome isn't running
    @Published var language = Language.choice
    var onAccept: (Item) -> Void = { _ in }
    var onTab: (Item, Bool) -> Void = { _, _ in }      // show, or close
    var onChrome: (Bool) -> Void = { _ in }            // turn on or retry; or turn off
    var onLanguage: (Language) -> Void = { _ in }
    var dismiss: () -> Void = {}
}

struct Row: View {
    enum Metric { case unusual, cpu, mem, page }
    let item: Item, metric: Metric
    @ObservedObject var model: Model
    @State private var hover = false
    private var rowID: String { "\(metric)" + item.id.key }

    private var values: [(String, Bool)] {
        switch metric {
        case .cpu: return [(percent(item.cpu), item.highCPU)]
        case .mem: return [(bytes(item.mem), item.highMem)]
        case .page: return [(percent(item.cpu) + "  ·  " + bytes(item.mem), item.unusual)]
        case .unusual: return (item.highCPU ? [(percent(item.cpu), true)] : []) + (item.highMem ? [(bytes(item.mem), true)] : [])
        }
    }
    private var detail: String {
        guard metric == .unusual else { return item.id.detail }
        var usual: [String] = []
        if item.highCPU, let u = item.usualCPU { usual.append(u < 1 ? tr("under ", "меньше ") + whole(1) : tr("up to ", "до ") + percent(u)) }
        if item.highMem, let u = item.usualMem { usual.append(tr("up to ", "до ") + bytes(u)) }
        return [item.id.detail, usual.isEmpty ? "" : tr("usually ", "обычно ") + usual.joined(separator: ", ")].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 9) {
                icon.frame(width: 20, height: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.id.name).lineLimit(1).truncationMode(.tail)
                    if !detail.isEmpty, metric == .unusual || item.id.kind == .tab || model.open == rowID {
                        Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(metric == .unusual ? 2 : 1)
                    }
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 1) {
                    ForEach(values, id: \.0) { v in
                        Text(v.0).monospacedDigit().fontWeight(v.1 ? .semibold : .regular).foregroundStyle(v.1 ? Color.orange : .primary)
                    }
                }
            }
            if model.open == rowID { actions.padding(.leading, 29) }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(hover || model.open == rowID ? 0.08 : 0)))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { model.open = model.open == rowID ? nil : rowID }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
        .help(item.id.name)
    }

    @ViewBuilder private var icon: some View {
        if let app = item.id.appPath {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app)).resizable()
        } else {
            Image(systemName: item.id.kind == .system ? "gearshape" : "terminal").font(.system(size: 14)).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var actions: some View {
        VStack(alignment: .leading, spacing: 6) {
            if item.id.key == "proc:WindowServer" {
                Text(tr("Grows when something keeps moving in a visible window. Look for it among the apps and tabs.", "Растёт, когда в видимом окне всё время что-то движется. Ищи виновника среди приложений и вкладок."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if item.id.kind == .system {
                Text(tr("Part of macOS or a system service. It can't be quit from here.", "Часть macOS или системная служба. Завершать её отсюда нельзя."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 6) {
                if item.id.tab != nil {
                    Button(tr("Go to Tab", "Перейти")) { model.dismiss(); model.onTab(item, true) }
                    Button(tr("Close Tab", "Закрыть вкладку")) { model.open = nil; model.onTab(item, false) }
                } else if item.id.kind == .app, let app = item.id.appPath {
                    Button(tr("Show", "Показать")) { model.dismiss(); Actions.show(app) }
                    Button(tr("Quit", "Завершить")) { model.dismiss(); Actions.quit(app) }
                } else if item.id.kind == .process {
                    Button(tr("Quit…", "Завершить…")) { model.dismiss(); Actions.kill(item) }
                }
                if item.unusual { Button(tr("This Is Normal", "Это нормально")) { model.open = nil; model.onAccept(item) } }
            }
            .controlSize(.small)
        }
    }
}

/// The steps that let Chrome's tabs be named.
struct ChromeSetup: View {
    let state: Chrome.State
    @ObservedObject var model: Model

    private var text: String {
        switch state {
        case .off: return tr("Chrome tabs can be listed by name too. Chrome will ask you each time it starts, and show a bar saying that it's controlled by automated software: that is Tray Watcher.", "Вкладки Chrome тоже можно показывать по именам. Chrome будет спрашивать разрешение при каждом запуске и покажет полосу, что им управляет автоматизированное ПО: это и есть Tray Watcher.")
        case .noSwitch: return tr("In the Chrome page that opened, turn on “Allow remote debugging for this browser instance”.", "На открывшейся странице Chrome включи «Allow remote debugging for this browser instance».")
        case .asking: return tr("Chrome is asking for permission: click Allow. It asks again each time Chrome starts.", "Chrome просит разрешение: нажми «Разрешить». Он будет спрашивать при каждом своём запуске.")
        case .refused: return tr("Chrome didn't allow the connection, so its tabs have no names.", "Chrome не разрешил подключение, поэтому вкладки без имён.")
        case .on: return ""
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                if state == .off { Button(tr("Name Chrome Tabs…", "Называть вкладки Chrome…")) { model.onChrome(true) } }
                if state == .noSwitch { Button(tr("Open That Page", "Открыть эту страницу")) { model.onChrome(true) } }
                if state == .refused { Button(tr("Ask Again", "Спросить ещё раз")) { model.onChrome(true) } }
                if state == .noSwitch || state == .refused { Button(tr("Not Now", "Не сейчас")) { model.onChrome(false) } }
            }.controlSize(.small)
        }
        .padding(.leading, 37).padding(.trailing, 8).padding(.vertical, 5)
    }
}

struct Panel: View {
    @ObservedObject var model: Model
    @State private var atLogin = SMAppService.mainApp.status == .enabled

    private func total(_ s: Snapshot) -> String {
        let cpu = whole(s.cpu), used = Int((s.memUsed / GB).rounded()), all = Int((s.memTotal / GB).rounded())
        return tr("In all: processor \(cpu), memory \(used) of \(all) GB", "Всего: процессор \(cpu), память \(used) из \(all) ГБ")
    }

    private func section(_ title: String, _ note: String = "") -> some View {
        HStack { Text(title).fontWeight(.semibold); Spacer(); Text(note) }
            .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 2)
    }

    var body: some View {
        let s = model.snap, odd = s.unusual
        VStack(alignment: .leading, spacing: 0) {
            if !s.ready {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text(tr("Measuring…", "Измеряю…")).foregroundStyle(.secondary) }.padding(12)
            } else {
                if odd.isEmpty {
                    Label(tr("All as usual", "Всё как обычно"), systemImage: "checkmark.circle").foregroundStyle(.secondary).padding(.horizontal, 8).padding(.vertical, 8)
                } else {
                    section(tr("Unusually high", "Необычно много"))
                    ForEach(odd.prefix(6), id: \.id.key) { Row(item: $0, metric: .unusual, model: model) }
                }
                Divider().padding(.vertical, 4)
                section(tr("Processor", "Процессор"), tr("100% is one core", "100\u{00a0}% — одно ядро"))
                ForEach(s.programs.sorted { $0.cpu > $1.cpu }.prefix(5), id: \.id.key) { Row(item: $0, metric: .cpu, model: model) }
                section(tr("Memory", "Память"))
                ForEach(s.programs.sorted { $0.mem > $1.mem }.prefix(5), id: \.id.key) { Row(item: $0, metric: .mem, model: model) }
            }
            if s.ready, !s.pages.isEmpty {
                section(tr("Browser tabs", "Вкладки браузера"), tr("processor · memory", "процессор · память"))
                ForEach(s.pages.prefix(5), id: \.id.key) { Row(item: $0, metric: .page, model: model) }
                if let c = model.chrome, c != .on { ChromeSetup(state: c, model: model) }
            }
            Divider().padding(.vertical, 4)
            HStack(spacing: 10) {
                if s.ready { Text(total(s)).font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Menu {
                    Toggle(tr("Open at Login", "Запускать при входе"), isOn: Binding(get: { atLogin }, set: { on in
                        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { NSAlert(error: error).runModal() }
                        atLogin = SMAppService.mainApp.status == .enabled
                    }))
                    if model.chrome != nil, model.chrome != .off { Button(tr("Stop Naming Chrome Tabs", "Не называть вкладки Chrome")) { model.onChrome(false) } }
                    Picker(tr("Language", "Язык"), selection: Binding(get: { model.language }, set: { model.onLanguage($0) })) {
                        ForEach(Language.allCases, id: \.self) { Text($0.title) }
                    }
                    Divider()
                    if model.updater.possible {
                        Toggle(tr("Update Automatically", "Обновлять автоматически"), isOn: Binding(get: { Updater.automatic }, set: { Updater.automatic = $0; model.objectWillChange.send() }))
                        Button(tr("Check for Updates…", "Проверить обновления…")) { model.dismiss(); model.updater.check() }
                    }
                    Text(tr("Version ", "Версия ") + Updater.version)
                    Divider()
                    Button(tr("Activity Monitor", "Мониторинг системы")) { model.dismiss(); NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")) }
                    Divider()
                    Button(tr("Quit Tray Watcher", "Выйти из Tray Watcher")) { NSApp.terminate(nil) }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel(tr("More", "Ещё"))
            }
            .padding(.horizontal, 8).padding(.bottom, 2)
        }
        .padding(8).frame(width: 350)
        .onAppear { atLogin = SMAppService.mainApp.status == .enabled }
    }
}

enum Actions {
    private static func running(_ app: String) -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { $0.bundleURL?.path == app }
    }
    static func show(_ app: String) { running(app)?.activate() }

    /// A polite quit: the app may still ask about unsaved work.
    static func quit(_ app: String) { running(app)?.terminate() }

    static func kill(_ item: Item) {
        let a = NSAlert()
        a.messageText = tr("Quit “\(item.id.name)”?", "Завершить «\(item.id.name)»?")
        a.informativeText = item.id.detail + (item.pids.count > 1 ? tr(". Processes: ", ". Процессов: ") + "\(item.pids.count)." : ".") + tr(" Unsaved work may be lost.", " Несохранённое может пропасть.")
        a.addButton(withTitle: tr("Quit", "Завершить")); a.addButton(withTitle: tr("Cancel", "Отмена"))
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertFirstButtonReturn else { return }
        // A process may have ended while the question was open, and its number may be another's now.
        let now = Dictionary(Processes.all().map { ($0.pid, $0) }, uniquingKeysWith: { x, _ in x })
        for pid in item.pids {
            guard let p = now[pid], p.uid == getuid(), Naming.identify(p, ownerPath: now[Processes.owner(pid)]?.path).key == item.id.key else { continue }
            Darwin.kill(pid, SIGTERM)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let model = Model()
    private let queue = DispatchQueue(label: "tray-watcher", qos: .utility)
    private let engine = Engine(file: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Tray Watcher/habits.json"))
    private var status: NSStatusItem!
    private let popover = NSPopover()
    private var timer: Timer?
    private var refreshed = Date.distantPast

    func applicationDidFinishLaunching(_ n: Notification) {
        guard FirstLaunch.settle() else { return }
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.autosaveName = "tray-watcher"
        status.button?.action = #selector(toggle); status.button?.target = self
        popover.behavior = .transient; popover.delegate = self
        let host = NSHostingController(rootView: Panel(model: model))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        model.dismiss = { [weak self] in self?.popover.performClose(nil) }
        model.onAccept = { [weak self] item in self?.queue.async { self?.engine.accept(item); self?.measure() } }
        model.onTab = { [weak self] item, show in
            guard let t = item.id.tab, let app = item.id.appPath else { return }
            self?.queue.async {
                guard let b = self?.engine.browsers.first(where: { $0.appPath == app }) else { return }
                if show { b.activate(t); DispatchQueue.main.async { Actions.show(app) } } else { b.close(t) }
            }
        }
        model.onChrome = { [weak self] on in
            Chrome.wanted = on
            if on, self?.model.chrome != .refused { NSWorkspace.shared.open([URL(string: Chrome.settings)!], withApplicationAt: URL(fileURLWithPath: self?.engine.chrome.appPath ?? ""), configuration: NSWorkspace.OpenConfiguration()) }
            self?.queue.async { self?.engine.chrome.retry(); self?.measure() }
        }
        model.onLanguage = { [weak self] l in
            Language.choice = l
            self?.model.language = l
            self?.queue.async { self?.engine.rename(); self?.measure() }
        }
        show(Snapshot())
        queue.async { self.measure() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.queue.async { self.measure() } }
        schedule(10)
        // Not while the panel is open. And a restart makes Chrome ask for its permission again, so that waits too, but not for ever.
        let started = Date()
        model.updater.notNow = { [weak self] in
            guard let self else { return false }
            return self.popover.isShown || (self.model.chrome == .on && Date().timeIntervalSince(started) < 3 * 86400)
        }
        model.updater.start()
    }

    private func schedule(_ every: Double) {
        timer?.invalidate()
        let t = Timer(timeInterval: every, repeats: true) { [weak self] _ in self?.queue.async { self?.measure() } }
        t.tolerance = every / 10
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func measure() {
        guard let snap = engine.look() else { return }
        let chrome = snap.pages.contains { $0.id.appPath == engine.chrome.appPath } ? engine.chrome.state : nil
        DispatchQueue.main.async { self.model.snap = snap; self.model.chrome = chrome; self.show(snap) }
        if Date().timeIntervalSince(refreshed) > 30 { refreshed = Date(); engine.browsers.forEach { $0.refresh() } }
    }

    private func show(_ s: Snapshot) {
        guard let b = status.button else { return }
        let worst = s.unusual.first
        let image = NSImage(systemSymbolName: worst == nil ? "gauge.with.dots.needle.33percent" : "gauge.with.dots.needle.100percent", accessibilityDescription: "Tray Watcher")
        b.image = worst == nil ? image : image?.withSymbolConfiguration(.init(paletteColors: [.systemOrange]))
        // No text beside it: a wider item may not fit next to the notch, and macOS then hides it, just when it is needed.
        b.toolTip = worst.map { "\($0.id.name): \(tr("unusually high", "необычно много")), " + ($0.highCPU ? percent($0.cpu) : bytes($0.mem)) } ?? "Tray Watcher: " + tr("all as usual", "всё как обычно")
    }

    @objc private func toggle() {
        if popover.isShown { popover.performClose(nil); return }
        guard let b = status.button else { return }
        model.open = nil
        popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        queue.async { self.measure() }
        schedule(3)
    }
    func popoverDidClose(_ n: Notification) { schedule(10) }
    func applicationWillTerminate(_ n: Notification) { if status != nil { queue.sync { engine.save() } } }
}
