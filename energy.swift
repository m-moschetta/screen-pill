// Consumi: quanti watt usa il Mac, quanti ne dà l'alimentatore, se la batteria si sta davvero
// caricando, e quanto consuma ogni agente.
//
// "Collegato" non vuol dire "in carica": con un alimentatore piccolo e gli agenti al lavoro il Mac
// può consumare più di quanto riceve, e la batteria scende lo stesso. macOS non lo dice, i sensori sì.
//
// I watt del Mac vengono dai sensori (SMC), quelli degli agenti dall'energia che macOS attribuisce a
// ogni processo: è quella della CPU, senza schermo, GPU e rete. Non serve la password. I valori
// saltano di decine di watt in pochi secondi, quindi si mostra la media dell'ultimo minuto.

import AppKit
import IOKit

/// I watt del momento; nil quello che il Mac non dice.
struct Power {
    var system: Double?        // quanto consuma tutto il Mac
    var adapter: Double?       // quanto arriva dall'alimentatore
    var battery: Double?       // positivo: entra nella batteria; negativo: esce
    var adapterMax: Int?       // quanto può dare l'alimentatore collegato
    var devices: Double? = nil // quanto va ai dispositivi alimentati dalle porte USB-C; è già dentro `system`
}

/// Il consumo di un agente. Le conversazioni di Codex (o Droid, …) girano tutte nello stesso
/// processo: se ne lavorano più d'una, i watt sono di tutte insieme.
struct AgentPower {
    var watts: Double
    var sharedBy = 1
    var text: String { wattText(watts) + (sharedBy > 1 ? tr(" in \(sharedBy)", " across \(sharedBy)") : "") }
}

func wattText(_ w: Double) -> String {
    let v = abs(w)
    return v < 0.1 ? "<\(decimal(0.1)) W" : v < 9.95 ? "\(decimal(v)) W" : "\(Int(v.rounded())) W"
}
private func decimal(_ v: Double) -> String { String(format: "%.1f", v).replacingOccurrences(of: ".", with: tr(",", ".")) }

// MARK: - Sensori

/// Lettura dei sensori SMC in virgola mobile.
private final class SMC {
    private var conn: io_connect_t = 0

    init?() {
        let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard s != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(s) }
        guard IOServiceOpen(s, mach_task_self_, 0, &conn) == KERN_SUCCESS else { return nil }
    }
    deinit { IOServiceClose(conn) }

    private func call(_ input: [UInt8]) -> [UInt8]? {
        var input = input, out = [UInt8](repeating: 0, count: 80), n = 80
        guard IOConnectCallStructMethod(conn, 2, &input, 80, &out, &n) == KERN_SUCCESS, out[40] == 0 else { return nil }
        return out
    }

    /// Nella struttura di 80 byte: 0 chiave, 28 dimensione, 32 tipo, 40 esito, 42 comando, 48 dati.
    func read(_ key: String) -> Double? {
        var q = [UInt8](repeating: 0, count: 80)
        q.replaceSubrange(0..<4, with: key.utf8.reversed())
        q[42] = 9                                       // che tipo di valore è
        guard let info = call(q), Array(info[32..<36]) == Array("flt ".utf8.reversed()) else { return nil }
        q.replaceSubrange(28..<32, with: info[28..<32])
        q[42] = 5                                       // il valore
        guard let v = call(q) else { return nil }
        let f = Array(v[48..<52]).withUnsafeBytes { $0.loadUnaligned(as: Float.self) }
        return f.isFinite && f >= 0 && f < 1000 ? Double(f) : nil
    }
}

// MARK: - Misura

final class EnergyMeter {
    static let shared = EnergyMeter()
    private static let step: TimeInterval = 2, window: TimeInterval = 60

    private let queue = DispatchQueue(label: "schermo-agenti.energia", qos: .utility)
    private let lock = NSLock()
    private var timer: DispatchSourceTimer?
    private let smc = SMC()

    // Protetti da lock: li legge chi disegna.
    private var powers: [(at: Date, power: Power)] = []
    private var energy: [String: [(seconds: Double, joules: Double)]] = [:]
    private var roots: [pid_t: String] = [:]            // processo di partenza → agente (o app)

    // Solo sulla coda.
    private struct Proc: Hashable { var pid: pid_t; var start: Int }
    private struct Usage { var joules = 0.0, cpu = 0.0, childCPU = 0.0 }
    private var last: [Proc: (key: String, usage: Usage)] = [:]
    private var groups: [pid_t: String] = [:]           // gruppo di processi → agente
    private var known: Set<String> = []
    private var lastAt: UInt64?
    private var plugged: Bool?

    func start() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: Self.step, leeway: .milliseconds(500))
        // I watt del Mac saltano molto e leggerli non costa niente; i processi cambiano meno.
        var turn = 0
        t.setEventHandler { [weak self] in
            self?.samplePower()
            if turn % 3 == 0 { self?.sampleProcesses() }
            turn += 1
        }
        t.resume()
        timer = t
    }

    /// Per i comandi da terminale: due misure a distanza di qualche secondo.
    func measureNow(_ seconds: Double = 2) {
        queue.sync { self.sample() }
        Thread.sleep(forTimeInterval: seconds)
        queue.sync { self.sample() }
    }

    /// La media dell'ultimo minuto.
    func power() -> Power {
        lock.lock(); defer { lock.unlock() }
        func mean(_ k: KeyPath<Power, Double?>) -> Double? {
            let v = powers.compactMap { $0.power[keyPath: k] }
            return v.isEmpty ? nil : v.reduce(0, +) / Double(v.count)
        }
        return Power(system: mean(\.system), adapter: mean(\.adapter), battery: mean(\.battery), adapterMax: powers.last?.power.adapterMax,
                     devices: powers.last?.power.devices)
    }

    /// Dice quali processi seguire e aggiunge a ogni agente il suo consumo.
    func annotate(_ agents: [Agent]) -> [Agent] {
        var found: [pid_t: String] = [:]
        for a in agents {
            if let p = a.pid { found[p] = a.powerKey }
            // Antigravity e Grok Build lavorano dentro la loro app. Codex e Droid in un processo a
            // parte, che si riconosce dal nome (vedi sample).
            else if a.isActive, a.source == "Antigravity" || a.source == "Grok Build", let b = a.appBundle {
                for app in NSRunningApplication.runningApplications(withBundleIdentifier: b) { found[app.processIdentifier] = a.powerKey }
                if a.source == "Grok Build", let p = Self.grokDaemon() { found[p] = a.powerKey }
            }
        }
        let working = Dictionary(grouping: agents.filter { $0.isBusy }, by: \.powerKey).mapValues(\.count)
        lock.lock(); defer { lock.unlock() }
        roots = found
        return agents.map { a in
            guard a.isBusy, let e = energy[a.powerKey] else { return a }
            let seconds = e.reduce(0) { $0 + $1.seconds }
            guard seconds > 0 else { return a }
            var a = a
            a.power = AgentPower(watts: e.reduce(0) { $0 + $1.joules } / seconds, sharedBy: working[a.powerKey] ?? 1)
            return a
        }
    }

    private static func grokDaemon() -> pid_t? {
        let f = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".grok/agent-host-daemon/lifecycle/heartbeat.json")
        guard let d = try? Data(contentsOf: f), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let at = o["wallMs"] as? Double, Date().timeIntervalSince1970 - at / 1000 < 60 else { return nil }
        return (o["pid"] as? Int).map { pid_t($0) }
    }

    private func sample() {
        samplePower()
        sampleProcesses()
    }

    // MARK: Mac

    private func samplePower() {
        let (p, isPlugged) = readPower()
        lock.lock(); defer { lock.unlock() }
        // Attaccando o staccando la spina la media di prima non vale più.
        if isPlugged != plugged { powers = []; plugged = isPlugged }
        let now = Date()
        powers.append((now, p))
        powers.removeAll { now.timeIntervalSince($0.at) > Self.window }
    }

    private func readPower() -> (Power, plugged: Bool?) {
        var p = Power(system: smc?.read("PSTR"), adapter: smc?.read("PDTR"))
        let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard s != IO_OBJECT_NULL else { return (p, nil) }
        defer { IOObjectRelease(s) }
        func get(_ k: String) -> Any? { IORegistryEntryCreateCFProperty(s, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
        // macOS lo aggiorna una volta al minuto, già livellato. Sotto mezzo watt è un cavo o una chiavetta ferma.
        if let ports = get("PowerOutDetails") as? [[String: Any]] {
            let w = ports.reduce(0) { $0 + (($1["FilteredPower"] as? NSNumber)?.doubleValue ?? 0) } / 1000
            if w >= 0.5 && w < 200 { p.devices = w }
        }
        guard get("BatteryInstalled") as? Bool != false, let isPlugged = get("ExternalConnected") as? Bool else { return (p, nil) }
        if isPlugged {
            p.adapterMax = ((get("AdapterDetails") as? [String: Any])?["Watts"] as? NSNumber)?.intValue
        } else { p.adapter = 0 }
        if let sys = p.system, let ad = p.adapter {
            p.battery = ad - sys
        } else if let a = (get("InstantAmperage") as? NSNumber)?.int64Value, let v = (get("Voltage") as? NSNumber)?.int64Value {
            // Senza quei sensori resta la batteria, che macOS aggiorna una volta al minuto.
            p.battery = Double(a) * Double(v) / 1_000_000
            if p.system == nil, !isPlugged { p.system = -p.battery! }
        }
        return (p, isPlugged)
    }

    // MARK: Agenti

    private static let tick: Double = { var t = mach_timebase_info(); mach_timebase_info(&t); return Double(t.numer) / Double(t.denom) / 1e9 }()

    private static func usage(_ pid: pid_t) -> Usage? {
        var r = rusage_info_v6()
        let ok = withUnsafeMutablePointer(to: &r) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) } }
        guard ok == 0 else { return nil }
        return Usage(joules: Double(r.ri_energy_nj) / 1e9,
                     cpu: Double(r.ri_user_time + r.ri_system_time) * tick,
                     childCPU: Double(r.ri_child_user_time + r.ri_child_system_time) * tick)
    }

    private static func processes() -> [kinfo_proc] {
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_ALL], size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0 else { return [] }
        size += 64 * MemoryLayout<kinfo_proc>.stride       // ne possono nascere altri nel frattempo
        var list = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride)
        guard sysctl(&mib, 3, &list, &size, nil, 0) == 0 else { return [] }
        return Array(list.prefix(size / MemoryLayout<kinfo_proc>.stride))
    }

    /// Ogni processo appartiene all'agente più vicino fra i suoi antenati. Chi si stacca dal padre
    /// (un server, una build in background) resta dell'agente che l'ha avviato:
    /// lo si era già visto, o è nel gruppo di processi di un suo comando.
    private func sampleProcesses() {
        #if arch(arm64)      // gli Intel non misurano l'energia dei processi
        lock.lock(); var keys = roots; lock.unlock()
        var parent: [pid_t: pid_t] = [:], group: [pid_t: pid_t] = [:], starts: [pid_t: Int] = [:]
        for k in Self.processes() {
            let pid = k.kp_proc.p_pid, t = k.kp_proc.p_un.__p_starttime
            parent[pid] = k.kp_eproc.e_ppid
            group[pid] = k.kp_eproc.e_pgid
            starts[pid] = Int(t.tv_sec) * 1_000_000 + Int(t.tv_usec)
            let name = withUnsafeBytes(of: k.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if keys[pid] == nil { if name == "codex" { keys[pid] = "Codex" } else if name == "droid" { keys[pid] = "Droid" } }
        }
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW), alive = Set(keys.values)
        let elapsed = lastAt.map { Double(now - $0) / 1e9 } ?? 0
        lastAt = now

        func owner(_ pid: pid_t) -> String? {
            var p = pid
            for _ in 0..<64 {
                if let k = keys[p] { return k }
                if let s = starts[p], let k = last[Proc(pid: p, start: s)]?.key, alive.contains(k) { return k }
                guard let up = parent[p], up > 1, up != p else {
                    guard let g = group[p], let k = groups[g], alive.contains(k) else { return nil }
                    return k
                }
                p = up
            }
            return nil
        }

        var current: [Proc: (key: String, usage: Usage)] = [:]
        var joules: [String: Double] = [:], cpu: [String: Double] = [:], reaped: [String: Double] = [:]
        for (pid, start) in starts {
            guard let key = owner(pid), let u = Self.usage(pid) else { continue }
            let id = Proc(pid: pid, start: start)
            current[id] = (key, u)
            // Un processo mai visto è nuovo solo se l'agente lo seguivamo già: altrimenti il suo
            // totale comprende ore di lavoro passato.
            guard let old = last[id]?.usage ?? (known.contains(key) ? Usage() : nil) else { continue }
            joules[key, default: 0] += max(0, u.joules - old.joules)
            cpu[key, default: 0] += max(0, u.cpu - old.cpu)
            reaped[key, default: 0] += u.childCPU - old.childCPU
        }
        // I comandi nati e finiti fra due misure (le build ne lanciano a centinaia) lasciano al padre
        // solo il tempo di CPU: si toglie la parte già contata e il resto si stima.
        for (id, p) in last where current[id] == nil { reaped[p.key, default: 0] -= p.usage.cpu + p.usage.childCPU }
        for key in alive {
            guard let lost = reaped[key], lost > 0 else { continue }
            let c = cpu[key] ?? 0
            let wattsPerCore = c > 0.5 ? (joules[key] ?? 0) / c : 4
            joules[key, default: 0] += lost * wattsPerCore
        }
        last = current
        groups = Dictionary(current.compactMap { p, v in group[p.pid].map { ($0, v.key) } }, uniquingKeysWith: { a, _ in a })

        lock.lock(); defer { lock.unlock() }
        energy = energy.filter { alive.contains($0.key) }
        for key in alive where known.contains(key) && elapsed > 0.5 {
            var e = energy[key] ?? []
            e.append((elapsed, joules[key] ?? 0))
            while e.count > 1, e.reduce(0, { $0 + $1.seconds }) > Self.window { e.removeFirst() }
            energy[key] = e
        }
        known = alive
        #endif
    }
}

// MARK: - Testi

/// Carica o si scarica? Lo dicono i watt, non la spina.
enum ChargeState { case charging, draining, holding, unplugged }

extension Battery {
    /// Sotto 1 W è il rumore dei sensori: la batteria è ferma.
    var state: ChargeState {
        guard plugged else { return .unplugged }
        guard let f = flow else { return charging ? .charging : .holding }
        return f > 1 ? .charging : f < -1 ? .draining : .holding
    }
}

/// Dove vanno i watt: "L'alimentatore dà 67 W (massimo 94): 19 al Mac, 48 alla batteria".
/// nil se il Mac non lo dice.
func powerLine(_ p: Power, plugged: Bool) -> String? {
    guard let s = p.system else { return nil }
    let devices = p.devices.map { tr(" (di cui \(wattText($0)) ai dispositivi collegati)", " (\(wattText($0)) of it for connected devices)") } ?? ""
    guard plugged, let a = p.adapter, a > 0.5, let b = p.battery else {
        return tr("Il Mac consuma \(wattText(s))", "The Mac is using \(wattText(s))") + devices
    }
    // Numeri interi che tornano fra loro: il Mac è la differenza, non un terzo arrotondamento.
    let total = Int(a.rounded()), battery = Int(b.rounded()), mac = total - battery
    let gives = tr("L'alimentatore dà \(total) W", "The charger gives \(total) W") + (p.adapterMax.map { tr(" (massimo \($0))", " (\($0) max)") } ?? "")
    if b > 1 { return gives + tr(": \(mac) al Mac\(devices), \(battery) alla batteria", ": \(mac) to the Mac\(devices), \(battery) to the battery") }
    if b < -1 { return gives + tr(", il Mac ne usa \(mac)\(devices): i \(-battery) che mancano li mette la batteria", ", the Mac uses \(mac)\(devices): the battery makes up the missing \(-battery)") }
    return gives + tr(", tutti al Mac\(devices)", ", all to the Mac\(devices)")
}
