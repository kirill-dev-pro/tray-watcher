import CryptoKit
import Foundation

let GB = 1_073_741_824.0

/// How often each level was seen, in seconds, on a logarithmic scale.
struct Histogram: Codable {
    var bins: [Int: Double] = [:]
    var total: Double { bins.values.reduce(0, +) }

    mutating func add(_ v: Double, seconds: Double) {
        bins[Int(log2(1 + max(0, v)) * 4), default: 0] += seconds
        if total > 14 * 86400 { bins = bins.mapValues { $0 / 2 }.filter { $0.value > 1 } }   // old habits fade
    }

    /// The level it stays under 90% of the time, or nil while less than an hour is known.
    var usual: Double? {
        let all = total
        guard all >= 3600 else { return nil }
        var sum = 0.0
        for (bin, s) in bins.sorted(by: { $0.key < $1.key }) {
            sum += s
            if sum >= all * 0.9 { return pow(2, (Double(bin) + 0.5) / 4) - 1 }
        }
        return nil
    }
}

struct Habit: Codable {
    var cpu = Histogram(), mem = Histogram()     // % of a core; MB
    var okCPU = 0.0, okMem = 0.0                 // what the user called normal
    var flagged = 0.0                            // seconds it has been unusual
    var seen = Date()
}

/// What counts as unusual. CPU in % of one core, memory in bytes.
enum Limits {
    static func cpu(_ h: Habit?, _ kind: Identity.Kind) -> Double {
        let usual = h?.cpu.usual
        let base = kind == .tab ? max(20, 2.5 * (usual ?? 5)) : usual.map { max(30, 2.5 * $0) } ?? 50
        return max(base, 1.5 * (h?.okCPU ?? 0))
    }
    static func mem(_ h: Habit?, _ kind: Identity.Kind) -> Double {
        let usual = h?.mem.usual.map { $0 * 1_048_576 }
        let base: Double
        if let u = usual { base = max(1.5 * GB, min(2 * u, max(1.5 * u, u + 4 * GB))) } else { base = kind == .tab ? 1.5 * GB : 6 * GB }
        return max(base, 1.5 * (h?.okMem ?? 0))
    }
}

struct Item: Equatable {
    var id: Identity
    var cpu: Double, mem: Double        // the last minute's average; now
    var pids: [pid_t]
    var usualCPU: Double?, usualMem: Double?
    var highCPU = false, highMem = false
    var unusual: Bool { highCPU || highMem }
    var isPage: Bool { id.kind == .tab || id.key.hasPrefix("pages:") }
    static func == (a: Item, b: Item) -> Bool { a.id == b.id && a.cpu == b.cpu && a.mem == b.mem && a.unusual == b.unusual }
}

struct Snapshot {
    var items: [Item] = []
    var cpu = 0.0                       // % of the whole processor
    var memUsed = 0.0, memTotal = Double(ProcessInfo.processInfo.physicalMemory)
    var ready = false
    /// Tabs, and what else runs pages; the heaviest first.
    var pages: [Item] {
        items.filter(\.isPage).sorted { $0.cpu / 100 + $0.mem / (8 * GB) > $1.cpu / 100 + $1.mem / (8 * GB) }
    }
    /// Everything else, with a browser's tabs counted in the browser.
    var programs: [Item] {
        let p = pages
        return items.filter { !$0.isPage }.map { i in
            let own = p.filter { $0.id.appPath == i.id.appPath }
            guard i.id.kind == .app, !own.isEmpty else { return i }
            var all = i
            all.id.detail = tr("with its tabs", "вместе с вкладками")
            all.cpu += own.reduce(0) { $0 + $1.cpu }; all.mem += own.reduce(0) { $0 + $1.mem }
            return all
        }
    }
    /// Worst first: how many times over its limit.
    var unusual: [Item] { items.filter(\.unusual).sorted { max($0.cpu / 100, $0.mem / (8 * GB)) > max($1.cpu / 100, $1.mem / (8 * GB)) } }
}

final class Engine {
    private struct Sample { let dt: Double, cpu: Double }       // seconds passed, CPU seconds used
    private var last: [pid_t: Double] = [:]
    private var lastTime: Double?
    private var samples: [String: [Sample]] = [:]
    private var flags: [String: (cpu: Bool, mem: Bool)] = [:]
    private var named: [pid_t: (path: String, id: Identity)] = [:]
    private(set) var habits: [String: Habit] = [:]
    let chrome = Chrome()
    lazy var browsers: [Browser] = [Ardia(), chrome]
    private let file: URL?
    private var saved = Date()

    init(file: URL?) {
        self.file = file
        if let file, let d = try? Data(contentsOf: file), let h = try? JSONDecoder().decode([String: Habit].self, from: d) { habits = h }
    }

    /// Sites are stored hashed, so the file is no browsing history.
    static func stored(_ key: String) -> String {
        key.hasPrefix("tab:") ? "tab:" + SHA256.hash(data: Data(key.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined() : key
    }

    private func identify(_ p: Proc, _ paths: [pid_t: String]) -> Identity {
        if let b = browsers.first(where: { $0.isPage(p.path) }) { b.see(p.path); return b.identity(p) }
        if let n = named[p.pid], n.path == p.path { return n.id }
        var id = Naming.identify(p, ownerPath: paths[Processes.owner(p.pid)])
        if id.kind == .app, browsers.contains(where: { $0.appPath == id.appPath }) { id.detail = tr("the browser itself, without tabs", "сам браузер, без вкладок") }
        named[p.pid] = (p.path, id)
        return id
    }

    func step(_ procs: [Proc], at now: Double) -> Snapshot {
        var snap = Snapshot()
        let paths = Dictionary(procs.map { ($0.pid, $0.path) }, uniquingKeysWith: { a, _ in a })
        let alive = Set(paths.keys)
        named = named.filter { alive.contains($0.key) }
        browsers.forEach { $0.forget(except: alive) }

        let dt = lastTime.map { now - $0 } ?? 0
        let usable = dt > 0.5 && dt < 90             // longer: the Mac slept
        if !usable { samples = [:] }

        var groups: [String: (id: Identity, cpu: Double, mem: Double, pids: [pid_t])] = [:]
        var all = 0.0
        for p in procs {
            let id = identify(p, paths)
            let used = usable ? max(0, p.cpu - (last[p.pid] ?? 0)) : 0      // a new process did all its work since
            all += used
            var g = groups[id.key] ?? (id, 0, 0, [])
            g.cpu += used; g.mem += Double(p.mem); g.pids.append(p.pid)
            groups[id.key] = g
        }
        last = Dictionary(procs.map { ($0.pid, $0.cpu) }, uniquingKeysWith: { a, _ in a })
        lastTime = now

        samples = samples.filter { groups[$0.key] != nil }
        flags = flags.filter { groups[$0.key] != nil }
        for (key, g) in groups {
            if usable { samples[key, default: []].append(Sample(dt: dt, cpu: g.cpu)) }
            var s = samples[key] ?? []
            while s.reduce(0, { $0 + $1.dt }) > 330 { s.removeFirst() }
            samples[key] = s
            let (minute, known) = Self.average(s, 60), (five, known5) = Self.average(s, 300)
            let store = Self.stored(key), habit = habits[store], was = flags[key] ?? (false, false)
            var item = Item(id: g.id, cpu: minute, mem: g.mem, pids: g.pids, usualCPU: habit?.cpu.usual, usualMem: habit?.mem.usual.map { $0 * 1_048_576 })
            let longHigh = known5 >= 280 && five >= 100 && five >= 1.5 * max(item.usualCPU ?? 0, habit?.okCPU ?? 0)
            item.highCPU = known >= 50 && (minute >= Limits.cpu(habit, g.id.kind) * (was.cpu ? 0.7 : 1) || longHigh)
            item.highMem = g.mem >= Limits.mem(habit, g.id.kind) * (was.mem ? 0.85 : 1)
            flags[key] = (item.highCPU, item.highMem)
            if usable, known >= 50 { learn(store, item, dt) }
            snap.items.append(item)
        }
        snap.cpu = usable ? all / dt / Double(ProcessInfo.processInfo.processorCount) * 100 : 0
        snap.memUsed = Self.memoryUsed()
        snap.ready = usable
        if Date().timeIntervalSince(saved) > 600 { save() }
        return snap
    }

    /// What is unusual isn't learned at first, or it would soon look normal. After six hours it is.
    private func learn(_ key: String, _ item: Item, _ dt: Double) {
        if item.cpu < 1, item.mem < 0.1 * GB, habits[key] == nil { return }
        var h = habits[key] ?? Habit()
        h.seen = Date()
        if item.unusual { h.flagged += dt } else { h.flagged = max(0, h.flagged - dt / 4) }
        if !item.unusual || h.flagged > 6 * 3600 {
            h.cpu.add(item.cpu, seconds: dt)
            h.mem.add(item.mem / 1_048_576, seconds: dt)
        }
        habits[key] = h
    }

    func accept(_ item: Item) {
        var h = habits[Self.stored(item.id.key)] ?? Habit()
        if item.highCPU { h.okCPU = max(h.okCPU, item.cpu) }
        if item.highMem { h.okMem = max(h.okMem, item.mem) }
        habits[Self.stored(item.id.key)] = h
        flags[item.id.key] = nil
        save()
    }

    func save() {
        saved = Date()
        guard let file else { return }
        habits = habits.filter { Date().timeIntervalSince($0.value.seen) < 30 * 86400 }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(habits).write(to: file, options: .atomic)
    }

    /// Measures, then names the pages worth naming for the next time.
    func look() -> Snapshot? {
        let old = (cpu: last, time: lastTime), procs = Processes.all(), now = ProcessInfo.processInfo.systemUptime
        guard !procs.isEmpty else { return nil }
        let snap = step(procs, at: now)
        for b in browsers {
            b.tick(running: procs.contains { b.isPage($0.path) })
            b.resolve(b.nameless(procs, since: old.cpu, dt: now - (old.time ?? now)))
        }
        return snap
    }
    /// The last time and CPU seconds, for the tests.
    var previous: (cpu: [pid_t: Double], time: Double?) { (last, lastTime) }

    /// Names are made in the language of the moment.
    func rename() { named = [:] }

    private static func average(_ s: [Sample], _ window: Double) -> (Double, Double) {
        var t = 0.0, c = 0.0
        for x in s.reversed() where t < window { t += x.dt; c += x.cpu }
        return (t > 0 ? c / t * 100 : 0, t)
    }

    static func memoryUsed() -> Double {
        var v = vm_statistics64(), n = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &v) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &n) } }
        guard r == KERN_SUCCESS else { return 0 }
        return Double(UInt64(v.internal_page_count) - min(UInt64(v.purgeable_count), UInt64(v.internal_page_count)) + UInt64(v.wire_count) + UInt64(v.compressor_page_count)) * Double(vm_kernel_page_size)
    }
}
