// Cosa succede allo schermo quando ti allontani e gli agenti lavorano.
//
// Su un OLED il nero sono pixel spenti: si può mostrare lo stato quasi senza consumare.
// Sugli altri schermi la retroilluminazione resta accesa anche sul nero, quindi conviene
// spegnere il display e tenere sveglio il Mac finché gli agenti non hanno finito.

import Cocoa
import IOKit

enum AwayMode: String, CaseIterable {
    case automatic, black, off

    private static let key = "quandoTiAllontani"
    static var current: AwayMode {
        get { UserDefaults.standard.string(forKey: key).flatMap(AwayMode.init) ?? .automatic }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }

    /// Lo schermo del Mac è OLED? Lo dichiara l'hardware; altrimenti basta la mela luminosa,
    /// che c'è solo sui MacBook Pro con quello schermo.
    static let hasOLED: Bool = {
        let product = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        if product != IO_OBJECT_NULL {
            defer { IOObjectRelease(product) }
            if let d = IORegistryEntryCreateCFProperty(product, "oled-display" as CFString, nil, 0)?.takeRetainedValue() as? Data,
               d.contains(where: { $0 != 0 }) { return true }
        }
        return Logo() != nil
    }()

    /// L'OLED conta solo se è acceso: a coperchio chiuso, con un monitor, resta solo il monitor.
    static var isOLEDInUse: Bool { hasOLED && NSScreen.screens.contains(where: isBuiltin) }

    /// Vero se bisogna spegnere il display invece di mostrare il nero.
    func turnsDisplayOff(oled: Bool = AwayMode.isOLEDInUse) -> Bool { self == .off || (self == .automatic && !oled) }

    var title: String {
        switch self {
        case .automatic: return Self.automatic.turnsDisplayOff() ? tr("Automatico: qui spegne il display", "Automatic: turns the display off here")
                                                                 : tr("Automatico: qui schermata nera", "Automatic: black screen here")
        case .black: return tr("Schermata nera con lo stato", "Black screen with the status")
        case .off: return tr("Spegni il display", "Turn the display off")
        }
    }
}

/// Tiene sveglio il Mac a display spento, solo finché serve.
final class AwayHold {
    static let grace: TimeInterval = 60        // tra un passo e l'altro un agente può sembrare fermo
    static let minBattery = 20

    var now: () -> Date = Date.init
    var power: () -> (percent: Int, plugged: Bool)? = Lid.power
    private var token: NSObjectProtocol?
    private var lastActive = Date.distantPast
    var isHolding: Bool { token != nil }

    func start() {
        guard token == nil else { return }
        lastActive = now()
        // Niente stop per inattività e niente App Nap; il display invece può spegnersi.
        token = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: tr("Screen Pill: agenti al lavoro", "Screen Pill: agents working"))
        update(nil)
    }

    /// Nuovo stato degli agenti (nil: invariato). Quando hanno finito, il Mac torna a dormire da solo.
    func update(_ agents: [Agent]?) {
        guard isHolding else { return }
        let t = now()
        if let agents, agents.contains(where: { $0.needsMacAwake || ($0.isWaiting && t.timeIntervalSince($0.waitingSince) < LidMode.waitingLimit) }) { lastActive = t }
        if let p = power(), !p.plugged, p.percent < Self.minBattery {
            stop(tr("batteria al \(p.percent)%", "battery at \(p.percent)%"))
        } else if t.timeIntervalSince(lastActive) >= Self.grace {
            stop(tr("agenti finiti", "agents finished"))
        }
    }

    func stop(_ why: String) {
        guard let t = token else { return }
        token = nil
        ProcessInfo.processInfo.endActivity(t)
        log(tr("display spento: \(why), il Mac può andare in stop", "display off: \(why), the Mac can go to sleep"))
    }
}
