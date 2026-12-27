// La pillola chiusa come attività nativa di macOS (Live Activity, da macOS 27.3).
//
// La disegna il sistema, così convive con Musica, timer e le altre attività: è macOS
// a decidere come mostrarle insieme. Per avviarla dal background serve una finestra
// visibile dell'app: basta il pannello trasparente dell'isola (island.swift).

import Cocoa
#if arch(arm64) && canImport(ActivityKit)
import ActivityKit
#endif

/// Pillola di sistema, dove esiste.
protocol SystemPill: AnyObject {
    /// Mostra, aggiorna o chiude l'attività secondo gli agenti al lavoro.
    func sync(_ agents: [Agent])
    /// Vero mentre il nostro elenco è aperto: la pillola si ritira e non si riavvia.
    var covered: Bool { get set }
    /// Chiude tutto; `wait` aspetta la conferma (quando l'app sta per uscire).
    func end(wait: Bool)
    /// Chiamata se macOS rifiuta l'attività più volte: l'isola torna a disegnarla da sé.
    var onUnavailable: (() -> Void)? { get set }
}

/// Serve l'app vera (con l'estensione dentro) e macOS 27.3; altrimenti nil.
func makeSystemPill() -> SystemPill? {
    #if arch(arm64) && canImport(ActivityKit)
    if #available(macOS 27.3, *), isAppBundle,
       let plugins = Bundle.main.builtInPlugInsURL,
       FileManager.default.fileExists(atPath: plugins.appendingPathComponent("EstensioneAgenti.appex").path) {
        return ActivityPill()
    }
    #endif
    return nil
}

#if arch(arm64) && canImport(ActivityKit)
@available(macOS 27.3, *)
final class ActivityPill: SystemPill {
    var onUnavailable: (() -> Void)?

    private var activity: Activity<AgentiAttributes>?
    private var lastState: AgentiAttributes.ContentState?
    private var lastSent = Date.distantPast
    private var watcher: Task<Void, Never>?
    private var chain: Task<Void, Never>?      // aggiornamenti in ordine, uno alla volta
    private var hiddenByUser = false           // nascosta con «Nascondi»: resta così finché non finiscono tutti
    private var failures = 0
    private var resuming = false               // torna dopo l'elenco: niente riga nel registro

    var covered = false {
        didSet {
            guard covered, !oldValue, activity != nil else { return }
            end(wait: false)
            resuming = true
        }
    }

    init() {
        // Attività rimaste da un'uscita improvvisa.
        let old = Activity<AgentiAttributes>.activities
        if !old.isEmpty { chain = Task { for a in old { await a.end(nil, dismissalPolicy: .immediate) } } }
    }

    func sync(_ agents: [Agent]) {
        let busy = activeFirst(agents)
        guard !busy.isEmpty else { hiddenByUser = false; end(wait: false); return }
        guard !covered else { return }
        // Spenta in Impostazioni di Sistema, o nascosta: si rispetta la scelta.
        guard !hiddenByUser, ActivityAuthorizationInfo().areActivitiesEnabled else { return }

        let state = Self.state(busy)
        // Se l'app si blocca, dopo due minuti macOS la segna come non aggiornata.
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(120))
        if let a = activity {
            // Si riscrive quando cambia qualcosa, o ogni minuto per spostare la scadenza.
            guard state != lastState || Date().timeIntervalSince(lastSent) > 60 else { return }
            lastState = state; lastSent = Date()
            enqueue { await a.update(content) }
            return
        }
        do {
            let a = try Activity.request(attributes: AgentiAttributes(), content: content, pushType: nil)
            activity = a; lastState = state; lastSent = Date(); failures = 0
            if !resuming { log(tr("attività nativa avviata: \(busy.count) agenti al lavoro", "native activity started: \(busy.count) agents working")) }
            resuming = false
            watch(a)
        } catch {
            failures += 1
            log(tr("attività nativa rifiutata (\(failures)): \(error)", "native activity rejected (\(failures)): \(error)"))
            if failures == 3 { onUnavailable?() }
        }
    }

    func end(wait: Bool) {
        watcher?.cancel(); watcher = nil
        if let a = activity {
            activity = nil; lastState = nil
            enqueue { await a.end(nil, dismissalPolicy: .immediate) }
        }
        if wait, let t = chain {
            let done = DispatchSemaphore(value: 0)
            Task.detached { await t.value; done.signal() }
            _ = done.wait(timeout: .now() + 1.5)
        }
    }

    private func enqueue(_ work: @escaping () async -> Void) {
        let previous = chain
        chain = Task.detached { await previous?.value; await work() }
    }

    /// Segue la fine dell'attività: `ended` è il limite di 8 ore di macOS (la si riavvia
    /// al prossimo aggiornamento), `dismissed` è l'utente che l'ha nascosta.
    private func watch(_ a: Activity<AgentiAttributes>) {
        watcher = Task { @MainActor [weak self] in
            for await s in a.activityStateUpdates {
                guard let self, !Task.isCancelled, self.activity?.id == a.id else { return }
                if s == .ended || s == .dismissed {
                    log(tr("attività nativa terminata da macOS: \(s)", "native activity ended by macOS: \(s)"))
                    self.hiddenByUser = s == .dismissed
                    self.activity = nil; self.lastState = nil
                    return
                }
            }
        }
    }

    private static func state(_ busy: [Agent]) -> AgentiAttributes.ContentState {
        .init(alLavoro: busy.count,
              inAttesa: busy.filter { $0.isWaiting }.count,
              tempo: soonest(busy).map { durationText($0.remaining, short: true) } ?? "",
              righe: busy.prefix(4).map { a in
                  .init(nome: String(a.name.prefix(60)), dettaglio: String(rowDetail(a).prefix(90)), tempo: rowTime(a), fonte: a.source)
              })
    }
}
#endif
