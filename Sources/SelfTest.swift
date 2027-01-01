import Foundation

func selfTest() -> Bool {
    var ok = true
    func check(_ c: Bool, _ what: String) { print((c ? "ok   " : "FAIL ") + what); if !c { ok = false } }

    check(abs((Processes.seconds("1900:32.81") ?? 0) - 114032.81) < 0.001, "ps time, minutes")
    check(Processes.seconds("2-03:04:05") == 183845, "ps time, days")
    let p = Processes.parse("  437     0 1900:32.79 329600 /Applications/My App.app/Contents/MacOS/My App")
    check(p?.pid == 437 && p?.exe == "My App", "ps line with spaces in the path")
    check(Naming.appPath("/Applications/A.app/Contents/Frameworks/B.app/Contents/MacOS/B") == "/Applications/A.app", "outermost app")
    check(Naming.script(["python3", "-I", "/x/server.py", "a"]) == "server.py" && Naming.script(["node", "-e", "1"]) == nil, "script name")

    func proc(_ pid: pid_t, _ cpu: Double, _ path: String = "/opt/x/worker", mem: UInt64 = 100 << 20) -> Proc { Proc(pid: pid, uid: getuid(), cpu: cpu, mem: mem, path: path) }
    /// Runs an engine through stretches of (seconds, % of a core, bytes) and answers what was flagged at the end of each.
    func play(_ e: Engine, _ parts: [(Double, Double, Double)], path: String = "/opt/x/worker") -> [Item] {
        var t = e.previous.time ?? 0, cpu = e.previous.cpu[9001] ?? 0, out: [Item] = []
        for (secs, load, mem) in parts {
            var s = Snapshot()
            for _ in 0..<Int(secs / 10) { t += 10; cpu += load / 10; s = e.step([proc(9001, cpu, path, mem: UInt64(mem))], at: t) }
            out.append(s.items[0])
        }
        return out
    }
    let m = 200.0 * 1_048_576
    var r = play(Engine(file: nil), [(120, 3, m), (30, 90, m), (60, 90, m), (120, 3, m)])
    check(!r[0].unusual && !r[1].highCPU && r[2].highCPU && !r[3].highCPU, "short burst ignored, a minute flagged, then cleared")
    check(abs(r[2].cpu - 90) < 1, "average is right: \(r[2].cpu)")
    let busy = Engine(file: nil)
    r = play(busy, [(30 * 3600, 80, m), (300, 85, m), (300, 230, m)])
    check(!r[1].highCPU, "always busy becomes usual (usual \(Int(r[1].usualCPU ?? -1)) %)")
    check(r[2].highCPU, "much more than its usual is flagged")
    r = play(Engine(file: nil), [(7200, 2, m), (120, 2, 1.2 * GB), (60, 2, 2 * GB)])
    check(!r[1].highMem && r[2].highMem, "memory: small ignored, big growth flagged")
    let acc = Engine(file: nil)
    r = play(acc, [(7200, 2, m), (120, 70, m)])
    check(r[1].highCPU, "flagged before it is accepted")
    acc.accept(r[1])
    r = play(acc, [(60, 70, m), (120, 200, m)])
    check(!r[0].highCPU && r[1].highCPU, "accepted level is quiet, far above it isn't")
    let ardia = Ardia(), chrome = Chrome()
    let page = ardia.appPath + "/Contents/X/Chromium Helper (Aperitif Renderer).app/Contents/MacOS/Chromium Helper (Aperitif Renderer)"
    check(ardia.isPage(page) && !chrome.isPage(page), "Ardia page recognised")
    let cpage = "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/159/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)"
    check(chrome.isPage(cpage.replacingOccurrences(of: "(Renderer)", with: "(Aperitif Renderer)")), "the same in Chrome 159, which names them anew")
    check(chrome.isPage(cpage) && !ardia.isPage(cpage) && !chrome.isPage(cpage.replacingOccurrences(of: " (Renderer)", with: "")), "Chrome page recognised, its other helpers aren't pages")
    let times = ["a": 10.5, "b": 20, "c": 99]
    let open = Dictionary(uniqueKeysWithValues: ["a", "b", "c"].map { ($0, Tab(id: $0, title: $0, url: "https://\($0).com/x")) })
    let map = Browser.match(times, open, before: [proc(1, 10.4), proc(2, 20), proc(3, 20)], after: [proc(1, 10.6), proc(2, 20), proc(3, 20)])
    check(map[1]?.first?.id == "a" && map.count == 1, "tabs matched by CPU time; doubtful ones are left out")
    func item(_ key: String, _ cpu: Double, _ mem: Double, _ kind: Identity.Kind, _ app: String?) -> Item { Item(id: Identity(key: key, name: key, detail: "", kind: kind, appPath: app), cpu: cpu, mem: mem, pids: [1]) }
    var sn = Snapshot(); sn.items = [item("app:" + ardia.appPath, 10, 1, .app, ardia.appPath), item("tab:x", 30, 2, .tab, ardia.appPath), item("pages:Ardia", 5, 3, .app, ardia.appPath), item("app:/Z.app", 1, 1, .app, "/Z.app")]
    check(sn.programs.count == 2 && sn.programs[0].cpu == 45 && sn.programs[0].mem == 6 && sn.pages.map(\.id.key) == ["tab:x", "pages:Ardia"], "the browser is counted with its tabs, tabs are listed apart")
    check(Limits.cpu(nil, .tab) == 20 && Limits.cpu(nil, .app) == 50, "limits without history")
    check(!Engine.stored("tab:bank.com").contains("bank"), "sites are stored hashed")
    check(Updater.isNewer("1.10.0", than: "1.9.1") && !Updater.isNewer("1.0.0", than: "1.0.0") && !Updater.isNewer("1.0.9", than: "1.1.0"), "versions compared as numbers")
    check(Updater.version(in: URL(string: Updater.repository + "/releases/tag/v1.2.3")!) == "1.2.3" && Updater.version(in: URL(string: Updater.repository + "/releases")!) == nil, "version read from a release's address")
    let other = URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")
    check(!Updater.isSigned(other, team: "4WBMGP6C2S", id: "dev.kcrz.tray-watcher"), "someone else's signature is refused")
    check(FirstLaunch.isInstalled(URL(fileURLWithPath: "/Applications/Tray Watcher.app")) && !FirstLaunch.isInstalled(URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/y/d/Tray Watcher.app")), "a temporary place isn't Applications")
    return ok
}
