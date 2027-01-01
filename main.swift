// Screen Pill (prima Schermo Agenti) — salvaschermo nero per display OLED.
//
// Quando il Mac resta inattivo e ci sono sessioni di Claude Code al lavoro,
// copre gli schermi di nero (pixel OLED spenti) e mostra solo, in grigio tenue,
// a che punto è ogni agente. Il blocco di testo si sposta ogni minuto per non
// marchiare il pannello. Quando nessun agente lavora più, spegne lo schermo
// (pmset displaysleepnow), così il Mac può tornare a dormire normalmente.
//
// Opzioni:
//   --idle SEC        secondi di inattività prima di intervenire (default 90)
//   --off-after SEC   con tutti gli agenti fermi, spegni lo schermo dopo SEC (default 90)
//   --ignore A,B      processi il cui blocco dello schermo va ignorato (default Antigravity)
//   --preview         mostra subito la schermata (per provarla), poi resta in ascolto
//   --status          stampa lo stato degli agenti ed esce

import Cocoa
import IOKit
import ServiceManagement
import IOKit.pwr_mgt

// MARK: - Config

struct Config {
    var idle: Double = 90
    var offAfter: Double = 90
    var ignore: [String] = ["Antigravity"]
    var preview = false
    var statusOnly = false

    static func fromArgs() -> Config {
        var c = Config()
        // Prima le opzioni salvate da install.sh, poi quelle della riga di comando.
        var args = (UserDefaults.standard.stringArray(forKey: "opzioni") ?? []) + CommandLine.arguments.dropFirst()
        while !args.isEmpty {
            let a = args.removeFirst()
            switch a {
            case "--idle": if let v = args.first.flatMap(Double.init) { c.idle = v; args.removeFirst() }
            case "--off-after": if let v = args.first.flatMap(Double.init) { c.offAfter = v; args.removeFirst() }
            case "--ignore":
                if let v = args.first {
                    c.ignore = v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    args.removeFirst()
                }
            case "--preview": c.preview = true
            case "--status": c.statusOnly = true
            default: break
            }
        }
        return c
    }
}

func log(_ s: String) {
    let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
    FileHandle.standardError.write("\(f.string(from: Date())) \(s)\n".data(using: .utf8)!)
}

// MARK: - Inattività e blocchi dello schermo

func systemIdleSeconds() -> Double {
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
    guard service != 0 else { return 0 }
    defer { IOObjectRelease(service) }
    guard let v = IORegistryEntryCreateCFProperty(service, "HIDIdleTime" as CFString, kCFAllocatorDefault, 0)?
        .takeRetainedValue() as? NSNumber else { return 0 }
    return v.doubleValue / 1_000_000_000
}

/// Processi (esclusi quelli ignorati e noi stessi) che tengono acceso lo schermo
/// per un motivo legittimo, per esempio un video in riproduzione.
func legitimateDisplayHolders(ignore: [String]) -> [String] {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
    p.arguments = ["-g", "assertions"]
    let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return [] }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    let text = String(decoding: data, as: UTF8.self)
    let me = ProcessInfo.processInfo.processIdentifier
    var holders: [String] = []
    for line in text.split(separator: "\n") {
        guard line.contains("NoDisplaySleepAssertion") || line.contains("PreventUserIdleDisplaySleep") else { continue }
        // "   pid 17739(Antigravity): [0x...] 89:37:18 NoDisplaySleepAssertion named: ..."
        guard let r = line.range(of: "pid ") else { continue }
        let rest = line[r.upperBound...]
        guard let open = rest.firstIndex(of: "("), let close = rest.firstIndex(of: ")") else { continue }
        let pid = Int32(rest[..<open]) ?? -1
        let name = String(rest[rest.index(after: open)..<close])
        if pid == me || ignore.contains(where: { name.localizedCaseInsensitiveContains($0) }) { continue }
        holders.append(name)
    }
    return holders
}

func displaySleepNow() {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
    p.arguments = ["displaysleepnow"]
    try? p.run()
    p.waitUntilExit()
}

// MARK: - Stato degli agenti

struct PlanSummary {
    var total: Int
    var completed: Int
    var current: String?
    var startedAt: Date? = nil        // quando l'agente ha scritto la lista (per la stima)
    var allDone: Bool { total > 0 && completed >= total }
}

struct Agent {
    var name: String
    var status: String          // busy, idle, …
    var since: Date
    var project: String
    var plan: PlanSummary?
    var hostSessionId: String? = nil   // id della sessione nell'app Claude (local_…)
    var source = "Claude"              // Claude, Codex, Droid, Antigravity
    var appBundle: String? = nil       // app da aprire al clic, per gli agenti non Claude
    var openLink: String? = nil        // link che apre proprio questa conversazione
    var note: String? = nil            // dettaglio quando manca la lista dei passi
    var pid: pid_t? = nil              // il processo della sessione, se ne ha uno suo
    var power: AgentPower? = nil       // quanto consuma mentre lavora (vedi energy.swift)
    /// Chi ha un processo suo si misura da solo, gli altri insieme alla loro app.
    var powerKey: String { pid.map { "pid \($0)" } ?? source }
    var isBusy: Bool { status == "busy" }
    var askedAt: Date? = nil           // ha una domanda aperta per te, da quando
    /// Aspetta te: una risposta o un permesso. Codex intanto può anche continuare a lavorare.
    var isWaiting: Bool { status == "waiting" || askedAt != nil }
    var waitingSince: Date { askedAt ?? since }
    var isActive: Bool { isBusy || isWaiting }
    /// Se vale la pena tenere sveglio il Mac a coperchio chiuso; nil: basta che lavori.
    /// Chi legge lo decide quando "al lavoro" non basta (vedi others.swift).
    var keepAwake: Bool? = nil
    var needsMacAwake: Bool { keepAwake ?? isBusy }
}

final class AgentReader {
    private let home = FileManager.default.homeDirectoryForCurrentUser
    private var planCache: [String: (stamp: String, plan: PlanSummary?)] = [:]
    private var pathCache: [String: URL] = [:]
    private let others = OtherAgentsReader()
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "schermo-agenti.lettura", qos: .utility)
    private var reading = false        // solo dal thread principale

    /// Tutti gli agenti: sessioni Claude Code, più Codex, Droid e Antigravity.
    func read(withPlans: Bool = true) -> [Agent] {
        lock.lock(); defer { lock.unlock() }
        return EnergyMeter.shared.annotate(readClaude(withPlans: withPlans) + others.read())
    }

    /// Legge in background (può volerci più di un secondo) e risponde sul thread principale.
    func readAsync(_ done: @escaping ([Agent]) -> Void) {
        guard !reading else { return }
        reading = true
        queue.async {
            let agents = self.read()
            DispatchQueue.main.async { self.reading = false; done(agents) }
        }
    }

    private func readClaude(withPlans: Bool) -> [Agent] {
        let dir = home.appendingPathComponent(".claude/sessions")
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return [] }
        var agents: [Agent] = []
        for f in files where f.pathExtension == "json" {
            guard let data = try? Data(contentsOf: f),
                  let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let pid = o["pid"] as? Int else { continue }
            // Solo sessioni il cui processo è ancora vivo.
            if kill(pid_t(pid), 0) != 0 && errno != EPERM { continue }
            let sessionId = o["sessionId"] as? String ?? ""
            let cwd = o["cwd"] as? String ?? ""
            let status = o["status"] as? String ?? "?"
            let ms = (o["statusUpdatedAt"] as? Double) ?? (o["updatedAt"] as? Double) ?? 0
            var a = Agent(name: (o["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? tr("Sessione senza titolo", "Untitled session"),
                          status: status,
                          since: Date(timeIntervalSince1970: ms / 1000),
                          project: (cwd as NSString).lastPathComponent,
                          plan: nil)
            a.hostSessionId = o["hostSessionId"] as? String
            a.pid = pid_t(pid)
            if status == "idle", let since = Background.claudeSince(pid_t(pid)) {
                a.status = "busy"
                a.since = since
                a.note = tr("comando in background", "background command")
            }
            if withPlans, let url = transcript(sessionId: sessionId, cwd: cwd) { a.plan = plan(at: url) }
            agents.append(a)
        }
        return agents
    }

    private func transcript(sessionId: String, cwd: String) -> URL? {
        guard !sessionId.isEmpty else { return nil }
        if let u = pathCache[sessionId] { return u }
        let projects = home.appendingPathComponent(".claude/projects")
        let slug = String(cwd.map { $0.isLetter || $0.isNumber ? $0 : "-" })
        let guess = projects.appendingPathComponent(slug).appendingPathComponent(sessionId + ".jsonl")
        if FileManager.default.fileExists(atPath: guess.path) { pathCache[sessionId] = guess; return guess }
        if let dirs = try? FileManager.default.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil) {
            for d in dirs {
                let u = d.appendingPathComponent(sessionId + ".jsonl")
                if FileManager.default.fileExists(atPath: u.path) { pathCache[sessionId] = u; return u }
            }
        }
        return nil
    }

    /// Ricostruisce la lista attività (quella che l'app mostra sotto i messaggi)
    /// dalle ultime chiamate update_plan / wrap_up nella coda del transcript.
    private func plan(at url: URL) -> PlanSummary? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let stamp = "\(size)-\(mtime)"
        if let c = planCache[url.path], c.stamp == stamp { return c.plan }

        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        let window: UInt64 = 6_000_000
        let start = size > window ? size - window : 0
        try? fh.seek(toOffset: start)
        let data = (try? fh.readToEnd()) ?? Data()
        let text = String(decoding: data, as: UTF8.self)

        var items: [(content: String, status: String)] = []
        var planStart: Date?
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard line.contains("update_plan") || line.contains("wrap_up") else { continue }
            guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  o["type"] as? String == "assistant",
                  let msg = o["message"] as? [String: Any],
                  let content = msg["content"] as? [[String: Any]] else { continue }
            for c in content where c["type"] as? String == "tool_use" {
                let name = c["name"] as? String ?? ""
                let input = c["input"] as? [String: Any] ?? [:]
                if name.hasSuffix("update_plan") {
                    if let list = input["items"] as? [[String: Any]] {
                        items = list.map { ($0["content"] as? String ?? "", $0["status"] as? String ?? "pending") }
                        planStart = isoDate(o["timestamp"])
                    }
                    if input["advance"] as? Bool == true {
                        if let i = items.firstIndex(where: { $0.status == "in_progress" }) {
                            items[i].status = "completed"
                            if let j = items[(i + 1)...].firstIndex(where: { $0.status == "pending" }) { items[j].status = "in_progress" }
                        } else if let j = items.firstIndex(where: { $0.status == "pending" }) {
                            items[j].status = "in_progress"
                        }
                    }
                    for n in (input["done"] as? [Int]) ?? [] where n >= 1 && n <= items.count { items[n - 1].status = "completed" }
                    if let n = input["start"] as? Int, n >= 1, n <= items.count {
                        for k in items.indices where items[k].status == "in_progress" { items[k].status = "pending" }
                        items[n - 1].status = "in_progress"
                    }
                } else if name.hasSuffix("wrap_up") {
                    for k in items.indices { items[k].status = "completed" }
                }
            }
        }
        let result: PlanSummary? = items.isEmpty ? nil : PlanSummary(
            total: items.count,
            completed: items.filter { $0.status == "completed" }.count,
            current: items.first(where: { $0.status == "in_progress" })?.content
                ?? items.first(where: { $0.status == "pending" })?.content,
            startedAt: planStart)
        planCache[url.path] = (stamp, result)
        return result
    }
}

// MARK: - Testi condivisi

/// Da quanto tempo, senza preposizione: "5 min", "1 h 10 min".
func sinceText(_ d: Date) -> String {
    let s = max(0, Int(Date().timeIntervalSince(d)))
    if s < 60 { return tr("meno di un minuto", "less than a minute") }
    if s < 3600 { return "\(s / 60) min" }
    return "\(s / 3600) h \((s % 3600) / 60) min"
}

func progressBar(_ p: PlanSummary) -> String {
    let n = min(p.total, 12)
    let filled = p.total == 0 ? 0 : Int((Double(p.completed) / Double(p.total) * Double(n)).rounded())
    return String(repeating: "▰", count: filled) + String(repeating: "▱", count: n - filled)
}

// MARK: - Stima del tempo che resta

/// Quanto manca alla fine di un agente, dal ritmo dei passi già fatti:
/// tempo trascorso / passi fatti (contando a metà quello in corso) × passi che restano.
/// Serve almeno un passo completato; senza lista dei passi non c'è stima.
func estimate(_ a: Agent, now: Date = Date()) -> (remaining: TimeInterval, elapsed: TimeInterval)? {
    guard a.isBusy, !a.isWaiting, let p = a.plan, p.total > 0, p.completed >= 1, p.completed < p.total else { return nil }
    var start = a.since
    if let s = p.startedAt, s > start { start = s }
    let elapsed = now.timeIntervalSince(start)
    guard elapsed > 30 else { return nil }
    let done = Double(p.completed) + 0.5
    let remaining = max(60, elapsed / done * (Double(p.total) - done))
    return (remaining, elapsed)
}

/// L'agente che finirà per primo: è il tempo che hai per fare altro.
func soonest(_ agents: [Agent]) -> (agent: Agent, remaining: TimeInterval, elapsed: TimeInterval)? {
    agents.compactMap { a in estimate(a).map { (a, $0.remaining, $0.elapsed) } }.min { $0.1 < $1.1 }
}

func durationText(_ t: TimeInterval, short: Bool = false) -> String {
    let m = Int((t / 60).rounded())
    if m < 1 { return short ? "<1′" : tr("meno di un minuto", "less than a minute") }
    if m < 60 { return short ? "\(m)′" : "\(m) min" }
    return short ? "\(m / 60)h\(String(format: "%02d", m % 60))" : "\(m / 60) h" + (m % 60 == 0 ? "" : " \(m % 60) min")
}

/// Riga di dettaglio di un agente: avanzamento, passo in corso, da quanto.
func detailLine(_ a: Agent) -> String {
    var detail = ""
    if let p = a.plan, !(a.isActive && p.allDone) {
        detail = "\(progressBar(p))  \(p.completed)/\(p.total)"
        if a.isActive, let cur = p.current { detail += "  ·  \(cur)" }
    } else if let n = a.note {
        detail = n
    }
    var state = a.isWaiting ? tr("aspetta una tua risposta da \(sinceText(a.waitingSince))", "waiting for your answer for \(sinceText(a.waitingSince))")
        : a.isBusy ? tr("in corso da \(sinceText(a.since))", "running for \(sinceText(a.since))")
        : (a.status == "idle" ? tr("finito da \(sinceText(a.since))", "finished \(sinceText(a.since)) ago") : a.status)
    if let e = estimate(a) { state += "  ·  " + tr("fine tra ~\(durationText(e.remaining))", "done in ~\(durationText(e.remaining))") }
    if let w = a.power { state += "  ·  \(w.text)" }
    return detail.isEmpty ? state : "\(detail)  ·  \(state)"
}

/// "2 agenti al lavoro", "1 aspetta te" o tutti e due.
func countText(_ active: [Agent]) -> String {
    let w = active.filter { $0.isWaiting }.count, b = active.count - w
    var parts: [String] = []
    if b > 0 { parts.append(b == 1 ? tr("1 agente al lavoro", "1 agent working") : tr("\(b) agenti al lavoro", "\(b) agents working")) }
    if w > 0 { parts.append(w == 1 ? tr("1 aspetta te", "1 needs you") : tr("\(w) aspettano te", "\(w) need you")) }
    return parts.isEmpty ? tr("Nessun agente al lavoro", "No agents working") : parts.joined(separator: " · ")
}

/// Prima chi aspetta te, poi chi lavora da più tempo.
func activeFirst(_ agents: [Agent]) -> [Agent] {
    agents.filter { $0.isActive }.sorted { $0.isWaiting != $1.isWaiting ? $0.isWaiting : $0.since < $1.since }
}

/// Apre la conversazione dell'agente; se non c'è un link valido, apre solo la sua app.
func openAgent(_ a: Agent) { openLink(MenuBar.link(for: a), bundle: a.appBundle ?? "com.anthropic.claudefordesktop") }

func openLink(_ link: String?, bundle: String?) {
    if let link, let url = URL(string: link) {
        NSWorkspace.shared.open(url)
    } else if let bundle, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
        NSWorkspace.shared.openApplication(at: app, configuration: .init())
    }
}

// MARK: - Barra dei menu

final class MenuBar: NSObject, NSMenuDelegate {
    let item: NSStatusItem
    let reader: AgentReader
    var onShowNow: (() -> Void)?
    var onToggleIsland: (() -> Void)?
    var onToggleLid: (() -> Void)?
    weak var lid: LidMode?
    weak var updates: Updates?

    init(reader: AgentReader) {
        self.reader = reader
        // Con la tacca e tanti menu, le icone nuove finiscono sotto la tacca (invisibili).
        // Alla prima apertura chiediamo una posizione vicino all'orologio; se poi la
        // sposti con ⌘ + trascina, macOS ricorda la tua scelta.
        let key = "NSStatusItem Preferred Position schermo-agenti"
        if UserDefaults.standard.object(forKey: key) == nil { UserDefaults.standard.set(330, forKey: key) }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "schermo-agenti"
        item.behavior = []
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        update(busy: [])
    }

    /// Aggiorna solo l'icona: pallino verde con il numero di agenti al lavoro.
    func update(busy: [Agent]) {
        guard let b = item.button else { return }
        let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        let t = NSMutableAttributedString()
        if busy.isEmpty {
            t.append(NSAttributedString(string: "○", attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor]))
            b.toolTip = tr("Nessun agente al lavoro", "No agents working")
        } else {
            // Arancione: aspettano te. Verde: al lavoro.
            let w = busy.filter { $0.isWaiting }.count
            for (n, color) in [(w, NSColor.systemOrange), (busy.count - w, NSColor.systemGreen)] where n > 0 {
                t.append(NSAttributedString(string: t.length > 0 ? "  ● " : "● ", attributes: [.font: font, .foregroundColor: color]))
                t.append(NSAttributedString(string: "\(n)", attributes: [.font: font, .foregroundColor: NSColor.labelColor]))
            }
            if let s = soonest(busy) {
                t.append(NSAttributedString(string: "  \(durationText(s.remaining, short: true))", attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor]))
            }
            b.toolTip = busy.map { a in a.name + (a.isWaiting ? " · " + tr("aspetta te", "needs you") : "") + (estimate(a).map { " · " + tr("fine tra ~\(durationText($0.remaining))", "done in ~\(durationText($0.remaining))") } ?? "") }.joined(separator: "\n")
        }
        if let v = updates?.available {
            t.append(NSAttributedString(string: " ↑", attributes: [.font: font, .foregroundColor: NSColor.systemBlue]))
            b.toolTip = (b.toolTip.map { $0 + "\n" } ?? "") + tr("Aggiornamento \(v) disponibile", "Update \(v) available")
        }
        b.attributedTitle = t
    }

    // Il menu si ricostruisce ogni volta che lo apri, con i dati del momento.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let agents = reader.read()
        let busy = activeFirst(agents)
        let recent = agents.filter { !$0.isActive && Date().timeIntervalSince($0.since) < 3600 }.sorted { $0.since > $1.since }
        update(busy: busy)

        var headText = countText(busy)
        if let s = soonest(busy) { headText += " · " + tr("hai circa \(durationText(s.remaining)) liberi", "about \(durationText(s.remaining)) free") }
        let head = NSMenuItem(title: headText, action: nil, keyEquivalent: "")
        head.isEnabled = false
        menu.addItem(head)
        if let v = updates?.available {
            let mi = NSMenuItem(title: tr("Installa l'aggiornamento \(v)…", "Install update \(v)…"), action: #selector(checkUpdates), keyEquivalent: "")
            mi.target = self
            mi.image = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: nil)?.withSymbolConfiguration(.init(paletteColors: [.systemBlue]))
            menu.addItem(mi)
        }

        let battery = Battery.read()
        let lines = [battery.map { tr("Batteria \($0.text)", "Battery \($0.text)") }, powerLine(EnergyMeter.shared.power(), plugged: battery?.plugged ?? false)].compactMap { $0 }
        if let first = lines.first {
            let mi = NSMenuItem(title: first, action: nil, keyEquivalent: "")
            mi.isEnabled = false
            if lines.count > 1 { mi.subtitle = lines[1] }
            let draining = battery?.state == .draining
            mi.image = NSImage(systemSymbolName: draining ? "exclamationmark.triangle.fill" : battery?.state == .charging ? "bolt.fill" : battery == nil || battery?.plugged == true ? "powerplug.fill" : "battery.75percent", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(paletteColors: [draining ? .systemOrange : battery?.state == .charging ? .systemGreen : .secondaryLabelColor]))
            menu.addItem(mi)
            menu.addItem(.separator())
        }

        func add(_ a: Agent) {
            let mi = NSMenuItem(title: a.name, action: #selector(openSession(_:)), keyEquivalent: "")
            mi.target = self
            var info = ["bundle": a.appBundle ?? "com.anthropic.claudefordesktop"]
            if let l = clickLink(a) { info["link"] = l }
            mi.representedObject = info
            mi.subtitle = ([a.source, a.project].filter { !$0.isEmpty }.joined(separator: " · ")) + "  ·  " + detailLine(a)
            let dot = NSImage(systemSymbolName: a.isWaiting ? "questionmark.circle.fill" : a.isBusy ? "circle.fill" : "checkmark.circle", accessibilityDescription: nil)
            mi.image = dot?.withSymbolConfiguration(.init(paletteColors: [a.isWaiting ? .systemOrange : a.isBusy ? .systemGreen : .secondaryLabelColor]))
            menu.addItem(mi)
        }
        busy.forEach(add)
        if !recent.isEmpty {
            menu.addItem(.separator())
            let h = NSMenuItem(title: tr("Finiti nell'ultima ora", "Finished in the last hour"), action: nil, keyEquivalent: "")
            h.isEnabled = false
            menu.addItem(h)
            recent.prefix(6).forEach(add)
        }

        menu.addItem(.separator())
        let show = NSMenuItem(title: tr("Mostra la schermata nera ora", "Show the black screen now"), action: #selector(showNow), keyEquivalent: "")
        show.target = self
        menu.addItem(show)
        if Island.isSupported {
            let isl = NSMenuItem(title: tr("Mostra nella Dynamic Island", "Show in the Dynamic Island"), action: #selector(toggleIsland), keyEquivalent: "")
            isl.target = self
            isl.state = Island.isEnabled ? .on : .off
            menu.addItem(isl)
        }
        let away = NSMenuItem(title: tr("Quando ti allontani", "When you step away"), action: nil, keyEquivalent: "")
        let awayMenu = NSMenu(); awayMenu.autoenablesItems = false
        for mode in AwayMode.allCases {
            let desk = mode == .automatic && lid?.isPulsingAtDesk == true
            let i = NSMenuItem(title: desk ? tr("Automatico: qui nero, per tenere accesa la mela", "Automatic: black here, to keep the logo lit") : mode.title, action: #selector(chooseAway(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = mode.rawValue
            i.state = mode == AwayMode.current ? .on : .off
            awayMenu.addItem(i)
        }
        if NSScreen.screens.contains(where: { !isBuiltin($0) }) {
            awayMenu.addItem(.separator())
            let i = NSMenuItem(title: tr("Abbassa i monitor esterni durante il nero", "Dim external monitors while the screen is black"), action: #selector(toggleDim), keyEquivalent: "")
            i.target = self
            i.state = MonitorDimmer.isEnabled ? .on : .off
            awayMenu.addItem(i)
        }
        away.submenu = awayMenu
        menu.addItem(away)
        let beep = NSMenuItem(title: tr("Bip quando un agente aspetta te", "Beep when an agent needs you"), action: #selector(toggleBeep), keyEquivalent: "")
        beep.target = self
        beep.state = WaitBeep.isEnabled ? .on : .off
        menu.addItem(beep)
        if LidMode.isSupported {
            let l = NSMenuItem(title: tr("Continua a coperchio chiuso", "Keep working with the lid closed"), action: #selector(toggleLid), keyEquivalent: "")
            l.target = self
            l.state = LidMode.isEnabled ? .on : .off
            l.subtitle = lid?.statusText
            menu.addItem(l)
            if lid?.hasLogo == true {
                let b = NSMenuItem(title: tr("Lampeggio se un agente aspetta te", "Blink when an agent needs you"), action: nil, keyEquivalent: "")
                let sub = NSMenu(); sub.autoenablesItems = false
                for p in BlinkPattern.allCases {
                    let i = NSMenuItem(title: p.title, action: #selector(chooseBlink(_:)), keyEquivalent: "")
                    i.target = self
                    i.representedObject = p.rawValue
                    i.state = p == BlinkPattern.current ? .on : .off
                    sub.addItem(i)
                }
                sub.addItem(.separator())
                let hint = NSMenuItem(title: tr("Scegliendo, la mela lo prova per qualche secondo", "Choosing one plays it on the logo for a few seconds"), action: nil, keyEquivalent: "")
                hint.isEnabled = false
                sub.addItem(hint)
                b.submenu = sub
                menu.addItem(b)
            }
        }
        let logItem = NSMenuItem(title: tr("Apri il registro", "Open the log"), action: #selector(openLog), keyEquivalent: "")
        logItem.target = self
        menu.addItem(logItem)

        // Solo quando gira come app: da terminale non c'è niente da gestire.
        if isAppBundle {
            menu.addItem(.separator())
            if let updates {
                let c = NSMenuItem(title: tr("Cerca aggiornamenti…", "Check for updates…"), action: #selector(checkUpdates), keyEquivalent: "")
                c.target = self
                menu.addItem(c)
                let a = NSMenuItem(title: tr("Aggiorna da sola", "Update automatically"), action: #selector(toggleAutoUpdate), keyEquivalent: "")
                a.target = self
                a.state = updates.automatic ? .on : .off
                menu.addItem(a)
            }
            let login = NSMenuItem(title: tr("Apri al login", "Open at login"), action: #selector(toggleLogin), keyEquivalent: "")
            login.target = self
            login.state = SMAppService.mainApp.status == .enabled ? .on : .off
            menu.addItem(login)
            let quit = NSMenuItem(title: tr("Esci da Screen Pill", "Quit Screen Pill"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            menu.addItem(quit)
        }
    }

    @objc func chooseAway(_ sender: NSMenuItem) {
        if let mode = (sender.representedObject as? String).flatMap(AwayMode.init) { AwayMode.current = mode }
    }

    @objc func checkUpdates() { updates?.check() }
    @objc func toggleAutoUpdate() { updates?.automatic.toggle() }

    @objc func toggleDim() { MonitorDimmer.isEnabled.toggle() }

    /// Attivandolo lo fa sentire subito.
    @objc func toggleBeep() {
        WaitBeep.isEnabled.toggle()
        if WaitBeep.isEnabled { WaitBeep.playSound() }
    }

    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch { log(tr("avvio al login non cambiato: \(error.localizedDescription)", "open at login not changed: \(error.localizedDescription)")) }
    }

    /// Apre proprio quella sessione nell'app Claude, con il suo link interno
    /// claude://code/continue?session=local_…  Senza id valido apre solo l'app.
    @objc func openSession(_ sender: NSMenuItem) {
        let info = sender.representedObject as? [String: String] ?? [:]
        openLink(info["link"], bundle: info["bundle"])
    }

    /// Link che apre la conversazione: per Claude il suo claude://code/continue?session=local_…,
    /// per gli altri quello che il lettore ha trovato (es. codex://threads/<id>).
    func clickLink(_ a: Agent) -> String? { MenuBar.link(for: a) }

    static func link(for a: Agent) -> String? {
        if a.source == "Claude" {
            guard let id = a.hostSessionId, id.range(of: "^local_[A-Za-z0-9-]{1,64}$", options: .regularExpression) != nil else { return nil }
            return "claude://code/continue?session=\(id)&source=desktop_action"
        }
        return a.openLink
    }
    @objc func showNow() { onShowNow?() }
    @objc func toggleIsland() { onToggleIsland?() }
    @objc func toggleLid() { onToggleLid?() }
    @objc func chooseBlink(_ sender: NSMenuItem) {
        guard let p = (sender.representedObject as? String).flatMap(BlinkPattern.init(rawValue:)) else { return }
        BlinkPattern.current = p
        lid?.preview(p)
    }
    @objc func openLog() {
        NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/schermo-agenti.log"))
    }
}

// MARK: - Vista

final class StatusView: NSView {
    var agents: [Agent] = []
    var showText = true
    var finishedNote = false
    var battery = Battery.read      // nelle immagini d'esempio è finta
    var power = EnergyMeter.shared.power      // come sopra
    var anchor = CGPoint(x: 0.3, y: 0.35)    // posizione relativa del blocco, cambia ogni minuto

    override var isFlipped: Bool { true }

    private func gray(_ w: CGFloat) -> NSColor { NSColor(white: w, alpha: 1) }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill()
        bounds.fill()
        guard showText else { return }

        let maxW: CGFloat = min(760, bounds.width - 120)
        let para = NSMutableParagraphStyle(); para.lineBreakMode = .byTruncatingTail
        func attr(_ s: String, _ size: CGFloat, _ color: NSColor, _ weight: NSFont.Weight = .regular, mono: Bool = false) -> NSAttributedString {
            let font = mono ? NSFont.monospacedSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
            return NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: para])
        }

        var lines: [(NSAttributedString, CGFloat)] = []   // (testo, spazio sopra)
        var ring: (line: Int, progress: Double)?           // anello accanto al conto alla rovescia
        let tf = DateFormatter(); tf.dateFormat = "HH:mm"
        let clock = NSMutableAttributedString(attributedString: attr(tf.string(from: Date()), 54, gray(0.30), .ultraLight))
        let battery = battery()
        if let b = battery {
            let color = b.isLow || b.state == .draining ? NSColor(red: 0.62, green: 0.40, blue: 0.12, alpha: 1)
                : b.state == .charging ? NSColor(red: 0.20, green: 0.50, blue: 0.30, alpha: 1) : gray(0.36)
            let icon = NSTextAttachment()
            icon.image = b.icon(color)
            icon.bounds = NSRect(x: 0, y: -1, width: 25, height: 12)
            clock.append(attr("     ", 15, color))
            clock.append(NSAttributedString(attachment: icon))
            clock.append(attr("  " + b.text, 15, color))
        }
        lines.append((clock, 0))
        if let p = powerLine(power(), plugged: battery?.plugged ?? false) { lines.append((attr(p, 13, gray(0.36)), 2)) }

        let busy = activeFirst(agents)
        let head: String
        if busy.isEmpty {
            head = finishedNote ? tr("Tutti gli agenti hanno finito · lo schermo si spegne tra poco", "All agents are done · the screen turns off soon") : tr("Nessun agente al lavoro", "No agents working")
        } else {
            head = countText(busy)
        }
        lines.append((attr(head, 15, gray(0.42)), 4))

        if let s = soonest(busy) {
            let indent = NSMutableParagraphStyle(); indent.lineBreakMode = .byTruncatingTail
            indent.firstLineHeadIndent = 64; indent.headIndent = 64
            let c = NSMutableAttributedString(string: "~\(durationText(s.remaining))\n", attributes: [
                .font: NSFont.systemFont(ofSize: 30, weight: .light), .foregroundColor: gray(0.55), .paragraphStyle: indent])
            c.append(NSAttributedString(string: tr("liberi, poi finisce «\(s.agent.name)»", "free, then “\(s.agent.name)” finishes"), attributes: [
                .font: NSFont.systemFont(ofSize: 13), .foregroundColor: gray(0.36), .paragraphStyle: indent]))
            ring = (lines.count, s.elapsed / (s.elapsed + s.remaining))
            lines.append((c, 20))
        }

        // Prima chi lavora, poi chi ha finito nell'ultima ora.
        let recent = agents.filter { !$0.isActive && Date().timeIntervalSince($0.since) < 3600 }
        let shown = (busy + recent.sorted { $0.since > $1.since }).prefix(8)
        for a in shown {
            let amber = NSColor(red: 0.62, green: 0.40, blue: 0.12, alpha: 1)
            let dot: NSColor = a.isWaiting ? amber : a.isBusy ? NSColor(red: 0.20, green: 0.50, blue: 0.30, alpha: 1)
                                        : (a.status == "idle" ? gray(0.25) : amber)
            let title = NSMutableAttributedString(attributedString: attr("●  ", 13, dot))
            title.append(attr(a.name, 17, gray(a.isActive ? 0.60 : 0.38), .medium))
            let tag = [a.source, a.project].filter { !$0.isEmpty }.joined(separator: " · ")
            title.append(attr("   \(tag)", 12, gray(0.26)))
            lines.append((title, 22))

            lines.append((attr("    " + detailLine(a), 13, gray(0.42)), 3))
        }
        if agents.count > shown.count + agents.filter({ !$0.isActive && Date().timeIntervalSince($0.since) >= 3600 }).count {
            lines.append((attr("    …", 13, gray(0.3)), 3))
        }

        // Misura il blocco e posizionalo secondo l'ancora.
        var heights: [CGFloat] = []
        var blockH: CGFloat = 0
        for (s, gap) in lines {
            let h = ceil(s.boundingRect(with: NSSize(width: maxW, height: 200), options: [.usesLineFragmentOrigin]).height)
            heights.append(h); blockH += gap + h
        }
        let margin: CGFloat = 60
        let x = margin + (bounds.width - maxW - 2 * margin) * anchor.x
        var y = margin + max(0, bounds.height - blockH - 2 * margin) * anchor.y
        for (i, (s, gap)) in lines.enumerated() {
            y += gap
            if let r = ring, r.line == i {
                // Anello tipo pomodoro: la parte verde è il tempo già passato.
                let d: CGFloat = 46
                let center = NSPoint(x: x + d / 2, y: y + heights[i] / 2)
                let track = NSBezierPath(); track.appendArc(withCenter: center, radius: d / 2, startAngle: 0, endAngle: 360)
                track.lineWidth = 3; gray(0.14).setStroke(); track.stroke()
                let arc = NSBezierPath()
                // Vista capovolta (isFlipped): in senso orario partendo dall'alto.
                arc.appendArc(withCenter: center, radius: d / 2, startAngle: -90, endAngle: -90 + 360 * CGFloat(min(1, max(0, r.progress))), clockwise: false)
                arc.lineWidth = 3; arc.lineCapStyle = .round
                NSColor(red: 0.20, green: 0.50, blue: 0.30, alpha: 1).setStroke(); arc.stroke()
            }
            s.draw(with: NSRect(x: x, y: y, width: maxW, height: heights[i]), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            y += heights[i]
        }
    }
}

// MARK: - Controller

final class Controller: NSObject {
    let cfg: Config
    let reader = AgentReader()
    var windows: [CGDirectDisplayID: NSWindow] = [:]
    var views: [StatusView] { windows.values.compactMap { $0.contentView as? StatusView } }
    let dimmer = MonitorDimmer()      // monitor esterni a luminosità zero durante il nero
    var shownAt: Date?
    var lastBusyAt = Date()
    var lastRefresh = Date.distantPast
    var lastDrift = Date()
    var handledThisIdle = false       // abbiamo già agito in questo periodo di inattività
    var assertion: IOPMAssertionID = 0
    var previousApp: NSRunningApplication?
    var timer: Timer?
    var menuBar: MenuBar?
    var island: Island?
    let lid = LidMode()
    let beep = WaitBeep()
    var updates: Updates?
    let awayHold = AwayHold()         // Mac sveglio a display spento
    var manualUntil = Date.distantPast
    var lastMenuRefresh = Date.distantPast   // aperta dal menu: ignora i movimenti per qualche secondo

    init(cfg: Config) { self.cfg = cfg }

    func start() {
        log(tr("avviato: idle \(Int(cfg.idle))s, spegnimento dopo \(Int(cfg.offAfter))s, ignoro \(cfg.ignore)", "started: idle \(Int(cfg.idle))s, screen off after \(Int(cfg.offAfter))s, ignoring \(cfg.ignore)"))
        EnergyMeter.shared.start()
        menuBar = MenuBar(reader: reader)
        menuBar?.onShowNow = { [weak self] in
            guard let self else { return }
            self.manualUntil = Date().addingTimeInterval(3)
            log(tr("schermata nera aperta dal menu", "black screen opened from the menu"))
            self.show(agents: self.reader.read())
        }
        menuBar?.onToggleIsland = { [weak self] in
            Island.isEnabled.toggle()
            self?.setUpIsland()
        }
        setUpIsland()
        menuBar?.lid = lid
        updates = makeUpdates()
        updates?.onChange = { [weak self] in self?.refresh() }
        menuBar?.updates = updates
        menuBar?.onToggleLid = { [weak self] in self?.toggleLid() }
        if LidMode.isSupported {
            lid.onLidClosed = { [weak self] in self?.hide(); self?.refresh() }
            lid.start()
        }
        refresh()
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(handleURL(_:reply:)),
                                                     forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            NSCursor.unhide()
            self?.dimmer.restoreAndWait()
            self?.lid.shutdown()
            self?.island?.shutdown()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            let w = self?.menuBar?.item.button?.window
            log(tr("icona nella barra dei menu", "menu bar icon") + ": \(w.map { "\(Int($0.frame.origin.x)),\(Int($0.frame.origin.y)) \(Int($0.frame.width))x\(Int($0.frame.height)) visibile=\($0.isVisible) schermo=\($0.occlusionState.contains(.visible))" } ?? "assente")")
        }
        dimmer.restore()      // rimasto abbassato se l'app si era interrotta
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.shownAt == nil else { return }
            self.dimmer.restore()
        }
        if cfg.preview { show(agents: reader.read()) }
        schedule(interval: cfg.preview ? 0.5 : 5)
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.island?.rebuild()
            if self.shownAt != nil { self.coverScreens(self.views.first?.agents ?? []) }
            else { self.dimmer.restore() }      // un monitor staccato durante il nero è tornato
        }
    }

    /// Link dall'attività nativa: schermoagenti://agente?nome=…&fonte=…
    /// Apre solo agenti che conosciamo: il link non contiene mai un indirizzo da aprire.
    @objc func handleURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let text = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
              let c = URLComponents(string: text), c.host == "agente" else { return }
        let q = Dictionary((c.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        guard let name = q["nome"], !name.isEmpty,
              let a = reader.read().first(where: { String($0.name.prefix(60)) == name && $0.source == q["fonte"] }) else { return }
        openAgent(a)
    }

    func setUpIsland() {
        island = nil
        guard Island.isEnabled else { return }
        island = Island()
        island?.onNeedsRefresh = { [weak self] in self?.refresh() }
        refresh()
    }

    /// Rilegge gli agenti in background e aggiorna icona e isola.
    func refresh() {
        reader.readAsync { [weak self] agents in
            self?.menuBar?.update(busy: agents.filter { $0.isActive })
            self?.island?.update(agents)
            self?.lid.update(agents)
            self?.awayHold.update(agents)
            self?.beep.update(agents)
            if let self { self.updates?.tick(lidClosed: self.lid.isWorkingClosed, idle: self.shownAt == nil && !agents.contains { $0.isActive }) }
        }
    }

    /// La prima volta spiega cosa succede, perché il Mac chiuso continua a scaldare.
    func toggleLid() {
        if !LidMode.isEnabled && !UserDefaults.standard.bool(forKey: "coperchioSpiegato") {
            let a = NSAlert()
            a.messageText = tr("Continuare a coperchio chiuso?", "Keep working with the lid closed?")
            a.informativeText = tr("Mentre gli agenti lavorano puoi chiudere il coperchio: la mela pulsa e, quando hanno finito, il Mac va in stop. Riaprendolo serve la password.\n\nNon metterlo in borsa mentre lavora: resta acceso e scalda. Va in stop comunque con la batteria sotto il \(LidMode.minBattery)% o se scalda troppo.",
                                   "While agents work you can close the lid: the logo pulses and, when they finish, the Mac goes to sleep. Opening it asks for your password.\n\nDon't put it in a bag while it works: it stays on and gets warm. It sleeps anyway below \(LidMode.minBattery)% battery or if it gets too hot.")
            a.addButton(withTitle: tr("Attiva", "Turn on"))
            a.addButton(withTitle: tr("Annulla", "Cancel"))
            NSApp.activate(ignoringOtherApps: true)
            guard a.runModal() == .alertFirstButtonReturn else { return }
            UserDefaults.standard.set(true, forKey: "coperchioSpiegato")
        }
        LidMode.isEnabled.toggle()
        lid.evaluate()
        refresh()
    }

    func schedule(interval: TimeInterval) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in self?.tick() }
        timer?.tolerance = interval * 0.2
    }

    func tick() {
        let idle = systemIdleSeconds()
        let now = Date()

        // A coperchio chiuso non c'è niente da mostrare: conta solo sapere quando finiscono.
        if lid.isWorkingClosed {
            if now.timeIntervalSince(lastMenuRefresh) >= 9 { lastMenuRefresh = now; refresh() }
            return
        }

        if let shownAt {
            // Qualsiasi tocco di mouse, trackpad o tastiera chiude la schermata.
            if idle < 1.5 && now.timeIntervalSince(shownAt) > 2 && now > manualUntil { hide(); return }
            if now.timeIntervalSince(lastRefresh) >= 10 {
                lastRefresh = now
                let agents = reader.read()
                let showing = worthShowing(agents)
                if showing { lastBusyAt = now }
                beep.update(agents)
                menuBar?.update(busy: agents.filter { $0.isActive })
                let finished = now.timeIntervalSince(lastBusyAt) > 0 && !showing
                for v in views { v.agents = agents; v.finishedNote = finished; v.needsDisplay = true }
                if finished && now.timeIntervalSince(lastBusyAt) >= cfg.offAfter {
                    log(tr("agenti fermi da \(Int(cfg.offAfter))s: spengo lo schermo", "agents idle for \(Int(cfg.offAfter))s: turning the screen off"))
                    turnDisplayOff()
                    return
                }
            }
            if now.timeIntervalSince(lastDrift) >= 60 {
                lastDrift = now
                for v in views { v.anchor = CGPoint(x: .random(in: 0...1), y: .random(in: 0...1)); v.needsDisplay = true }
            }
            return
        }

        if now.timeIntervalSince(lastMenuRefresh) >= 15 {
            lastMenuRefresh = now
            refresh()
        }

        if idle < cfg.idle { handledThisIdle = false; awayHold.stop(tr("sei tornato", "you are back")); return }
        if handledThisIdle { return }
        handledThisIdle = true

        let holders = legitimateDisplayHolders(ignore: cfg.ignore)
        if !holders.isEmpty { log(tr("schermo tenuto acceso da \(holders): non intervengo", "screen kept on by \(holders): leaving it alone")); return }

        let agents = reader.read()
        let working = worthShowing(agents)
        // Spegnendo il monitor si spegnerebbe anche la mela: se si può abbassare, meglio il nero.
        let keepLogo = AwayMode.current == .automatic && lid.isPulsingAtDesk && dimmer.canDim()
        if working && AwayMode.current.turnsDisplayOff() && !keepLogo {
            log(tr("inattivo da \(Int(idle))s con agenti al lavoro: spengo il display, il Mac resta sveglio", "idle for \(Int(idle))s with agents working: turning the display off, the Mac stays awake"))
            awayHold.start()
            displaySleepNow()
        } else if working {
            log(tr("inattivo da \(Int(idle))s con agenti al lavoro: schermata nera", "idle for \(Int(idle))s with agents working: black screen"))
            show(agents: agents)
        } else {
            log(tr("inattivo da \(Int(idle))s, nessun agente al lavoro: spengo lo schermo", "idle for \(Int(idle))s, no agents working: turning the screen off"))
            displaySleepNow()
        }
    }

    func show(agents: [Agent]) {
        guard shownAt == nil else { return }
        previousApp = NSWorkspace.shared.frontmostApplication
        lastBusyAt = Date(); lastRefresh = Date(); lastDrift = Date()
        coverScreens(agents)
        NSApp.activate(ignoringOtherApps: true)
        windows.first?.value.makeKey()
        NSCursor.hide()
        // Teniamo acceso lo schermo noi, finché la schermata è visibile.
        IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleDisplaySleep as CFString,
                                    IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                    tr("Screen Pill: stato degli agenti", "Screen Pill: agent status") as CFString, &assertion)
        shownAt = Date()
        island?.suspend(true)
        schedule(interval: 0.5)
    }

    /// Vale la pena tenere acceso lo schermo per loro? A coperchio chiuso con il monitor anche per
    /// chi aspetta te: spegnendolo si spegnerebbe la mela che lampeggia.
    func worthShowing(_ agents: [Agent]) -> Bool {
        agents.contains { $0.isBusy || (lid.isPulsingAtDesk && $0.isWaiting && Date().timeIntervalSince($0.waitingSince) < LidMode.waitingLimit) }
    }

    /// Un nero per ogni schermo. Se gli schermi cambiano si aggiungono, tolgono o ridimensionano
    /// solo quelli cambiati, senza chiudere e riaprire tutto.
    func coverScreens(_ agents: [Agent]) {
        lid.evaluate()
        let screens = NSScreen.screens
        // Lo stato va sull'OLED del Mac, dove il nero è spento davvero; se non c'è, dove sta la barra dei menu.
        let forText = (AwayMode.hasOLED ? screens.first(where: isBuiltin) : nil) ?? screens.first
        let ids = Set(screens.map(displayID))
        for (id, w) in windows where !ids.contains(id) { w.orderOut(nil); windows[id] = nil }
        for screen in screens {
            let id = displayID(screen)
            if let w = windows[id], let v = w.contentView as? StatusView {
                if w.frame != screen.frame { w.setFrame(screen.frame, display: true) }
                if v.showText != (screen == forText) { v.showText = screen == forText; v.needsDisplay = true }
                continue
            }
            let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.level = .screenSaver
            w.backgroundColor = .black
            w.isOpaque = true
            w.hasShadow = false
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            w.isReleasedWhenClosed = false
            let v = StatusView(frame: NSRect(origin: .zero, size: screen.frame.size))
            v.agents = agents
            v.anchor = CGPoint(x: .random(in: 0...1), y: .random(in: 0...1))
            v.showText = screen == forText
            w.contentView = v
            w.setFrame(screen.frame, display: true)
            w.orderFrontRegardless()
            windows[id] = w
        }
        // I monitor servono solo se lo stato è lì; altrimenti si abbassano. A coperchio chiuso si
        // abbassa anche quello con lo stato: resta acceso solo per far pulsare la mela.
        if lid.isPulsingAtDesk || (forText.map(isBuiltin) == true && screens.count > 1) { dimmer.dim() } else { dimmer.restore() }
    }

    func hide() {
        guard shownAt != nil else { return }
        dimmer.restore()
        for w in windows.values { w.orderOut(nil) }
        windows.removeAll()
        NSCursor.unhide()
        if assertion != 0 { IOPMAssertionRelease(assertion); assertion = 0 }
        shownAt = nil
        island?.suspend(false)
        if let p = previousApp, p.processIdentifier != ProcessInfo.processInfo.processIdentifier { p.activate() }
        previousApp = nil
        schedule(interval: 5)
        log(tr("schermata chiusa", "black screen closed"))
    }

    func turnDisplayOff() {
        hide()
        dimmer.restoreAndWait()      // a display spento il monitor non risponde più
        handledThisIdle = true
        displaySleepNow()
    }
}

// MARK: - Main

/// Vero quando gira come app, falso da terminale.
let isAppBundle = Bundle.main.bundleURL.pathExtension == "app"

// Fino alla 1.2 l'app aveva un altro id: al primo avvio porta con sé le impostazioni.
if isAppBundle, !UserDefaults.standard.bool(forKey: "impostazioniMigrate") {
    let old = UserDefaults.standard.persistentDomain(forName: "io.github.m-moschetta.schermo-agenti") ?? [:]
    for (k, v) in old where !k.hasPrefix("loginItem") && UserDefaults.standard.object(forKey: k) == nil { UserDefaults.standard.set(v, forKey: k) }
    UserDefaults.standard.set(true, forKey: "impostazioniMigrate")
}

// Processo di guardia del coperchio (vedi lid.swift): non è un'altra copia dell'app.
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == Lid.guardArgument, let pid = pid_t(CommandLine.arguments[2]) {
    Lid.runGuard(for: pid)
}

let cfg = Config.fromArgs()

/// Da terminale non c'è una media pronta: si misura per qualche secondo.
func measuredReader() -> AgentReader {
    let r = AgentReader()
    _ = r.read()                    // dice quali processi seguire
    EnergyMeter.shared.measureNow()
    return r
}

if cfg.statusOnly {
    let agents = measuredReader().read().sorted { ($0.isBusy ? 0 : 1, -$0.since.timeIntervalSince1970) < ($1.isBusy ? 0 : 1, -$1.since.timeIntervalSince1970) }
    print(tr("inattivo da", "idle for") + " \(Int(systemIdleSeconds()))s")
    print(tr("blocchi schermo legittimi", "legitimate screen holds") + ": \(legitimateDisplayHolders(ignore: cfg.ignore))")
    let battery = Battery.read()
    if let b = battery { print(tr("batteria", "battery") + ": \(b.text)") }
    if let p = powerLine(EnergyMeter.shared.power(), plugged: battery?.plugged ?? false) { print(p) }
    for a in agents {
        var s = "[\(a.isWaiting ? "waiting" : a.status)] \(a.source) · \(a.name) (\(a.project))"
        if let p = a.plan { s += " — \(p.completed)/\(p.total)" + (p.current.map { " · \($0)" } ?? "") }
        if let e = estimate(a) { s += " · " + tr("fine tra ~\(durationText(e.remaining)) (trascorsi \(durationText(e.elapsed)))", "done in ~\(durationText(e.remaining)) (\(durationText(e.elapsed)) elapsed)") }
        if let w = a.power { s += " · \(w.text)" }
        if CommandLine.arguments.contains("--links"), let l = MenuBar.link(for: a) { s += "\n      → \(l)" }
        print(s)
    }
    exit(0)
}

// --snapshot FILE.png: disegna la schermata su un'immagine, senza mostrarla.
if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
    let size = NSScreen.main?.frame.size ?? NSSize(width: 1728, height: 1117)
    let v = StatusView(frame: NSRect(origin: .zero, size: size))
    v.agents = measuredReader().read()
    v.anchor = CGPoint(x: 0.25, y: 0.3)
    guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { exit(1) }
    v.cacheDisplay(in: v.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

// --menu: stampa il menu della barra come apparirebbe ora, ed esce.
if CommandLine.arguments.contains("--menu") {
    let mb = MenuBar(reader: measuredReader())
    let lid = LidMode()
    mb.lid = lid
    let m = NSMenu()
    mb.menuNeedsUpdate(m)
    print("icona: \(mb.item.button?.attributedTitle.string ?? "")")
    for i in m.items {
        print(i.isSeparatorItem ? "────" : "\(i.title)\(i.subtitle.map { "\n      \($0)" } ?? "")")
        for s in i.submenu?.items ?? [] where !s.isSeparatorItem { print("      \(s.state == .on ? "✓" : "·") \(s.title)") }
    }
    // --menu --click "Titolo": esegue la voce come se la cliccassi.
    if let c = CommandLine.arguments.firstIndex(of: "--click"), c + 1 < CommandLine.arguments.count,
       let item = m.items.first(where: { $0.title == CommandLine.arguments[c + 1] }), let action = item.action {
        NSApp.sendAction(action, to: item.target, from: item)
        print("cliccato: \(item.title) → \(String(describing: item.representedObject))")
    }
    exit(0)
}
// --remove-login-item: toglie l'app dagli elementi di login ed esce (lo usa uninstall.sh).
if CommandLine.arguments.contains("--remove-login-item") {
    try? SMAppService.mainApp.unregister()
    exit(0)
}
if isAppBundle {
    // Registro e cartella del blocco tengono il nome di prima: così restano le
    // impostazioni e una vecchia Schermo Agenti non può girare insieme a questa.
    let logPath = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/schermo-agenti.log").path
    freopen(logPath, "a", stderr)
}

// Anche le versioni precedenti di install.sh, prive del lock, usano questa etichetta.
func launchAgentAttivo() -> Bool {
    let processo = Process()
    processo.executableURL = URL(fileURLWithPath: "/bin/launchctl")
    processo.arguments = ["list", "local.schermo-agenti"]
    let uscita = Pipe()
    processo.standardOutput = uscita
    processo.standardError = FileHandle.nullDevice
    do { try processo.run() } catch { return false }
    let dati = uscita.fileHandleForReading.readDataToEndOfFile()
    processo.waitUntilExit()
    return processo.terminationStatus == 0 &&
        String(decoding: dati, as: UTF8.self).contains(#""PID" ="#)
}

// Una sola copia alla volta (per esempio l'app e la versione di install.sh insieme).
let lockDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Schermo Agenti")
try? FileManager.default.createDirectory(at: lockDir, withIntermediateDirectories: true)
let lockFD = open(lockDir.appendingPathComponent("lock").path, O_CREAT | O_RDWR, 0o644)
if !cfg.preview && (flock(lockFD, LOCK_EX | LOCK_NB) != 0 || (isAppBundle && launchAgentAttivo())) {
    log(tr("Screen Pill (o Schermo Agenti) è già in esecuzione: esco", "Screen Pill (or Schermo Agenti) is already running: quitting"))
    exit(0)
}

if isAppBundle {
    // Al primo avvio si aggiunge agli elementi di login (si toglie dal menu).
    if !CommandLine.arguments.contains("--no-login-item") && UserDefaults.standard.string(forKey: "loginItemApp") != "Screen Pill" {
        // Se macOS rifiuta (capita subito dopo aver tolto la versione vecchia) si riprova al prossimo avvio.
        do {
            try SMAppService.mainApp.register()
            UserDefaults.standard.set("Screen Pill", forKey: "loginItemApp")
            log(tr("aggiunta agli elementi di login", "added to login items"))
        } catch { log(tr("elemento di login non aggiunto: \(error.localizedDescription) (stato \(SMAppService.mainApp.status.rawValue))", "login item not added: \(error.localizedDescription) (status \(SMAppService.mainApp.status.rawValue))")) }
    }
}

let controller = Controller(cfg: cfg)
controller.start()
// Uscita ordinata anche con kill: chiude l'attività nativa.
signal(SIGTERM, SIG_IGN)
let sigterm = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
sigterm.setEventHandler { NSApp.terminate(nil) }
sigterm.resume()
app.run()
