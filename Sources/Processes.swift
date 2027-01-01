import AppKit
import Darwin

struct Proc {
    let pid: pid_t, uid: uid_t
    let cpu: Double          // seconds used since the process started
    let mem: UInt64
    let path: String
    var exe: String { (path as NSString).lastPathComponent }
}

/// Runs a program and returns what it printed, or nil if it failed or took too long.
func run(_ path: String, _ args: [String], timeout: Double = 15) -> Data? {
    let p = Process(), out = Pipe(), err = Pipe()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    p.standardOutput = out
    p.standardError = err
    p.standardInput = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return nil }
    let kill = DispatchWorkItem { if p.isRunning { p.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: kill)
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    kill.cancel()
    if p.terminationStatus == 0 { return data }
    let why = String(decoding: err.fileHandleForReading.availableData.prefix(600), as: UTF8.self)
    NSLog("Tray Watcher: %@ %@ ended with %d: %@", (path as NSString).lastPathComponent, args.prefix(2).joined(separator: " "), p.terminationStatus, why)
    return nil
}

enum Processes {
    /// `ps` is used because it may read every process, root's included; an ordinary app may not.
    static func all() -> [Proc] {
        guard let data = run("/bin/ps", ["-Axo", "pid=,uid=,time=,rss=,comm="]) else { return [] }
        return String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap(parse)
    }

    static func parse(_ line: Substring) -> Proc? {
        let f = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true)
        guard f.count == 5, let pid = pid_t(f[0]), let uid = uid_t(f[1]), let cpu = seconds(f[2]), let rss = UInt64(f[3]) else { return nil }
        let path = f[4].trimmingCharacters(in: .whitespaces)
        let own = uid == getuid() ? usage(pid) : nil
        return Proc(pid: pid, uid: uid, cpu: own?.cpu ?? cpu, mem: own?.mem ?? rss * 1024, path: path)
    }

    /// "1900:32.81", "01:02:03.45" or "2-03:04:05"
    static func seconds(_ s: Substring) -> Double? {
        var days = 0.0, rest = s
        if let dash = s.firstIndex(of: "-") {
            guard let d = Double(s[..<dash]) else { return nil }
            days = d; rest = s[s.index(after: dash)...]
        }
        var total = 0.0
        for part in rest.split(separator: ":") {
            guard let n = Double(part) else { return nil }
            total = total * 60 + n
        }
        return days * 86400 + total
    }

    private static let tick: Double = { var t = mach_timebase_info(); mach_timebase_info(&t); return Double(t.numer) / Double(t.denom) / 1e9 }()

    /// CPU seconds, far finer than `ps` has them, and the number Activity Monitor shows as Memory. Only for the user's own processes.
    static func usage(_ pid: pid_t) -> (cpu: Double, mem: UInt64)? {
        var info = rusage_info_v2()
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
        }
        return r == 0 ? (Double(info.ri_user_time + info.ri_system_time) * tick, info.ri_phys_footprint) : nil
    }

    private typealias Responsible = @convention(c) (pid_t) -> pid_t
    private static let responsible: Responsible? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
        .map { unsafeBitCast($0, to: Responsible.self) }

    /// The app a helper process works for, as Activity Monitor groups them.
    static func owner(_ pid: pid_t) -> pid_t {
        guard let r = responsible?(pid), r > 0 else { return pid }
        return r
    }

    static func arguments(_ pid: pid_t) -> [String] {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0, size > 4 else { return [] }
        let argc = Int(buf.withUnsafeBytes { $0.load(as: Int32.self) })
        var i = 4
        while i < size, buf[i] != 0 { i += 1 }      // the executable's path
        while i < size, buf[i] == 0 { i += 1 }
        return buf[i..<size].split(separator: 0, maxSplits: argc, omittingEmptySubsequences: false).prefix(argc).map { String(decoding: $0, as: UTF8.self) }
    }
}

/// What a process is shown as.
struct Identity: Equatable {
    enum Kind { case app, tab, process, system }
    var key: String, name: String, detail: String
    var kind: Kind
    var appPath: String?
    var tab: Tab?
}

enum Naming {
    /// What system processes do, in words; several of one kind are one row.
    private static let friendly: [(exes: [String], en: String, ru: String)] = [
        (["WindowServer"], "Screen drawing", "Отрисовка экрана"),
        (["mds", "mds_stores", "mdworker", "mdworker_shared"], "Spotlight indexing", "Поиск Spotlight"),
        (["backupd"], "Time Machine", "Time Machine"), (["coreaudiod"], "Sound", "Звук"),
        (["photoanalysisd"], "Photo analysis", "Анализ фотографий"), (["mediaanalysisd"], "Photo and video analysis", "Анализ фото и видео"),
        (["bird"], "iCloud Drive", "iCloud Drive"), (["cloudd"], "iCloud", "iCloud"), (["softwareupdated"], "macOS updates", "Обновление macOS"),
        (["syspolicyd"], "App checks", "Проверка приложений"), (["XprotectService"], "XProtect", "Защита XProtect"),
        (["bluetoothd"], "Bluetooth", "Bluetooth"), (["airportd"], "Wi-Fi", "Wi-Fi"), (["launchd"], "Program launcher", "Запуск программ"),
        (["logd"], "System log", "Системный журнал"), (["fseventsd"], "File watching", "Слежение за файлами"),
    ]
    private static let groups = Dictionary(uniqueKeysWithValues: friendly.flatMap { f in f.exes.map { ($0, f) } })
    static let interpreters = ["python", "node", "ruby", "bun", "java", "deno", "perl", "osascript"]

    /// The outermost .app a path is in.
    static func appPath(_ path: String) -> String? {
        guard let r = path.range(of: ".app/") else { return nil }
        return String(path[..<r.lowerBound]) + ".app"
    }

    static func appName(_ app: String) -> String {
        let n = FileManager.default.displayName(atPath: app)
        return n.hasSuffix(".app") ? String(n.dropLast(4)) : n
    }

    static func isSystem(_ path: String) -> Bool {
        ["/System/", "/usr/libexec/", "/usr/sbin/", "/usr/bin/", "/sbin/", "/bin/", "/Library/Apple/"].contains { path.hasPrefix($0) }
    }

    static func script(_ args: [String]) -> String? {
        var it = args.dropFirst().makeIterator()
        while let a = it.next() {
            if a == "-m" { return it.next() }
            if ["-c", "-e", "-l"].contains(a) { return nil }
            if !a.hasPrefix("-") { return (a as NSString).lastPathComponent }
        }
        return nil
    }

    static func identify(_ p: Proc, ownerPath: String?) -> Identity {
        let exe = p.exe, low = exe.lowercased()
        let ownerApp = ownerPath.flatMap(appPath)
        let interpreter = interpreters.contains { low == $0 || (low.hasPrefix($0) && low.dropFirst($0.count).allSatisfy { $0.isNumber || $0 == "." }) }
        if !interpreter {
            if let own = appPath(p.path), !own.hasPrefix("/System/Library/") || ownerApp == own || ownerApp == nil {
                // A helper app inside or beside the app it works for.
                let app = ownerApp.map { own.hasPrefix($0) ? $0 : own } ?? own
                return Identity(key: "app:" + app, name: appName(app), detail: "", kind: .app, appPath: app)
            }
            if let app = ownerApp, isSystem(p.path), !p.path.hasPrefix("/usr/bin/"), !p.path.hasPrefix("/bin/") {
                return Identity(key: "app:" + app, name: appName(app), detail: "", kind: .app, appPath: app)
            }
        }
        let home = NSHomeDirectory() + "/"
        let via = ownerApp.map { tr(" · via ", " · через ") + appName($0) }      // or where it lives: "~/.hermes/tools"
            ?? (p.path.hasPrefix(home) ? " · ~/" + p.path.dropFirst(home.count).split(separator: "/").dropLast().prefix(2).joined(separator: "/") : "")
        if interpreter, let s = script(Processes.arguments(p.pid)) {
            return Identity(key: "proc:\(low):\(s)", name: s, detail: exe + via, kind: .process, appPath: nil)
        }
        let system = p.uid != getuid() || (isSystem(p.path) && ownerApp == nil)
        let nice = groups[exe]
        return Identity(key: "proc:" + (nice?.exes[0] ?? exe), name: nice.map { tr($0.en, $0.ru) } ?? exe,
                        detail: (nice == nil ? (system ? tr("system process", "системный процесс") : tr("process", "процесс")) : exe) + via, kind: system ? .system : .process, appPath: nil)
    }
}
