// Lavori in background: l'agente ha chiuso il turno, ma aspetta un comando ancora in corso
// (una build, un rendering). Per chi guarda è ancora al lavoro.

import Foundation

enum Background {
    /// Oltre un'ora è più facile che sia un server lasciato acceso.
    static let limit: TimeInterval = 3600

    /// Da quando gira il più recente comando in background di una sessione Claude Code; nil se non
    /// ce ne sono. Claude li avvia come processi figli, con una shell riconoscibile dagli argomenti.
    static func claudeSince(_ pid: pid_t) -> Date? {
        children(of: pid).filter { arguments(of: $0).contains("shell-snapshots") }
            .compactMap(started).filter { Date().timeIntervalSince($0) < limit }.max()
    }

    private static func children(of pid: pid_t) -> [pid_t] {
        var pids = [pid_t](repeating: 0, count: 512)
        let n = proc_listchildpids(pid, &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return n > 0 ? pids.prefix(Int(n)).filter { $0 > 0 } : []
    }

    private static func started(_ pid: pid_t) -> Date? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Date(timeIntervalSince1970: Double(info.pbi_start_tvsec))
    }

    private static func arguments(of pid: pid_t) -> String {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return "" }
        return String(decoding: buf.prefix(min(size, 4096)), as: UTF8.self)
    }

    /// Il titolo di un terminale di Grok Build ancora in corso e che ha scritto da poco; nil se
    /// nessuno. Un server acceso ma fermo resta "running" per ore: conta solo se si muove.
    static func grokTitle(in project: URL, quiet: TimeInterval) -> String? {
        let dir = project.appendingPathComponent("terminals"), fm = FileManager.default
        for f in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            guard let m = try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  Date().timeIntervalSince(m) < quiet, let fh = try? FileHandle(forReadingFrom: f) else { continue }
            defer { try? fh.close() }
            let text = String(decoding: (try? fh.read(upToCount: 64_000)) ?? Data(), as: UTF8.self)
            guard text.hasPrefix("---\n"), let end = text.range(of: "\n---\n") else { continue }
            var head: [String: String] = [:]
            for line in text[..<end.lowerBound].split(separator: "\n") {
                let p = line.split(separator: ":", maxSplits: 1)
                if p.count == 2 { head[String(p[0])] = p[1].trimmingCharacters(in: CharacterSet(charactersIn: " \"")) }
            }
            // Se Grok muore il file resta "running": il processo deve esserci davvero.
            guard head["status"] == "running", let pid = head["pid"].flatMap({ pid_t($0) }), kill(pid, 0) == 0 || errno == EPERM else { continue }
            return head["title"] ?? ""
        }
        return nil
    }
}
