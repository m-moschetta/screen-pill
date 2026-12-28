// Agenti di altre app: Codex, Droid (Factory) e Antigravity.
//
// Ognuno salva lo stato in locale in un formato suo, non documentato:
//   Codex        ~/.codex/sessions/AAAA/MM/GG/rollout-*.jsonl (+ session_index.jsonl per i titoli)
//   Droid        ~/.factory/sessions/<cartella>/<id>.jsonl
//   Antigravity  ~/.gemini/antigravity/conversation_summaries.db (+ brain/<id>/task.md)
//   Grok Build   ~/.grok/agent-host-daemon (le sessioni sul Mac) e
//                ~/.grok/build-desktop/tracked-tasks.json (la bacheca delle attività)
// Se un aggiornamento di queste app cambia formato, l'agente semplicemente sparisce
// dalla schermata: niente si rompe.

import AppKit
import SQLite3

private let recentWindow: TimeInterval = (Double(ProcessInfo.processInfo.environment["SCHERMO_AGENTI_RECENT_H"] ?? "") ?? 1) * 3600  // chi ha finito di recente resta in elenco (ore, default 1)
private let staleBusy: TimeInterval = 15 * 60     // "al lavoro" ma fermo da 15 min: lo consideriamo finito

private let staleTask: TimeInterval = 2 * 3600    // un'attività Grok ferma da più tempo non tiene sveglio il Mac

/// Vero se l'app è aperta (sempre, nelle prove con una home finta).
private func isAppOpen(_ bundle: String) -> Bool {
    ProcessInfo.processInfo.environment["SCHERMO_AGENTI_HOME"] != nil
        || !NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty
}

private func stamp(_ url: URL) -> (size: UInt64, mtime: Date)? {
    guard let a = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
    return ((a[.size] as? NSNumber)?.uint64Value ?? 0, (a[.modificationDate] as? Date) ?? .distantPast)
}

private func readChunk(_ url: URL, tail: Bool, bytes: UInt64) -> String {
    guard let fh = try? FileHandle(forReadingFrom: url) else { return "" }
    defer { try? fh.close() }
    let size = (try? fh.seekToEnd()) ?? 0
    let start: UInt64 = tail ? (size > bytes ? size - bytes : 0) : 0
    try? fh.seek(toOffset: start)
    let data = tail ? ((try? fh.readToEnd()) ?? Data()) : ((try? fh.read(upToCount: Int(bytes))) ?? Data())
    return String(decoding: data, as: UTF8.self)
}

/// Righe JSON che contengono almeno una delle parole chiave (filtro veloce prima del parse).
private func jsonLines(_ text: String, containing keys: [String]) -> [[String: Any]] {
    var out: [[String: Any]] = []
    for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
        guard keys.isEmpty || keys.contains(where: { line.contains($0) }) else { continue }
        if let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] { out.append(o) }
    }
    return out
}

private let isoFrac: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
private let isoPlain = ISO8601DateFormatter()
func isoDate(_ s: Any?) -> Date? {
    guard let s = s as? String else { return nil }
    return isoFrac.date(from: s) ?? isoPlain.date(from: s)
}

private func shortTitle(_ s: String, max: Int = 70) -> String {
    var t = s.split(separator: "\n").first.map(String.init) ?? s
    t = t.trimmingCharacters(in: CharacterSet(charactersIn: "# ").union(.whitespaces))
    return t.count > max ? String(t.prefix(max - 1)) + "…" : t
}

/// Conta una lista di passi con stati pending / in_progress / completed.
private func summarize(_ items: [(String, String)]) -> PlanSummary? {
    guard !items.isEmpty else { return nil }
    return PlanSummary(total: items.count,
                       completed: items.filter { $0.1 == "completed" }.count,
                       current: items.first(where: { $0.1 == "in_progress" })?.0 ?? items.first(where: { $0.1 == "pending" })?.0)
}

final class OtherAgentsReader {
    // SCHERMO_AGENTI_HOME: cartella alternativa alla home, solo per le prove.
    private let home = ProcessInfo.processInfo.environment["SCHERMO_AGENTI_HOME"].map { URL(fileURLWithPath: $0) }
        ?? FileManager.default.homeDirectoryForCurrentUser
    private var cache: [String: (key: String, agent: Agent?)] = [:]
    private var codexTitles: [String: String] = [:]
    private var codexIndexKey = ""

    func read() -> [Agent] { codex() + droid() + antigravity() + grok() }

    private func cached(_ url: URL, _ build: (Date) -> Agent?) -> Agent? {
        guard let st = stamp(url), Date().timeIntervalSince(st.mtime) < recentWindow else { return nil }
        // Lo stato "al lavoro" scade col tempo anche se il file non cambia: la chiave include i minuti.
        let key = "\(st.size)-\(st.mtime.timeIntervalSince1970)-\(Int(Date().timeIntervalSince(st.mtime) / 60))"
        if let c = cache[url.path], c.key == key { return c.agent }
        let a = build(st.mtime)
        cache[url.path] = (key, a)
        return a
    }

    // MARK: Codex

    private func codex() -> [Agent] {
        let base = home.appendingPathComponent(".codex/sessions")
        guard FileManager.default.fileExists(atPath: base.path) else { return [] }
        loadCodexTitles()
        // Il file sta nella cartella del giorno in cui è nata la conversazione, che si può
        // riprendere anche settimane dopo: si guardano tutti, ma si leggono solo i recenti.
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard let all = FileManager.default.enumerator(at: base, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return [] }
        var agents: [Agent] = []
        for case let f as URL in all where f.pathExtension == "jsonl" {
            guard let m = try? f.resourceValues(forKeys: Set(keys)).contentModificationDate,
                  Date().timeIntervalSince(m) < recentWindow else { continue }
            if let a = cached(f, { parseCodex(f, mtime: $0) }) { agents.append(a) }
        }
        return agents
    }

    /// Inizio e fine dell'ultimo turno e lista dei passi, letti dal registro della conversazione.
    private struct CodexTurn {
        var offset: UInt64 = 0      // fin dove si è già letto
        var started: Date?, ended: Date?
        var plan: [(String, String)] = []
        var asked: Date?            // domanda per te ancora senza risposta

        mutating func add(_ text: String) {
            for o in jsonLines(text, containing: ["task_started", "task_complete", "turn_aborted", "update_plan", "request_user_input", "\"role\":\"user\""]) {
                let p = o["payload"] as? [String: Any] ?? [:]
                let ts = isoDate(o["timestamp"])
                switch (o["type"] as? String, p["type"] as? String) {
                case ("event_msg", "task_started"): started = ts; asked = nil
                case ("event_msg", "task_complete"), ("event_msg", "turn_aborted"): ended = ts; asked = nil
                case ("response_item", "function_call") where p["name"] as? String == "update_plan":
                    if let args = (p["arguments"] as? String).flatMap({ try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }),
                       let steps = args["plan"] as? [[String: Any]] {
                        plan = steps.map { ($0["step"] as? String ?? "", $0["status"] as? String ?? "pending") }
                    }
                // La risposta arriva come tuo messaggio. I permessi per i comandi invece non
                // finiscono nel registro, quindi da qui non si vedono.
                case ("response_item", "function_call") where (p["name"] as? String ?? "").hasPrefix("request_user_input"): asked = ts
                case ("response_item", "message") where p["role"] as? String == "user": asked = nil
                default: break
                }
            }
        }
    }

    private var codexTurns: [String: CodexTurn] = [:]

    /// Un turno lungo scrive molti MB, quindi il suo inizio può essere lontano dalla fine del
    /// file: la prima volta si torna indietro finché non lo si trova, poi si legge solo il nuovo.
    private func codexTurn(_ url: URL) -> CodexTurn {
        guard let fh = try? FileHandle(forReadingFrom: url), let size = try? fh.seekToEnd() else { return CodexTurn() }
        defer { try? fh.close() }
        /// Legge da `start` fino all'ultima riga completa.
        func read(from start: UInt64, into t: inout CodexTurn) {
            try? fh.seek(toOffset: start)
            guard let data = try? fh.read(upToCount: Int(size - start)), let nl = data.lastIndex(of: 0x0A) else { t.offset = start; return }
            t.add(String(decoding: data[...nl], as: UTF8.self))
            t.offset = start + UInt64(data.distance(from: data.startIndex, to: nl)) + 1
        }
        if var t = codexTurns[url.path], t.offset <= size {
            if t.offset < size { read(from: t.offset, into: &t) }
            codexTurns[url.path] = t
            return t
        }
        var window: UInt64 = 1_500_000
        while true {
            var t = CodexTurn()
            read(from: size > window ? size - window : 0, into: &t)
            if t.started != nil || t.ended != nil || window >= size { codexTurns[url.path] = t; return t }
            window *= 4
        }
    }

    private func loadCodexTitles() {
        let idx = home.appendingPathComponent(".codex/session_index.jsonl")
        guard let st = stamp(idx) else { return }
        let key = "\(st.size)-\(st.mtime.timeIntervalSince1970)"
        guard key != codexIndexKey else { return }
        codexIndexKey = key
        for o in jsonLines(readChunk(idx, tail: true, bytes: 400_000), containing: ["thread_name"]) {
            if let id = o["id"] as? String, let n = o["thread_name"] as? String, !n.isEmpty { codexTitles[id] = n }
        }
    }

    private func parseCodex(_ url: URL, mtime: Date) -> Agent? {
        let head = jsonLines(readChunk(url, tail: false, bytes: 200_000), containing: ["session_meta", "user_message"])
        guard let meta = head.first(where: { $0["type"] as? String == "session_meta" })?["payload"] as? [String: Any] else { return nil }
        let id = meta["id"] as? String ?? ""
        let cwd = meta["cwd"] as? String ?? ""
        let project = (cwd as NSString).lastPathComponent

        let turn = codexTurn(url)
        let started = turn.started, ended = turn.ended
        let open = started != nil && (ended == nil || ended! < started!)
        let busy = open && Date().timeIntervalSince(mtime) < staleBusy

        var title = codexTitles[id]
        if title == nil, let um = head.first(where: { ($0["payload"] as? [String: Any])?["type"] as? String == "user_message" }),
           let msg = (um["payload"] as? [String: Any])?["message"] as? String, !msg.hasPrefix("<") {
            title = shortTitle(msg)
        }
        var a = Agent(name: title ?? project, status: busy ? "busy" : "idle",
                      since: busy ? (started ?? mtime) : (ended ?? mtime), project: title == nil ? "" : project, plan: summarize(turn.plan))
        a.source = "Codex"
        if open { a.askedAt = turn.asked }
        // Un comando lungo non scrive niente nel registro: finché il turno è aperto (e il file
        // recente, vedi `cached`) il Mac chiuso resta sveglio anche se sembra fermo.
        a.keepAwake = busy || (open && turn.asked == nil)
        a.appBundle = "com.openai.codex"
        if !id.isEmpty { a.openLink = "codex://threads/\(id)" }
        return a
    }

    // MARK: Droid (Factory)

    private func droid() -> [Agent] {
        let base = home.appendingPathComponent(".factory/sessions")
        guard let dirs = try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: [.contentModificationDateKey]) else { return [] }
        var agents: [Agent] = []
        for d in dirs {
            // Salta le cartelle non toccate nell'ultima ora.
            if let m = try? d.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
               Date().timeIntervalSince(m) > recentWindow { continue }
            guard let files = try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil) else { continue }
            for f in files where f.pathExtension == "jsonl" {
                if let a = cached(f, { parseDroid(f, mtime: $0) }) { agents.append(a) }
            }
        }
        return agents
    }

    private func parseDroid(_ url: URL, mtime: Date) -> Agent? {
        guard let start = jsonLines(readChunk(url, tail: false, bytes: 64_000), containing: ["session_start"])
                .first(where: { $0["type"] as? String == "session_start" }) else { return nil }
        let cwd = start["cwd"] as? String ?? ""
        let project = (cwd as NSString).lastPathComponent

        var lastType = "", lastUserAt: Date?, lastAt: Date?
        var todos: [(String, String)] = []
        var asked: (id: String, at: Date?)?      // AskUser o piano da approvare, senza risposta
        for o in jsonLines(readChunk(url, tail: true, bytes: 1_000_000), containing: []) {
            let type = o["type"] as? String ?? ""
            guard type == "message" || type == "agent_turn_outcome" else { continue }
            lastType = type
            if let ts = isoDate(o["timestamp"]) { lastAt = ts }
            let m = o["message"] as? [String: Any] ?? [:]
            if m["role"] as? String == "user", let ts = isoDate(o["timestamp"]) {
                // Un messaggio "user" fatto solo di risultati di strumenti non è un nuovo turno.
                let content = m["content"] as? [[String: Any]] ?? []
                if !content.allSatisfy({ $0["type"] as? String == "tool_result" }) { lastUserAt = ts; asked = nil }
                if content.contains(where: { $0["tool_use_id"] as? String == asked?.id }) { asked = nil }
            }
            for c in (m["content"] as? [[String: Any]]) ?? [] where c["type"] as? String == "tool_use" && ["AskUser", "ExitSpecMode"].contains(c["name"] as? String ?? "") {
                asked = (c["id"] as? String ?? "", isoDate(o["timestamp"]))
            }
            for c in (m["content"] as? [[String: Any]]) ?? [] where c["type"] as? String == "tool_use" && c["name"] as? String == "TodoWrite" {
                if let list = (c["input"] as? [String: Any])?["todos"] as? [[String: Any]] {
                    todos = list.map { ($0["content"] as? String ?? "", $0["status"] as? String ?? "pending") }
                }
            }
        }
        let busy = lastType == "message" && Date().timeIntervalSince(mtime) < staleBusy
        // Droid usa come titolo la prima riga del prompt: se è lunga è un prompt, non un titolo,
        // e la cartella di lavoro distingue meglio gli agenti lanciati in parallelo.
        let raw = (start["title"] as? String ?? "").split(separator: "\n").first.map(String.init) ?? ""
        let isPrompt = raw.count > 60 || raw.isEmpty
        var a = Agent(name: isPrompt ? project : shortTitle(raw), status: busy ? "busy" : "idle",
                      since: busy ? (lastUserAt ?? mtime) : (lastAt ?? mtime), project: isPrompt ? "" : project, plan: summarize(todos))
        a.source = "Droid"
        if lastType == "message", let q = asked { a.askedAt = q.at ?? mtime }
        a.keepAwake = busy || (lastType == "message" && asked == nil)      // come per Codex
        a.appBundle = "com.electron.factory"
        // Factory apre la sessione con factory-desktop://sessions/<id> (rotta "/sessions/<id>" dell'app).
        if let id = start["id"] as? String, id.range(of: "^[0-9a-fA-F-]{36}$", options: .regularExpression) != nil {
            a.openLink = "factory-desktop://sessions/\(id)"
        }
        return a
    }

    // MARK: Antigravity

    private func antigravity() -> [Agent] {
        let base = home.appendingPathComponent(".gemini/antigravity")
        let dbPath = base.appendingPathComponent("conversation_summaries.db").path
        guard FileManager.default.fileExists(atPath: dbPath) else { return [] }
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { sqlite3_close(db); return [] }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 200)
        let sql = """
            SELECT conversation_id, title, status, not_fully_idle, last_modified_time, last_user_input_time, step_count, workspace_uris
            FROM conversation_summaries WHERE killed = 0 ORDER BY last_modified_time DESC LIMIT 30
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }

        func text(_ i: Int32) -> String { sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? "" }
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm:ss"; df.timeZone = TimeZone(identifier: "UTC")
        func date(_ s: String) -> Date? { df.date(from: String(s.prefix(19))) }   // "2026-12-17 22:17:28.86+00:00"

        // Ad app chiusa nessuno lavora: uno stato "in corso" è rimasto lì da un'uscita improvvisa.
        let appOpen = isAppOpen("com.google.antigravity")
        var agents: [Agent] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let id = text(0), status = text(2)
            let busy = appOpen && (status.contains("RUNNING") || status.contains("BUSY") || status.contains("CANCELING") || sqlite3_column_int(stmt, 3) != 0)
            let modified = date(text(4)) ?? .distantPast
            if !busy && Date().timeIntervalSince(modified) > recentWindow { continue }
            let project = text(7).split(separator: ",").first.map { (String($0).replacingOccurrences(of: "file://", with: "") as NSString).lastPathComponent } ?? ""
            var a = Agent(name: shortTitle(text(1).isEmpty ? tr("Conversazione Antigravity", "Antigravity conversation") : text(1)),
                          status: busy ? "busy" : "idle",
                          since: busy ? (date(text(5)) ?? modified) : modified,
                          project: project,
                          plan: taskList(base.appendingPathComponent("brain/\(id)/task.md")))
            a.source = "Antigravity"
            a.appBundle = "com.google.antigravity"
            a.keepAwake = busy && Date().timeIntervalSince(modified) < recentWindow
            if a.plan == nil { a.note = tr("\(sqlite3_column_int(stmt, 6)) passi", "\(sqlite3_column_int(stmt, 6)) steps") }
            agents.append(a)
        }
        return agents
    }

    // MARK: Grok Build

    private static let grokBundle = "com.todesktop.230313mzl4w4u92"
    /// Da quando vediamo lavorare ogni sessione: Grok non scrive quando comincia un turno.
    private var grokSince: [String: Date] = [:]

    /// Sessioni e bacheca possono parlare della stessa attività: vince la sessione.
    private func grok() -> [Agent] {
        let sessions = grokSessions(), titles = Set(sessions.map(\.name))
        return sessions + grokBuild().filter { !titles.contains($0.name) }
    }

    /// Le sessioni che girano sul Mac. Il processo degli agenti scrive ogni pochi secondi quanti
    /// turni ha in corso, ma non quali: sono le sessioni con l'attività più recente.
    private func grokSessions() -> [Agent] {
        func json(_ u: URL) -> [String: Any]? {
            (try? Data(contentsOf: u)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        }
        func ms(_ v: Any?) -> Date? { (v as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) } }
        let root = home.appendingPathComponent(".grok/agent-host-daemon"), fm = FileManager.default
        var turns = 0
        // Se il processo muore il file resta: vale solo se è fresco.
        if let h = json(root.appendingPathComponent("lifecycle/heartbeat.json")), let at = ms(h["wallMs"]),
           Date().timeIntervalSince(at) < 60 { turns = (h["activeTurns"] as? NSNumber)?.intValue ?? 0 }
        let dir = root.appendingPathComponent("sessions")
        let metas = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? [])
            .compactMap { json(dir.appendingPathComponent("\($0)/meta.json")) }
            .filter { $0["isArchived"] as? Bool != true }
            .compactMap { m in ms(m["updatedAtMs"]).map { (m, $0) } }
            .sorted { $0.1 > $1.1 }
        var agents: [Agent] = [], working: Set<String> = [], seen: Set<String> = []
        for (i, (m, updated)) in metas.enumerated() {
            var busy = i < turns
            let id = m["sessionId"] as? String ?? ""
            var plan = grokPlan(id, in: root), note: String?
            // Un terminale appartiene al progetto, non alla sessione: vale per la più recente.
            if let file = grokTranscript(id, in: root) {
                let project = file.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                let unfinished = plan.map { $0.completed < $0.total } ?? false
                if seen.insert(project.path).inserted, !busy,
                   let title = Background.grokTitle(in: project, quiet: unfinished ? 20 * 60 : 5 * 60) {
                    busy = true
                    note = "in background" + (title.isEmpty ? "" : ": " + shortTitle(title, max: 50))
                }
            }
            guard busy || Date().timeIntervalSince(updated) < recentWindow, !id.isEmpty else { continue }
            if busy { working.insert(id); if grokSince[id] == nil { grokSince[id] = Date() } }
            let folder = (m["workspacePaths"] as? [String])?.first.map { ($0 as NSString).lastPathComponent } ?? ""
            let title = m["title"] as? String ?? ""
            if busy, let p = plan, p.completed == p.total { plan = nil }      // la lista di una richiesta già finita
            var a = Agent(name: shortTitle(title.isEmpty ? tr("Sessione Grok Build", "Grok Build session") : title),
                          status: busy ? "busy" : "idle", since: busy ? grokSince[id]! : updated, project: folder, plan: plan)
            a.source = "Grok Build"
            a.appBundle = Self.grokBundle
            a.note = note
            a.keepAwake = busy && (note != nil || Date().timeIntervalSince(updated) < 3600)    // come Codex: un'ora di silenzio al massimo
            agents.append(a)
        }
        grokSince = grokSince.filter { working.contains($0.key) }
        return agents
    }

    private var grokPlans: [String: (key: String, plan: PlanSummary?)] = [:]

    private func grokTranscript(_ id: String, in root: URL) -> URL? {
        let projects = root.appendingPathComponent("projects")
        return ((try? FileManager.default.contentsOfDirectory(atPath: projects.path)) ?? [])
            .map { projects.appendingPathComponent("\($0)/agent-transcripts/\(id)/\(id).jsonl") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// L'ultima lista di passi (TodoWrite) nella trascrizione. Le voci possono arrivare una alla volta.
    private func grokPlan(_ id: String, in root: URL) -> PlanSummary? {
        guard let file = grokTranscript(id, in: root), let st = stamp(file) else { return nil }
        let key = "\(st.size)-\(st.mtime.timeIntervalSince1970)"
        if let c = grokPlans[id], c.key == key { return c.plan }
        var order: [String] = [], items: [String: (String, String)] = [:]
        for line in jsonLines(readChunk(file, tail: true, bytes: 4_000_000), containing: ["TodoWrite"]) {
            for block in ((line["message"] as? [String: Any])?["content"] as? [[String: Any]]) ?? [] {
                guard var input = block["input"] as? [String: Any] else { continue }
                if input["toolName"] as? String == "TodoWrite" {
                    if let s = input["arguments"] as? String { input = (try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any]) ?? [:] }
                    else { input = input["arguments"] as? [String: Any] ?? [:] }
                } else if block["name"] as? String != "TodoWrite" { continue }
                guard let todos = input["todos"] as? [[String: Any]] else { continue }
                let ids = todos.enumerated().map { $1["id"] as? String ?? "\($0)" }
                let update = input["merge"] as? Bool ?? ids.allSatisfy { items[$0] != nil }
                if !update { order = []; items = [:] }
                for (i, t) in zip(ids, todos) {
                    if items[i] == nil { order.append(i) }
                    items[i] = (t["content"] as? String ?? items[i]?.0 ?? "", t["status"] as? String ?? items[i]?.1 ?? "pending")
                }
            }
        }
        let plan = summarize(order.compactMap { items[$0] }.filter { $0.1 != "cancelled" })
        grokPlans[id] = (key, plan)
        return plan
    }

    /// La bacheca delle attività di Grok Build: ogni attività "in-progress" è un agente al lavoro,
    /// le sue sotto-attività (parentKey) danno l'avanzamento. Il file è una copia che l'app
    /// aggiorna mentre è aperta: ad app chiusa nessuna attività conta come "al lavoro".
    private func grokBuild() -> [Agent] {
        let url = home.appendingPathComponent(".grok/build-desktop/tracked-tasks.json")
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let accounts = root["accounts"] as? [String: Any] else { return [] }
        let bundle = Self.grokBundle
        let appOpen = isAppOpen(bundle)

        func ms(_ v: Any?) -> Date? {
            if let n = v as? NSNumber { return Date(timeIntervalSince1970: n.doubleValue / 1000) }
            if let s = v as? String, let d = Double(s) { return Date(timeIntervalSince1970: d / 1000) }
            return nil
        }
        var tasks: [[String: Any]] = []
        for case let acc as [String: Any] in accounts.values {
            for case let slot as [String: Any] in ((acc["slots"] as? [String: Any]) ?? [:]).values {
                let view = (slot["value"] as? [String: Any])?["view"] as? [String: Any]
                tasks += (view?["tasks"] as? [[String: Any]]) ?? []
            }
        }
        func step(_ status: String) -> String {
            switch status { case "done", "canceled", "for-review": return "completed"; case "in-progress": return "in_progress"; default: return "pending" }
        }
        var agents: [Agent] = []
        for t in tasks where (t["parentKey"] as? String ?? "").isEmpty {
            let status = t["statusId"] as? String ?? ""
            let updated = ms(t["updatedAtMs"]) ?? .distantPast
            let busy = appOpen && status == "in-progress"
            if !busy && !(status == "for-review" && Date().timeIntervalSince(updated) < recentWindow) { continue }
            let key = t["key"] as? String ?? ""
            let children = tasks.filter { ($0["parentKey"] as? String) == key && !key.isEmpty }
            var a = Agent(name: shortTitle(t["title"] as? String ?? tr("Attività Grok Build", "Grok Build task")),
                          status: busy ? "busy" : "idle", since: updated, project: key,
                          plan: summarize(children.map { ($0["title"] as? String ?? "", step($0["statusId"] as? String ?? "")) }))
            a.source = "Grok Build"
            a.appBundle = bundle
            a.keepAwake = busy && Date().timeIntervalSince(updated) < staleTask    // una scheda può restare "in corso" per giorni
            if !busy { a.note = tr("da rivedere", "to review") }
            agents.append(a)
        }
        return agents
    }

    /// task.md di Antigravity: "- [x]" fatto, "- [/]" in corso, "- [ ]" da fare.
    private func taskList(_ url: URL) -> PlanSummary? {
        guard let s = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        var items: [(String, String)] = []
        for line in s.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            for (mark, st) in [("- [x]", "completed"), ("- [X]", "completed"), ("- [/]", "in_progress"), ("- [ ]", "pending")] where t.hasPrefix(mark) {
                items.append((String(t.dropFirst(mark.count)).trimmingCharacters(in: .whitespaces), st))
            }
        }
        return summarize(items)
    }
}
