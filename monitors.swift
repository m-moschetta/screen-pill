// Monitor esterni mentre c'è la schermata nera.
//
// Un monitor non OLED resta illuminato anche quando è tutto nero. Se risponde ai comandi
// standard (DDC/CI) gli si porta la luminosità a zero e, quando torni, si rimette com'era.
// Non lo si spegne: molti monitor danno anche corrente e USB al Mac.

import Cocoa
import IOKit

func displayID(_ s: NSScreen) -> CGDirectDisplayID {
    s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
}
func isBuiltin(_ s: NSScreen) -> Bool { CGDisplayIsBuiltin(displayID(s)) != 0 }

/// Un monitor di cui si può leggere e scrivere la luminosità.
protocol DimmableMonitor {
    var id: String { get }
    func brightness() -> Int?
    func setBrightness(_ v: Int) -> Bool
}

/// Comandi DDC/CI sui Mac con Apple Silicon. Sugli Intel non trova niente e non fa niente.
final class DDCMonitor: DimmableMonitor {
    private typealias Create = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    private typealias Transfer = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn
    private static let api: (create: Create, read: Transfer, write: Transfer)? = {
        guard let h = dlopen(nil, RTLD_NOW), let c = dlsym(h, "IOAVServiceCreateWithService"),
              let r = dlsym(h, "IOAVServiceReadI2C"), let w = dlsym(h, "IOAVServiceWriteI2C") else { return nil }
        return (unsafeBitCast(c, to: Create.self), unsafeBitCast(r, to: Transfer.self), unsafeBitCast(w, to: Transfer.self))
    }()
    private static let brightnessCode: UInt8 = 0x10

    let id: String
    private let service: CFTypeRef
    private init(id: String, service: CFTypeRef) { self.id = id; self.service = service }

    static func connected() -> [DimmableMonitor] {
        guard let api else { return [] }
        var it: io_iterator_t = 0
        guard IORegistryCreateIterator(kIOMainPortDefault, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &it) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(it) }
        var out: [DDCMonitor] = []
        // Il codice del monitor sta sull'uscita video, che nel registro viene prima del suo canale di comando.
        var edid: String?
        while case let s = IOIteratorNext(it), s != 0 {
            defer { IOObjectRelease(s) }
            func text(_ k: String) -> String? { IORegistryEntryCreateCFProperty(s, k as CFString, nil, 0)?.takeRetainedValue() as? String }
            if IOObjectConformsTo(s, "IOMobileFramebuffer") != 0 { edid = text("EDID UUID"); continue }
            guard IOObjectConformsTo(s, "DCPAVServiceProxy") != 0, text("Location") == "External",
                  let av = api.create(nil, s)?.takeRetainedValue() else { continue }
            let name = edid ?? "monitor"
            // Due monitor uguali hanno lo stesso codice: li distingue l'ordine.
            out.append(DDCMonitor(id: "\(name)#\(out.filter { $0.id.hasPrefix(name + "#") }.count)", service: av))
        }
        return out
    }

    func brightness() -> Int? {
        guard let api = Self.api else { return nil }
        for _ in 0..<4 {
            var q: [UInt8] = [0x82, 0x01, Self.brightnessCode, 0]
            q[3] = q[0..<3].reduce(0x6E ^ 0x51, ^)
            var b = [UInt8](repeating: 0, count: 11)
            if api.write(service, 0x37, 0x51, &q, UInt32(q.count)) == 0 {
                usleep(50_000)
                if api.read(service, 0x37, 0x51, &b, UInt32(b.count)) == 0, b[2] == 0x02, b[3] == 0, b[4] == Self.brightnessCode,
                   b[0..<10].reduce(0x50, ^) == b[10] {
                    return Int(b[8]) << 8 | Int(b[9])
                }
            }
            usleep(60_000)
        }
        return nil
    }

    func setBrightness(_ v: Int) -> Bool {
        guard let api = Self.api else { return false }
        for _ in 0..<4 {
            var q: [UInt8] = [0x84, 0x03, Self.brightnessCode, UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF), 0]
            q[5] = q[0..<5].reduce(0x6E ^ 0x51, ^)
            _ = api.write(service, 0x37, 0x51, &q, UInt32(q.count))
            usleep(60_000)
            if brightness() == v { return true }
        }
        return false
    }
}

/// Abbassa i monitor esterni e li rimette com'erano. Il valore di prima si salva su disco
/// prima di toccarli: se l'app si interrompe, si rimette al prossimo avvio.
final class MonitorDimmer {
    private static let key = "abbassaMonitor", savedKey = "monitorDaRipristinare"
    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    private let find: () -> [DimmableMonitor]
    private let store: UserDefaults
    private let queue = DispatchQueue(label: "monitor-esterni")
    init(store: UserDefaults = .standard, find: @escaping () -> [DimmableMonitor] = DDCMonitor.connected) { self.store = store; self.find = find }

    private var saved: [String: Int] {
        get { store.dictionary(forKey: Self.savedKey) as? [String: Int] ?? [:] }
        set { store.set(newValue, forKey: Self.savedKey) }
    }

    func dim() {
        guard Self.isEnabled else { return }
        queue.async { [self] in
            for m in find() where saved[m.id] == nil {
                guard let now = m.brightness(), now > 0 else { continue }
                saved[m.id] = now
                if m.setBrightness(0) { log(tr("monitor esterno: luminosità da \(now) a 0", "external monitor: brightness from \(now) to 0")) }
                else { log(tr("monitor esterno: non risponde, lo lascio com'è", "external monitor: not responding, left as it is")); restoreNow() }
            }
        }
    }

    /// C'è un monitor che risponde ai comandi?
    func canDim() -> Bool { Self.isEnabled && queue.sync { find().contains { $0.brightness() != nil } } }

    /// Un monitor staccato o spento resta in lista: si riprova quando torna.
    func restore() { queue.async { [self] in restoreNow() } }
    func restoreAndWait() { queue.sync { restoreNow() } }

    private func restoreNow() {
        guard !saved.isEmpty else { return }
        for m in find() {
            guard let old = saved[m.id], let now = m.brightness() else { continue }
            // Diversa da zero: l'hai cambiata tu dal monitor, vince la tua.
            if now != 0 { saved[m.id] = nil }
            else if m.setBrightness(old) { saved[m.id] = nil; log(tr("monitor esterno: luminosità di nuovo a \(old)", "external monitor: brightness back to \(old)")) }
        }
    }
}
