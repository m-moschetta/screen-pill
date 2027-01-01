// Coperchio chiuso con gli agenti al lavoro: il Mac resta sveglio, la mela sul coperchio
// pulsa finché lavorano e, quando hanno finito, il Mac va in stop da solo.
//
// Non serve la password, ma sono comandi di macOS senza documentazione ufficiale:
//   - coperchio: kPMSetClamshellSleepState di IOPMrootDomain (dice se chiuderlo manda in stop);
//   - mela: BrightnessSystemClient di CoreBrightness, solo sui MacBook Pro con la mela luminosa.
// Come funzionano l'ha documentato LogoLight di Ark0N (licenza MIT):
// https://github.com/Ark0N/LogoLight/blob/main/docs/corebrightnessd.md

import Cocoa
import IOKit
import IOKit.ps
import IOKit.pwr_mgt

// MARK: - Coperchio

enum Lid {
    static let guardArgument = "--lid-guard"
    /// Impostazione che resta vera finché lo stop alla chiusura è spento per causa nostra.
    static let owedKey = "coperchioDaRipristinare"

    private static func root<T>(_ body: (io_service_t) -> T?) -> T? {
        let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard s != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(s) }
        return body(s)
    }

    /// nil sui Mac senza coperchio.
    static func isClosed() -> Bool? {
        root { IORegistryEntryCreateCFProperty($0, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool }
    }

    /// Spegne o riaccende lo stop alla chiusura del coperchio. Riaccenderlo a coperchio
    /// chiuso manda subito il Mac in stop. Il sistema lo ricorda anche se l'app muore.
    @discardableResult
    static func setSleepDisabled(_ disabled: Bool) -> Bool {
        root { s -> Bool? in
            var c: io_connect_t = 0
            guard IOServiceOpen(s, mach_task_self_, 0, &c) == KERN_SUCCESS else { return nil }
            defer { IOServiceClose(c) }
            var v: UInt64 = disabled ? 1 : 0
            return IOConnectCallScalarMethod(c, UInt32(kPMSetClamshellSleepState), &v, 1, nil, nil) == KERN_SUCCESS
        } ?? false
    }

    /// Con un monitor esterno è già macOS a tenere sveglio il Mac chiuso, con lo stesso comando.
    static func hasExternalDisplay() -> Bool {
        var n: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        guard CGGetOnlineDisplayList(16, &ids, &n) == .success else { return false }
        return ids.prefix(Int(n)).contains { CGDisplayIsBuiltin($0) == 0 }
    }

    /// Batteria in percentuale e alimentatore; nil senza batteria.
    static func power() -> (percent: Int, plugged: Bool)? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for s in list {
            guard let d = IOPSGetPowerSourceDescription(info, s)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let now = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            return (now * 100 / max, d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
        }
        return nil
    }

    /// Watt che escono dalla batteria adesso; nil in carica o se non si sa.
    static func watts() -> Double? {
        let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard s != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(s) }
        func n(_ k: String) -> Int64? { (IORegistryEntryCreateCFProperty(s, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber)?.int64Value }
        guard let a = n("InstantAmperage"), let v = n("Voltage"), a < 0 else { return nil }
        return Double(-a) * Double(v) / 1_000_000
    }

    /// Blocca lo schermo: serve la password o Touch ID.
    static func lockScreen() -> Bool {
        typealias F = @convention(c) () -> Int32
        guard let h = dlopen("/System/Library/PrivateFrameworks/login.framework/login", RTLD_NOW),
              let f = dlsym(h, "SACLockScreenImmediate") else { return false }
        return unsafeBitCast(f, to: F.self)() == 0
    }
    static func isLocked() -> Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true
    }

    /// Processo di guardia: aspetta che l'app finisca, comunque finisca, e rimette tutto a posto.
    static func runGuard(for pid: pid_t) -> Never {
        func finish() -> Never {
            // Con l'app sparisce anche il nero che copriva lo schermo: prima si blocca.
            if isClosed() == true && !hasExternalDisplay() { _ = lockScreen() }
            Logo()?.restore(lidClosed: isClosed() == true)
            if !hasExternalDisplay() { setSleepDisabled(false) }
            exit(0)
        }
        signal(SIGTERM, SIG_IGN); signal(SIGINT, SIG_IGN); signal(SIGHUP, SIG_IGN)
        let src = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        src.setEventHandler { finish() }
        src.resume()
        if kill(pid, 0) != 0 && errno == ESRCH { finish() }
        dispatchMain()
    }
}

// MARK: - Mela

/// Quello che la modalità usa della mela (nelle prove ce n'è una finta).
protocol LogoControl: AnyObject {
    var isEnabled: Bool { get }
    var systemSawLidClosed: Bool { get }
    var level: Double { get }
    var isStuck: Bool { get }
    func unstick()
    func lightWithLidClosed()
    func fade(lit: Bool, over seconds: Double)
    func dim(over seconds: Double)
    func restore(lidClosed: Bool)
}

/// La mela luminosa. macOS la spegne a coperchio chiuso: le si dice che è aperto, e subito
/// dopo si ridice alla tastiera e agli schermi che è chiuso, così si accende solo lei.
final class Logo: LogoControl {
    private typealias Get = @convention(c) (AnyObject, Selector, NSString) -> Unmanaged<AnyObject>?
    private typealias Set = @convention(c) (AnyObject, Selector, AnyObject, NSString) -> Bool
    private typealias SetOne = @convention(c) (AnyObject, Selector, AnyObject, NSString, UInt64) -> Bool
    private let client: NSObject
    private let getSel = NSSelectorFromString("copyPropertyForKey:")
    private let setSel = NSSelectorFromString("setProperty:forKey:")
    private let keyboardSel = NSSelectorFromString("setProperty:withKey:keyboardID:")
    private let displaySel = NSSelectorFromString("setProperty:withKey:andDisplay:")
    private var keyboards: [UInt64] = []

    init?() {
        guard dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY) != nil,
              let type = NSClassFromString("BrightnessSystemClient") as? NSObject.Type,
              type.instancesRespond(to: getSel), type.instancesRespond(to: setSel) else { return nil }
        client = type.init()
        guard get("LEPWMState") != nil else { return nil }      // Mac senza mela luminosa
        let ids = NSSelectorFromString("copyKeyboardBacklightIDs")
        if let k = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type, k.instancesRespond(to: ids) {
            keyboards = (k.init().perform(ids)?.takeRetainedValue() as? [NSNumber])?.map(\.uint64Value) ?? []
        }
    }

    private func get(_ key: String) -> Any? {
        unsafeBitCast(client.method(for: getSel), to: Get.self)(client, getSel, key as NSString)?.takeRetainedValue()
    }
    private func set(_ key: String, _ v: NSNumber) {
        _ = unsafeBitCast(client.method(for: setSel), to: Set.self)(client, setSel, v, key as NSString)
    }
    private func set(_ key: String, _ v: NSNumber, only sel: Selector, _ ids: [UInt64]) {
        guard client.responds(to: sel) else { return }
        let f = unsafeBitCast(client.method(for: sel), to: SetOne.self)
        for id in ids { _ = f(client, sel, v, key as NSString, id) }
    }

    /// Falso se l'hai spenta tu: in quel caso non la tocchiamo.
    var isEnabled: Bool { (get("LEBacklightMode") as? NSNumber)?.intValue != 0 }
    /// Vero quando macOS ha finito di spegnere tutto per il coperchio chiuso.
    var systemSawLidClosed: Bool { (get("CBClamshellState") as? NSNumber)?.intValue == 1 }
    /// Il LED vero. macOS può credere la mela accesa mentre il LED è spento: è successo
    /// dopo uno stop interrotto riaprendo il coperchio. nil se non si può sapere.
    private var ledIsOn: Bool? {
        let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceNameMatching("bklb-backlight"))
        guard s != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(s) }
        return (IORegistryEntryCreateCFProperty(s, "enabled" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber)?.boolValue
    }
    private var declaredLevel: Double { ((get("LEPWMState") as? [String: Any])?["Factor"] as? NSNumber)?.doubleValue ?? 0 }
    /// Quanto è accesa davvero, da 0 a 1.
    var level: Double { ledIsOn == false ? 0 : declaredLevel }
    /// Dovrebbe essere accesa ma il LED è spento.
    var isStuck: Bool { isEnabled && declaredLevel > 0.5 && ledIsOn == false }
    /// Un giro spento-acceso rimette in moto il LED (e la luce della tastiera, che si blocca insieme).
    func unstick() {
        set("LEPWMFactorFadeDuration", 0)
        set("DisplayLogicalState", 1)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.set("DisplayLogicalState", 2) }
    }

    /// Funziona solo con lo schermo acceso dietro il coperchio: quando va a riposo macOS
    /// spegne anche la mela, e a coperchio chiuso non c'è modo di risvegliarlo.
    func lightWithLidClosed() {
        set("ClamshellUpdate", 0)
        set("ClamshellUpdate", 1, only: keyboardSel, keyboards)
        let displays = ((get("CBDisplayList") as? [String: Any])?["CBDisplayDeviceIDs"] as? [NSNumber])?.map(\.uint64Value) ?? []
        set("ClamshellUpdate", 1, only: displaySel, displays)
    }

    /// Una sfumatura così lenta da tenere la mela ferma dov'è.
    private static let still = NSNumber(value: 1e9)
    private static let glow = 0.1
    private var isHeld = false
    private var fadeID = 0

    /// Scende fino a un filo di luce e resta lì. Dal buio completo macOS la fa risalire solo dopo
    /// aver visto lo schermo interno acceso, o dopo un secondo: con un monitor lo schermo interno
    /// è spento, e i lampi non partirebbero mai.
    func dim(over seconds: Double) {
        guard !isHeld else { return }
        fadeID += 1
        let id = fadeID, d = max(seconds, 0.3), end = Date().addingTimeInterval(d + 0.5)
        set("LEPWMFactorFadeDuration", NSNumber(value: d))
        set("DisplayLogicalState", 1)
        func watch() {
            guard id == fadeID else { return }
            if declaredLevel <= Self.glow {
                set("LEPWMFactorFadeDuration", Self.still)
                set("DisplayLogicalState", 2)
                isHeld = true
            } else if Date() < end {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.01, execute: watch)
            }
        }
        watch()
    }

    /// Da ferma lo stato è già "accesa", e riscriverlo non farebbe niente: prima lo si cambia.
    private func release() {
        fadeID += 1
        guard isHeld else { return }
        set("LEPWMFactorFadeDuration", Self.still)
        set("DisplayLogicalState", 1)
        isHeld = false
    }

    /// Sfuma verso acceso o spento in `seconds`.
    func fade(lit: Bool, over seconds: Double) {
        if lit { release() } else { fadeID += 1; isHeld = false }
        set("LEPWMFactorFadeDuration", NSNumber(value: seconds))
        set("DisplayLogicalState", lit ? 2 : 1)
    }

    /// Ridà la mela a macOS.
    func restore(lidClosed: Bool) {
        // Se l'app è morta la guardia non sa se era ferma: il giro lento non si vede comunque.
        isHeld = true
        release()
        set("LEPWMFactorFadeDuration", 0)
        set("DisplayLogicalState", 2)
        if lidClosed { set("ClamshellUpdate", 1) }
    }
}

/// Come lampeggia la mela quando un agente aspetta te. Lo sceglie l'utente dal menu.
enum BlinkPattern: String, CaseIterable {
    case double, fast, triple

    struct Step { var lit: Bool; var seconds: Double; var fade: Double }

    /// Il respiro lento di quando lavorano.
    static let breathing = [Step(lit: true, seconds: 3, fade: 2.8), Step(lit: false, seconds: 3, fade: 2.8)]

    var steps: [Step] {
        func flashes(_ n: Int, pause: Double) -> [Step] {
            (1...n).flatMap { [Step(lit: true, seconds: 0.22, fade: 0.05), Step(lit: false, seconds: $0 == n ? pause : 0.22, fade: 0.05)] }
        }
        switch self {
        case .double: return flashes(2, pause: 2)
        case .fast: return [Step(lit: true, seconds: 0.5, fade: 0.1), Step(lit: false, seconds: 0.5, fade: 0.1)]
        case .triple: return flashes(3, pause: 4)
        }
    }
    var title: String {
        switch self {
        case .double: return tr("Due lampi e pausa", "Two flashes, then a pause")
        case .fast: return tr("Lampeggio veloce continuo", "Continuous fast blinking")
        case .triple: return tr("Tre lampi e pausa lunga", "Three flashes, then a long pause")
        }
    }

    private static let key = "lampeggioAttesa"
    static var current: BlinkPattern {
        get { UserDefaults.standard.string(forKey: key).flatMap(BlinkPattern.init(rawValue:)) ?? .double }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }
}

// MARK: - Modalità

/// Il nero dietro il coperchio. Lo schermo deve restare acceso, o macOS spegne anche la mela,
/// ma su un OLED il nero non consuma e non segna il pannello. La schermata di blocco starebbe
/// davanti a qualsiasi finestra: per questo il blocco scatta quando riapri.
enum LidCover {
    private static var windows: [NSWindow] = []

    static func show() {
        guard windows.isEmpty else { return }
        for screen in NSScreen.screens {
            let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
            w.backgroundColor = .black
            w.isOpaque = true
            w.hasShadow = false
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            w.isReleasedWhenClosed = false
            w.setFrame(screen.frame, display: true)
            w.orderFrontRegardless()
            windows.append(w)
        }
    }
    static func hide() {
        windows.forEach { $0.orderOut(nil) }
        windows = []
    }
}

/// Quello che la modalità chiede al sistema. È separato perché la logica si possa provare
/// senza chiudere davvero il coperchio.
struct LidSystem {
    var isClosed: () -> Bool = { Lid.isClosed() == true }
    var setSleepDisabled: (Bool) -> Void = { Lid.setSleepDisabled($0) }
    var hasExternalDisplay: () -> Bool = Lid.hasExternalDisplay
    var power: () -> (percent: Int, plugged: Bool)? = Lid.power
    var thermal: () -> ProcessInfo.ThermalState = { ProcessInfo.processInfo.thermalState }
    var lockScreen: () -> Bool = Lid.lockScreen
    var displaySleep: () -> Void = { displaySleepNow() }
    var isDisplayAsleep: () -> Bool = { CGDisplayIsAsleep(CGMainDisplayID()) != 0 }
    var watts: () -> Double? = Lid.watts
    var isLocked: () -> Bool = Lid.isLocked
    var cover: (Bool) -> Void = { $0 ? LidCover.show() : LidCover.hide() }
    var logo: LogoControl? = Logo()
    var now: () -> Date = Date.init
    var startGuard: () -> Void = {
        guard let exe = Bundle.main.executableURL else { return }
        let p = Process()
        p.executableURL = exe
        p.arguments = [Lid.guardArgument, "\(ProcessInfo.processInfo.processIdentifier)"]
        p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { log(tr("coperchio: guardia non avviata: \(error.localizedDescription)", "lid: guard not started: \(error.localizedDescription)")) }
    }
}

final class LidMode {
    static let grace: TimeInterval = 60              // tra un passo e l'altro un agente può sembrare fermo
    static let waitingLimit: TimeInterval = 10 * 60  // quanto resta sveglio solo per chi aspetta te
    static let maxClosed: TimeInterval = 8 * 3600
    static let minBattery = 20

    private static let key = "continuaACoperchioChiuso"
    static var isSupported: Bool { Lid.isClosed() != nil }
    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    var onLidClosed: (() -> Void)?
    var enabled: () -> Bool = { LidMode.isEnabled }

    private let sys: LidSystem
    private(set) var isHolding = false
    /// Coperchio chiuso e agenti al lavoro, senza monitor esterni.
    private(set) var isWorkingClosed = false
    /// Coperchio chiuso con un monitor esterno acceso e agenti al lavoro. Qui la modalità fa solo
    /// pulsare la mela: niente blocco, niente nero, e lo stop resta a macOS.
    private(set) var isPulsingAtDesk = false
    private var pulses: Bool { isWorkingClosed || isPulsingAtDesk }
    private var isClosed = false
    /// Finito o fermato a coperchio chiuso: non si riparte finché non lo riapri.
    private var stopped = false
    private var owesSleep = false
    private var guardStarted = false
    private var busy = 0
    private var waiting = 0          // aspettano te: decide il lampeggio
    private var waitingRecent = 0    // solo da poco: decide se restare svegli
    private var lastActive = Date.distantPast
    private var closedIdle = false   // coperchio chiuso quando nessuno era attivo
    private var isDark = false       // da chiuso, mela spenta perché nessuno è attivo
    /// C'è qualcosa da segnalare con la mela? Il minuto di attesa prima dello stop non conta.
    private var hasSignal: Bool { busy + waiting > 0 }
    private var closedAt = Date.distantPast
    private var closedBattery: Int?
    private var hotSince: Date?
    private var assertions: [IOPMAssertionID] = []
    private var displayAssertion: IOPMAssertionID = 0
    private var activity: NSObjectProtocol?
    private var keepTimer: Timer?
    private var pulseTimer: Timer?
    private var playing: BlinkPattern?       // nil: respiro lento
    private var playID = 0
    private var wattSamples: [Double] = []
    private var port: IONotificationPortRef?
    private var notifier: io_object_t = 0

    init(system: LidSystem = LidSystem()) { sys = system }

    // MARK: avvio e fine

    func start() {
        // Se l'altra volta è finita male (app e guardia insieme), rimette lo stop alla chiusura.
        if UserDefaults.standard.bool(forKey: Lid.owedKey) {
            // Con un monitor collegato ci pensa macOS: si rimette quando lo stacchi.
            if sys.hasExternalDisplay() { owesSleep = true } else { giveBackLidSleep() }
            sys.logo?.restore(lidClosed: sys.isClosed())
        }
        isClosed = sys.isClosed()
        if isClosed && !sys.hasExternalDisplay() { stopped = true }      // già chiuso: non lo si risveglia
        observeLid()
        if let src = IOPSNotificationCreateRunLoopSource({ ctx in
            Unmanaged<LidMode>.fromOpaque(ctx!).takeUnretainedValue().evaluate()
        }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        }
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.checkLogo()
            guard self.isHolding else { return }
            self.takeAssertions()      // macOS riaccende lo stop alla chiusura dopo ogni risveglio
            self.evaluate()
        }
        ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.isWorkingClosed, self.pulseTimer != nil else { return }
            log(tr("mela: macOS ha spento lo schermo e quindi anche lei", "logo: macOS turned the display off, and the logo with it"))
        }
        // Con il monitor la mela si spegne e si riaccende insieme a lui.
        for n in [NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification] {
            ws.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.isClosed else { return }
                self.evaluate()
            }
        }
    }

    func shutdown() {
        isPulsingAtDesk = false
        stopPulse()      // anche se stava provando un lampeggio
        if isHolding || owesSleep { release(tr("l'app si chiude", "the app is quitting")) }
    }

    private func observeLid() {
        guard let p = IONotificationPortCreate(kIOMainPortDefault) else { return }
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != IO_OBJECT_NULL else { return }
        defer { IOObjectRelease(root) }
        IONotificationPortSetDispatchQueue(p, .main)
        IOServiceAddInterestNotification(p, root, kIOGeneralInterest, { ctx, _, type, _ in
            guard type == 0xE003_4100, let ctx else { return }      // kIOPMMessageClamshellStateChange
            Unmanaged<LidMode>.fromOpaque(ctx).takeUnretainedValue().evaluate()
        }, Unmanaged.passUnretained(self).toOpaque(), &notifier)
        port = p
    }

    // MARK: decisioni

    func update(_ agents: [Agent]) {
        func waits(under limit: TimeInterval) -> Int {
            agents.filter { $0.isWaiting && sys.now().timeIntervalSince($0.waitingSince) < limit }.count
        }
        busy = agents.filter { $0.needsMacAwake }.count
        waitingRecent = waits(under: Self.waitingLimit)
        waiting = waits(under: Self.maxClosed)
        if closedIdle {      // chiuso senza agenti attivi: la lettura nuova lo conferma, inutile aspettare
            closedIdle = false
            if busy + waitingRecent == 0 { lastActive = .distantPast }
        }
        evaluate()
    }

    /// Perché non si può tenere sveglio il Mac, o nil se va bene.
    private func problem() -> String? {
        if let p = sys.power(), !p.plugged, p.percent < Self.minBattery {
            return tr("batteria al \(p.percent)%", "battery at \(p.percent)%")
        }
        let t = sys.thermal()
        if t.rawValue >= ProcessInfo.ThermalState.serious.rawValue { if hotSince == nil { hotSince = sys.now() } } else { hotSince = nil }
        if t == .critical || hotSince.map({ sys.now().timeIntervalSince($0) > 120 }) == true {
            return tr("il Mac scalda troppo", "the Mac is too hot")
        }
        if isWorkingClosed && sys.now().timeIntervalSince(closedAt) > Self.maxClosed {
            return tr("chiuso da più di \(Int(Self.maxClosed / 3600)) ore", "closed for more than \(Int(Self.maxClosed / 3600)) hours")
        }
        return nil
    }

    func evaluate() {
        let now = sys.now()
        let external = sys.hasExternalDisplay()
        let closed = sys.isClosed()
        if closed != isClosed {
            isClosed = closed
            if !closed { stopped = false }
        }
        if busy + waitingRecent > 0 { lastActive = now }

        let trouble = problem()
        // Con un monitor esterno è già macOS a non andare in stop alla chiusura: non lo si tocca.
        let wants = enabled() && !stopped && !external && now.timeIntervalSince(lastActive) < Self.grace
        if wants && trouble == nil { hold() }
        else if isHolding {
            release(trouble ?? (external ? tr("c'è un monitor esterno", "there is an external display") : enabled() ? tr("agenti finiti", "agents finished") : tr("modalità spenta", "mode turned off")))
        }
        // Monitor esterno staccato: solo ora si può rimettere lo stop alla chiusura.
        if !isHolding && owesSleep && !external { giveBackLidSleep() }

        // Chiuso senza niente da fare: il Mac sta andando in stop, non lo si risveglia.
        if closed && !external && !isHolding { stopped = true }

        let desk = enabled() && closed && external && trouble == nil && busy + waitingRecent > 0
            && sys.logo?.isEnabled == true && !sys.isDisplayAsleep()
        if isPulsingAtDesk && !desk {
            isPulsingAtDesk = false
            stopPulse()
            log(tr("mela: fine del segnale con il monitor", "logo: signal with the monitor ended"))
        }
        let working = isHolding && closed && !external
        if working != isWorkingClosed {
            isWorkingClosed = working
            if working { lidClosedWhileWorking() } else { lidReopened() }
        }
        if desk && !isPulsingAtDesk {
            isPulsingAtDesk = true
            closedAt = now
            // Se l'app muore, la guardia ridà la mela a macOS.
            if !guardStarted { sys.startGuard(); guardStarted = true }
            log(tr("mela: coperchio chiuso con un monitor, segnala gli agenti", "logo: lid closed with a monitor, showing the agents"))
            startPulse()
        }
        if isPulsingAtDesk { updatePulse() }
        if isWorkingClosed {
            updatePulse()
            if let w = sys.watts() { wattSamples.append(w) }
        }
    }

    /// Una riga per il menu.
    var statusText: String {
        if !Self.isEnabled { return tr("La mela pulsa, poi il Mac va in stop", "The logo pulses, then the Mac sleeps") }
        if sys.hasExternalDisplay() { return hasLogo ? tr("Con un monitor la mela pulsa, lo stop lo decide macOS", "With a monitor the logo pulses, macOS handles sleep")
                                                      : tr("Con un monitor esterno decide macOS", "macOS decides with an external display") }
        if let p = problem() { return tr("In pausa: \(p)", "Paused: \(p)") }
        return isHolding ? tr("Attiva: puoi chiudere il coperchio", "On: you can close the lid")
                         : tr("In attesa di un agente al lavoro", "Waiting for an agent to work")
    }

    // MARK: tenere sveglio

    private func hold() {
        if !isHolding {
            isHolding = true
            owesSleep = true
            UserDefaults.standard.set(true, forKey: Lid.owedKey)
            if !guardStarted { sys.startGuard(); guardStarted = true }
            // Niente App Nap: i timer devono restare puntuali anche a coperchio chiuso.
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Screen Pill")
            takeAssertions()
            // macOS può riscrivere l'impostazione per conto suo: la si ripete.
            let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.evaluate() }
            t.tolerance = 0.5
            RunLoop.main.add(t, forMode: .common)
            keepTimer = t
            let mela = sys.logo.map { $0.isEnabled ? tr("si accende", "will light up") : tr("spenta da te", "turned off by you") } ?? tr("non comandabile su questo Mac", "not controllable on this Mac")
            log(tr("coperchio: puoi chiuderlo, gli agenti continuano (mela: \(mela))", "lid: you can close it, agents keep going (logo: \(mela))"))
        }
        sys.setSleepDisabled(true)
    }

    private func takeAssertions() {
        let old = assertions
        assertions = [kIOPMAssertionTypePreventSystemSleep, kIOPMAssertionTypePreventUserIdleSystemSleep].compactMap {
            var id: IOPMAssertionID = 0
            let r = IOPMAssertionCreateWithName($0 as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                tr("Screen Pill: agenti al lavoro", "Screen Pill: agents working") as CFString, &id)
            return r == kIOReturnSuccess ? id : nil
        }
        old.forEach { IOPMAssertionRelease($0) }
    }

    private func release(_ why: String) {
        let sleeps = isWorkingClosed && !sys.hasExternalDisplay()
        log(tr("coperchio: \(why), ", "lid: \(why), ") + (sleeps ? tr("vado in stop", "going to sleep") : tr("si torna al comportamento normale", "back to normal")))
        isHolding = false
        keepTimer?.invalidate(); keepTimer = nil
        stopPulse()
        if sleeps { stopped = true; logSummary(); isWorkingClosed = false; lockAndUncover() }
        assertions.forEach { IOPMAssertionRelease($0) }
        assertions = []
        if let a = activity { ProcessInfo.processInfo.endActivity(a); activity = nil }
        if !sys.hasExternalDisplay() { giveBackLidSleep() }
    }

    private func giveBackLidSleep() {
        sys.setSleepDisabled(false)      // a coperchio chiuso il Mac va in stop qui
        owesSleep = false
        UserDefaults.standard.set(false, forKey: Lid.owedKey)
    }

    // MARK: coperchio chiuso e riaperto

    private func lidClosedWhileWorking() {
        closedAt = sys.now()
        closedBattery = sys.power()?.percent
        log(tr("coperchio chiuso con \(busy) agenti al lavoro", "lid closed with \(busy) agents working") + (closedBattery.map { ", \(tr("batteria", "battery")) \($0)%" } ?? ""))
        wattSamples = []
        closedIdle = busy + waitingRecent == 0
        isDark = false
        onLidClosed?()
        let lit = sys.logo?.isEnabled == true && !sys.isDisplayAsleep()
        if lit {
            IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                        tr("Screen Pill: mela accesa", "Screen Pill: logo lit") as CFString, &displayAssertion)
        }
        if lit { sys.cover(true); startPulse(); return }
        // Senza mela da tenere accesa, lo schermo dietro il coperchio consuma e basta.
        lockAndUncover()
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self, self.isWorkingClosed else { return }
            self.sys.displaySleep()
        }
    }

    /// Blocca il Mac e toglie il nero solo quando la schermata di blocco è davvero comparsa.
    private func lockAndUncover() {
        if !sys.lockScreen() {
            // Resta la strada di macOS: a schermo spento chiede la password, se è impostata.
            log(tr("coperchio: schermo non bloccato, lo spengo", "lid: screen not locked, turning it off"))
            sys.displaySleep()
        }
        func uncover(_ tries: Int) {
            guard !isWorkingClosed else { return }      // richiuso nel frattempo: il nero serve ancora
            if sys.isLocked() || tries == 0 { sys.cover(false); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { uncover(tries - 1) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { uncover(30) }
    }

    private func lidReopened() {
        lockAndUncover()
        stopPulse()
        logSummary()
        checkLogo()
        // Il Mac era sveglio: lo schermo va riacceso.
        var id: IOPMAssertionID = 0
        IOPMAssertionDeclareUserActivity("Screen Pill" as CFString, kIOPMUserActiveLocal, &id)
        if id != 0 { IOPMAssertionRelease(id) }
    }

    private func logSummary() {
        let min = Int(sys.now().timeIntervalSince(closedAt) / 60)
        var s = tr("coperchio: \(min) min da chiuso", "lid: \(min) min closed")
        if let a = closedBattery, let b = sys.power()?.percent { s += ", \(tr("batteria", "battery")) \(a)% → \(b)%" }
        if !wattSamples.isEmpty { s += String(format: tr(", in media %.1f W", ", %.1f W on average"), wattSamples.reduce(0, +) / Double(wattSamples.count)) }
        log(s)
    }

    // MARK: mela

    private func startPulse() {
        guard let logo = sys.logo, logo.isEnabled else { return }
        func whenReady(_ tries: Int) {
            guard pulses else { return }
            // Se si scrive prima che macOS abbia gestito la chiusura, poi la rispegne lui.
            if !logo.systemSawLidClosed && tries < 20 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { whenReady(tries + 1) }
                return
            }
            relight()
        }
        whenReady(0)
    }

    private func relight(_ tries: Int = 0) {
        guard pulses, let logo = sys.logo, logo.isEnabled else { return }
        guard hasSignal else { isDark = true; return }
        isDark = false
        logo.lightWithLidClosed()
        isLogoOurs = true
        if isPulsingAtDesk { playID += 1; pulseTimer?.invalidate() }      // un ritmo già partito la rispegnerebbe
        if isPulsingAtDesk { playWhenLit(Date().addingTimeInterval(2.5)) } else { playWhatFits() }
        // Nel registro, se il LED si accende davvero: subito e dopo un paio di minuti.
        for start in [0.0, 120.0] {
            var top = 0.0
            for i in 1...16 { DispatchQueue.main.asyncAfter(deadline: .now() + start + Double(i) * 0.5) { top = max(top, logo.level) } }
            DispatchQueue.main.asyncAfter(deadline: .now() + start + 8.3) { [weak self] in
                guard let self, self.pulses else { return }
                // Collegando o cambiando schermi macOS può rispegnerla: si riprova.
                if self.isPulsingAtDesk && start == 0 && top < 0.5 && tries < 3 { self.relight(tries + 1); return }
                let sec = Int(self.sys.now().timeIntervalSince(self.closedAt))
                log(tr("mela: livello massimo \(String(format: "%.2f", top)) dopo \(sec) s", "logo: top level \(String(format: "%.2f", top)) after \(sec) s"))
            }
        }
    }

    /// Con il monitor la prima accensione può tardare un secondo: partendo prima la si annullerebbe.
    private func playWhenLit(_ end: Date) {
        guard isPulsingAtDesk, let logo = sys.logo else { return }
        if logo.level > 0.5 || Date() > end { playWhatFits(); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.playWhenLit(end) }
    }

    /// A coperchio aperto, dopo un risveglio: se la mela è rimasta spenta la riaccende.
    private func checkLogo() {
        for wait in [3.0, 35.0] {      // uno stop già chiesto può arrivare fino a 30 secondi dopo
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                guard let self, !self.pulses, !self.sys.isClosed(), !self.sys.isDisplayAsleep(),
                      let logo = self.sys.logo, logo.isStuck else { return }
                log(tr("mela: rimasta spenta dopo il risveglio, la riaccendo", "logo: stayed off after waking, turning it back on"))
                logo.unstick()
            }
        }
    }

    /// Accesa da noi a coperchio chiuso: va ridata a macOS anche se nessun ritmo è ancora partito.
    private var isLogoOurs = false
    private var wanted: BlinkPattern? { waiting > 0 ? BlinkPattern.current : nil }

    private func updatePulse() {
        guard hasSignal else {
            guard pulseTimer != nil else { return }
            // Resta riaccendibile: se un agente riparte prima dello stop, si ricomincia.
            playID += 1
            pulseTimer?.invalidate(); pulseTimer = nil
            sys.logo?.fade(lit: false, over: 0.6)
            isDark = true
            log(tr("mela: nessun agente attivo, si spegne", "logo: no active agents, turning it off"))
            return
        }
        if isDark { isDark = false; startPulse() }
        else if pulseTimer != nil, wanted != playing { playWhatFits() }
    }

    /// Respiro lento mentre lavorano, il lampeggio scelto se un agente aspetta te.
    private func playWhatFits() {
        playing = wanted
        if let p = playing {
            log(tr("mela: \(waiting) in attesa di te, lampeggio (\(p.title))", "logo: \(waiting) waiting for you, blinking (\(p.title))"))
        }
        play(playing?.steps ?? BlinkPattern.breathing)
    }

    /// Ripete i passi finché non parte un altro ritmo o `stopPulse`.
    private func play(_ steps: [BlinkPattern.Step]) {
        playID += 1
        let id = playID
        func run(_ i: Int) {
            guard id == playID else { return }
            let s = steps[i % steps.count]
            if !s.lit && isPulsingAtDesk { sys.logo?.dim(over: s.fade) } else { sys.logo?.fade(lit: s.lit, over: s.fade) }
            pulseTimer?.invalidate()
            let t = Timer(timeInterval: s.seconds, repeats: false) { _ in run(i + 1) }
            RunLoop.main.add(t, forMode: .common)
            pulseTimer = t
        }
        run(0)
    }

    var hasLogo: Bool { sys.logo != nil }

    /// Fa vedere un lampeggio per qualche secondo, a coperchio aperto.
    func preview(_ p: BlinkPattern) {
        guard !pulses, let logo = sys.logo, logo.isEnabled else { return }
        let cycle = p.steps.reduce(0) { $0 + $1.seconds }
        let times = Int((6 / cycle).rounded(.up))
        play([.init(lit: false, seconds: 0.8, fade: 0.2)] + (0..<times).flatMap { _ in p.steps })
        let id = playID
        let total = 0.8 + Double(times) * cycle
        DispatchQueue.main.asyncAfter(deadline: .now() + total - 0.05) { [weak self] in
            guard let self, self.playID == id, !self.pulses else { return }
            self.stopPulse()
        }
    }

    private func stopPulse() {
        if displayAssertion != 0 { IOPMAssertionRelease(displayAssertion); displayAssertion = 0 }
        guard pulseTimer != nil || isLogoOurs else { return }
        isLogoOurs = false
        playID += 1
        pulseTimer?.invalidate(); pulseTimer = nil
        sys.logo?.restore(lidClosed: sys.isClosed())
    }
}
