// Stato della batteria per la schermata nera.

import AppKit
import IOKit.ps

struct Battery {
    var percent: Int
    var plugged: Bool
    var charging: Bool
    var minutes: Int?        // alla fine della batteria, o alla carica completa; nil se macOS la sta ancora stimando
    var flow: Double? = nil  // watt che entrano nella batteria (negativi: escono); nil se non si sa

    var isLow: Bool { !plugged && percent <= 20 }

    /// nil sui Mac senza batteria.
    static func read() -> Battery? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for s in list {
            guard let d = IOPSGetPowerSourceDescription(info, s)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let now = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            let charging = d[kIOPSIsChargingKey] as? Bool ?? false
            let left = d[charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int ?? -1
            return Battery(percent: now * 100 / max, plugged: d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
                           charging: charging, minutes: left > 0 ? left : nil, flow: EnergyMeter.shared.power().battery)
        }
        return nil
    }

    var text: String {
        let time = minutes.map { durationText(Double($0) * 60) }
        let watts = flow.map { "\(Int(abs($0).rounded())) W" }
        switch state {
        case .charging:
            // Il tempo vale solo se anche macOS la considera in carica.
            return "\(percent)% · " + tr("in carica", "charging") + (watts.map { tr(" a \($0)", " at \($0)") } ?? "")
                + (charging ? time.map { tr(", piena tra ~\($0)", ", full in ~\($0)") } ?? "" : "")
        case .draining: return "\(percent)% · " + tr("collegato ma si scarica, −\(watts ?? "")", "plugged in but draining, −\(watts ?? "")")
        case .holding: return "\(percent)% · " + tr("collegato, batteria ferma", "plugged in, battery steady")
        case .unplugged: return "\(percent)%" + (time.map { tr(" · ~\($0) rimasti", " · ~\($0) left") } ?? "")
        }
    }

    /// Una piccola batteria piena quanto quella vera.
    func icon(_ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 25, height: 12), flipped: false) { _ in
            color.setStroke(); color.setFill()
            let body = NSBezierPath(roundedRect: NSRect(x: 0.5, y: 0.5, width: 21, height: 11), xRadius: 3, yRadius: 3)
            body.lineWidth = 1; body.stroke()
            NSBezierPath(roundedRect: NSRect(x: 22.5, y: 4, width: 2, height: 4), xRadius: 1, yRadius: 1).fill()
            NSBezierPath(roundedRect: NSRect(x: 2.5, y: 2.5, width: Swift.max(1.5, 17 * CGFloat(self.percent) / 100), height: 7), xRadius: 1.5, yRadius: 1.5).fill()
            return true
        }
    }
}
