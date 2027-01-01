// Aggiornamenti: una volta al giorno Screen Pill guarda su GitHub se c'è una versione nuova e la
// propone con le novità. Scarica, controlla la firma e sostituisce l'app Sparkle, che c'è solo
// nell'app vera (scripts/make-app.sh): compilata da terminale, questa parte non fa niente.
//
// Riavviare l'app con il coperchio chiuso manderebbe il Mac in stop a metà lavoro: in quel caso
// l'aggiornamento aspetta.

import AppKit
#if canImport(Sparkle)
import Sparkle
#endif

protocol Updates: AnyObject {
    /// La versione nuova già trovata, se c'è.
    var available: String? { get }
    var automatic: Bool { get set }
    var onChange: (() -> Void)? { get set }
    func check()
    /// Chiamata spesso: installa quello che aspettava, se ora si può.
    func tick(lidClosed: Bool, idle: Bool)
}

func makeUpdates() -> Updates? {
    #if canImport(Sparkle)
    if isAppBundle, Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil { return SparkleUpdates() }
    #endif
    return nil
}

#if canImport(Sparkle)
final class SparkleUpdates: NSObject, Updates, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    private var controller: SPUStandardUpdaterController!
    private(set) var available: String? { didSet { if available != oldValue { onChange?() } } }
    var onChange: (() -> Void)?

    private var lidClosed = false
    private var relaunch: (() -> Void)?                     // chiesto da te: appena si riapre il coperchio
    private var silent: (install: () -> Void, since: Date)? // scaricato da sola: quando non lavora nessuno

    override init() {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: self)
    }

    var automatic: Bool {
        get { controller.updater.automaticallyDownloadsUpdates }
        set { controller.updater.automaticallyDownloadsUpdates = newValue }
    }

    func check() {
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }

    func tick(lidClosed: Bool, idle: Bool) {
        self.lidClosed = lidClosed
        guard !lidClosed else { return }
        if let r = relaunch { relaunch = nil; r(); return }
        // Se gli agenti non si fermano mai, dopo un giorno si aggiorna lo stesso: ci mette un attimo.
        if let s = silent, idle || Date().timeIntervalSince(s.since) > 86400 {
            silent = nil
            log(tr("aggiornamento: installo e riavvio", "update: installing and restarting"))
            s.install()
        }
    }

    // MARK: Sparkle

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        log(tr("aggiornamento trovato: \(item.displayVersionString)", "update found: \(item.displayVersionString)"))
        available = item.displayVersionString
    }
    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) { available = nil }
    func updater(_ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice, forUpdate item: SUAppcastItem, state: SPUUserUpdateState) {
        if choice == .skip { available = nil }
    }
    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        let e = error as NSError
        if e.domain == SUSparkleErrorDomain, e.code == 1001 { return }      // nessun aggiornamento
        log(tr("aggiornamento non riuscito: \(error.localizedDescription)", "update failed: \(error.localizedDescription)"))
    }

    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem, untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        guard lidClosed else { return false }
        relaunch = installHandler
        return true
    }

    /// Un'app nella barra dei menu non si chiude quasi mai: il momento lo scegliamo noi.
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        silent = (immediateInstallHandler, Date())
        return true
    }

    /// La finestra si apre dietro a quello che stai facendo; intanto avvisa l'icona nella barra dei menu.
    var supportsGentleScheduledUpdateReminders: Bool { true }
}
#endif
