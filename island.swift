// Isola: lo stato degli agenti attorno alla Dynamic Island (o alla tacca) del Mac.
//
// Quando un agente comincia a lavorare, l'isola esce con un'animazione dal ritaglio
// della fotocamera: a sinistra quanti agenti lavorano, a destra tra quanto finisce
// il primo. Passandoci sopra con il mouse si apre con l'elenco degli agenti;
// un clic su una riga apre quella conversazione. Quando finiscono tutti, rientra.
//
// Da macOS 27.3 la pillola chiusa è un'attività nativa (systempill.swift), così macOS
// la fa convivere con Musica, timer e le altre. Le attività native però si aprono solo
// con un clic: l'elenco al passaggio del mouse resta nostro. L'isola di sistema sta sempre
// davanti, qualunque livello abbia la nostra finestra: finché l'elenco è aperto la pillola
// nativa si ritira, così un clic non può aprire anche il riquadro di macOS sopra il nostro.
// Dove l'attività nativa non c'è, disegniamo anche la pillola.

import Cocoa
import SwiftUI

// MARK: - Misure

/// Posizione del ritaglio sullo schermo integrato.
struct IslandGeometry: Equatable {
    var screenFrame: NSRect
    var cutout: NSSize          // area occupata dal ritaglio, dal bordo alto dello schermo
    var centerX: CGFloat

    static let topInset: CGFloat = 3       // l'isola è staccata dal bordo, come una pillola
    static let side: CGFloat = 48          // spazio ai lati del ritaglio quando è chiusa
    static let openWidth: CGFloat = 440
    static let rowHeight: CGFloat = 44
    static let footerHeight: CGFloat = 30  // riga dei consumi, sotto l'elenco
    static let panel = NSSize(width: 520, height: 480)

    static func current() -> IslandGeometry? {
        for s in NSScreen.screens where s.safeAreaInsets.top > 0 {
            guard let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea, r.minX > l.maxX else { continue }
            return IslandGeometry(screenFrame: s.frame,
                                  cutout: NSSize(width: r.minX - l.maxX, height: s.safeAreaInsets.top),
                                  centerX: (l.maxX + r.minX) / 2)
        }
        return nil
    }

    var barHeight: CGFloat { cutout.height - 2 * Self.topInset }

    func size(_ phase: IslandModel.Phase, rows: Int) -> NSSize {
        switch phase {
        case .hidden: return NSSize(width: cutout.width - 2 * Self.topInset, height: barHeight)
        case .compact: return NSSize(width: cutout.width + 2 * Self.side, height: barHeight)
        case .open: return NSSize(width: Self.openWidth, height: barHeight + 6 + CGFloat(rows) * Self.rowHeight + Self.footerHeight + 6)
        }
    }

    /// Rettangolo dell'isola in coordinate dello schermo.
    func rect(_ phase: IslandModel.Phase, rows: Int) -> NSRect {
        let s = size(phase, rows: rows)
        return NSRect(x: centerX - s.width / 2, y: screenFrame.maxY - Self.topInset - s.height, width: s.width, height: s.height)
    }
}

// MARK: - Modello

final class IslandModel: ObservableObject {
    enum Phase { case hidden, compact, open }

    @Published var phase: Phase = .hidden
    @Published var agents: [Agent] = []
    @Published var geometry: IslandGeometry
    /// La pillola chiusa la disegna macOS: la nostra resta invisibile finché non si apre.
    @Published var systemPill = false

    init(geometry: IslandGeometry) { self.geometry = geometry }

    var busy: [Agent] { activeFirst(agents) }
    var waiting: Int { agents.filter { $0.isWaiting }.count }

    /// Righe dell'isola aperta: chi lavora, poi chi ha finito nell'ultima ora.
    var rows: [Agent] {
        let recent = agents.filter { !$0.isActive && Date().timeIntervalSince($0.since) < 3600 }.sorted { $0.since > $1.since }
        let b = busy.prefix(7)
        return Array(b + recent.prefix(min(3, 8 - b.count)))
    }
}

// MARK: - Vista

private let islandGreen = Color(red: 0.30, green: 0.80, blue: 0.46)
private let islandOrange = Color(red: 1.0, green: 0.62, blue: 0.20)

struct IslandView: View {
    @ObservedObject var model: IslandModel
    var onOpen: (Agent) -> Void

    var body: some View {
        let rows = model.rows
        let g = model.geometry
        let size = g.size(model.phase, rows: rows.count)
        let radius = model.phase == .open ? 26 : g.barHeight / 2

        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: radius, style: .continuous).fill(.black)
            if model.phase == .compact {
                compact(g).transition(.opacity)
            }
            if model.phase == .open {
                open(g, rows).transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .top)))
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .shadow(color: .black.opacity(model.phase == .open ? 0.35 : 0), radius: 14, y: 6)
        .opacity(model.systemPill && model.phase != .open ? 0 : 1)
        .padding(.top, IslandGeometry.topInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }

    private func compact(_ g: IslandGeometry) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 5) {
                Circle().fill(model.waiting > 0 ? islandOrange : islandGreen).frame(width: 7, height: 7)
                Text("\(model.busy.count)").foregroundStyle(.white.opacity(0.9))
            }
            .frame(width: IslandGeometry.side)
            Spacer(minLength: g.cutout.width)
            Text(soonest(model.busy).map { durationText($0.remaining, short: true) } ?? "")
                .foregroundStyle(.white.opacity(0.65))
                .frame(width: IslandGeometry.side)
        }
        .font(.system(size: 12, weight: .semibold).monospacedDigit())
        .lineLimit(1)
        .frame(height: g.barHeight)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(countText(model.busy))
    }

    private func open(_ g: IslandGeometry, _ rows: [Agent]) -> some View {
        VStack(spacing: 0) {
            // Intestazione ai due lati del ritaglio.
            HStack(spacing: 0) {
                Text(model.busy.isEmpty ? tr("Tutto finito", "All done") : model.waiting > 0 ? (model.waiting == 1 ? tr("1 aspetta te", "1 needs you") : tr("\(model.waiting) aspettano te", "\(model.waiting) need you"))
                     : tr("\(model.busy.count) al lavoro", "\(model.busy.count) working"))
                    .foregroundStyle(model.waiting > 0 ? islandOrange : .white.opacity(0.9))
                    .frame(maxWidth: .infinity, alignment: .leading)
                // Al centro c'è il ritaglio e, se è nativa, tutta la pillola di macOS.
                Color.clear.frame(width: g.cutout.width + (model.systemPill ? 2 * IslandGeometry.side : 0))
                Text(soonest(model.busy).map { tr("~\(durationText($0.remaining)) liberi", "~\(durationText($0.remaining)) free") } ?? "")
                    .foregroundStyle(islandGreen)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .font(.system(size: 12, weight: .semibold).monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 20)
            .frame(height: g.barHeight)
            .padding(.bottom, 6)

            ForEach(Array(rows.enumerated()), id: \.offset) { _, a in
                IslandRow(agent: a) { onOpen(a) }
            }
            IslandPower().frame(height: IslandGeometry.footerHeight)
        }
        .frame(width: IslandGeometry.openWidth)
    }
}

/// In fondo all'elenco: quanto consuma il Mac e se la batteria si sta caricando.
private struct IslandPower: View {
    var body: some View {
        let b = Battery.read(), p = EnergyMeter.shared.power()
        HStack(spacing: 8) {
            if let s = p.system { Text("Mac \(wattText(s))" + (p.devices.map { " · USB \(wattText($0))" } ?? "")).foregroundStyle(.white.opacity(0.7)) }
            Spacer(minLength: 0)
            if let b {
                Image(systemName: b.state == .draining ? "exclamationmark.triangle.fill" : b.state == .charging ? "bolt.fill" : b.plugged ? "powerplug.fill" : "battery.75percent")
                Text(b.text)
            }
        }
        .foregroundStyle(b?.state == .draining || b?.isLow == true ? islandOrange : b?.state == .charging ? islandGreen : .white.opacity(0.55))
        .font(.system(size: 11, weight: .medium).monospacedDigit())
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.horizontal, 20)
    }
}

/// Riga di dettaglio breve: app, passi fatti, passo in corso.
func rowDetail(_ a: Agent) -> String {
    var parts = [a.source]
    if let w = a.power { parts.append(w.text) }
    if a.isWaiting {
        parts.append(tr("aspetta una tua risposta", "waiting for your answer"))
    } else if a.isBusy, let p = a.plan, !p.allDone {
        parts.append("\(p.completed)/\(p.total)")
        if let c = p.current { parts.append(c) }
    } else if let n = a.note { parts.append(n) }
    if parts.count == (a.power == nil ? 1 : 2) && !a.project.isEmpty { parts.append(a.project) }
    return parts.joined(separator: " · ")
}

/// Tempo a destra: tra quanto finisce, altrimenti da quanto lavora.
func rowTime(_ a: Agent) -> String {
    if a.isWaiting { return durationText(Date().timeIntervalSince(a.waitingSince), short: true) }
    if let e = estimate(a) { return "~\(durationText(e.remaining, short: true))" }
    return a.isBusy ? durationText(Date().timeIntervalSince(a.since), short: true) : tr("finito", "done")
}

private struct IslandRow: View {
    let agent: Agent
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Group {
                    if agent.isWaiting {
                        Image(systemName: "questionmark.circle.fill").font(.system(size: 14, weight: .bold)).foregroundStyle(islandOrange)
                    } else if agent.isBusy, let p = agent.plan, p.total > 0, !p.allDone {
                        // Anello: quanta parte dei passi è fatta.
                        ZStack {
                            Circle().stroke(.white.opacity(0.16), lineWidth: 2.5)
                            Circle().trim(from: 0, to: max(0.04, Double(p.completed) / Double(p.total)))
                                .stroke(islandGreen, style: .init(lineWidth: 2.5, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                        }
                        .frame(width: 15, height: 15)
                    } else if agent.isBusy {
                        Circle().fill(islandGreen).frame(width: 8, height: 8)
                    } else {
                        Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white.opacity(0.4))
                    }
                }
                .frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(agent.name).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(agent.isActive ? 0.95 : 0.55))
                    Text(rowDetail(agent)).font(.system(size: 11)).foregroundStyle(.white.opacity(agent.isActive ? 0.55 : 0.35))
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(rowTime(agent)).font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(agent.isActive ? 0.7 : 0.35))
            }
            .padding(.horizontal, 10)
            .frame(height: IslandGeometry.rowHeight)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(hovering ? 0.10 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .onHover { hovering = $0 }
    }
}

// MARK: - Finestra

/// Riceve il primo clic anche se l'app non è attiva.
private final class IslandHostingView: NSHostingView<IslandView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class Island {
    static let defaultsKey = "islandEnabled"
    static var isSupported: Bool { IslandGeometry.current() != nil }
    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: defaultsKey) }
    }

    /// Chiede dati freschi: chiamata quando l'isola si apre e poi finché resta aperta.
    var onNeedsRefresh: (() -> Void)?

    private(set) var model: IslandModel?
    private(set) var panel: NSPanel?
    private var monitors: [Any] = []
    private var pending: DispatchWorkItem?
    private var pendingOpen = false
    private var refreshTimer: Timer?
    private var suspended = false
    private var agents: [Agent] = []
    private static var loggedOpen = false
    private var pill = makeSystemPill()
    private var watchTimer: Timer?        // con l'elenco aperto: macOS ha aperto un suo riquadro?
    private var uncover: DispatchWorkItem?
    private var waitExit = false          // dopo un clic sulla pillola nativa, aspetta che il mouse esca

    init() {
        pill?.onUnavailable = { [weak self] in
            guard let self else { return }
            log(tr("attività nativa non disponibile: la pillola la disegna l'app", "native activity not available: the app draws the pill"))
            self.pill = nil
            self.model?.systemPill = false
        }
        rebuild()
        // Movimenti del mouse: fuori dalla nostra finestra (globale) e dentro (locale).
        let events: NSEvent.EventTypeMask = [.mouseMoved]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] _ in self?.pointerMoved(to: NSEvent.mouseLocation) }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] e in self?.pointerMoved(to: NSEvent.mouseLocation); return e }) { monitors.append(m) }
        // Un clic sulla pillola nativa apre quella di macOS: la nostra si fa da parte.
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] _ in self?.pillClicked(at: NSEvent.mouseLocation) }) { monitors.append(m) }
    }

    deinit { monitors.forEach(NSEvent.removeMonitor); stopRefreshing(); uncover?.cancel(); pill?.end(wait: false); panel?.orderOut(nil) }

    /// Chiude l'attività nativa prima di uscire.
    func shutdown() { pill?.end(wait: true) }

    /// Ricrea la finestra quando cambiano gli schermi. macOS avvisa anche quando cambia
    /// solo il Dock: se il ritaglio è rimasto dov'era, non si tocca niente.
    func rebuild() {
        if let model, model.geometry == IslandGeometry.current() { return }
        cancelPending(); stopRefreshing()
        panel?.orderOut(nil); panel = nil; model = nil
        uncover?.cancel(); pill?.covered = false
        guard let g = IslandGeometry.current() else { pill?.end(wait: false); return }
        let m = IslandModel(geometry: g)
        m.systemPill = pill != nil
        let size = IslandGeometry.panel
        let frame = NSRect(x: g.centerX - size.width / 2, y: g.screenFrame.maxY - size.height, width: size.width, height: size.height)
        let p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar                 // un livello sotto l'isola di sistema
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.acceptsMouseMovedEvents = true
        p.ignoresMouseEvents = true          // i clic passano sotto, tranne sull'isola aperta
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let v = IslandHostingView(rootView: IslandView(model: m) { [weak self] a in
            openAgent(a)
            self?.close()
        })
        v.sizingOptions = []
        v.frame = NSRect(origin: .zero, size: size)
        p.contentView = v
        p.setFrame(frame, display: true)
        model = m; panel = p
        // Visibile anche a vuoto: senza una finestra macOS rifiuta l'attività nativa.
        if pill != nil && !suspended { p.orderFrontRegardless() }
        update(agents)
    }

    /// Nuovo stato degli agenti: fa entrare, aggiornare o rientrare l'isola.
    func update(_ list: [Agent]) {
        agents = list
        guard let model, let panel else { return }
        if suspended { return }
        pill?.sync(list)
        let working = list.contains { $0.isActive }
        if model.phase == .open {
            withAnimation(animation(.spring(response: 0.35, dampingFraction: 0.9))) { model.agents = list }
            return
        }
        if working && model.phase == .hidden {
            model.agents = list
            panel.orderFrontRegardless()
            // Un giro di run loop, così l'animazione parte dalla forma del ritaglio.
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.suspended, model.phase == .hidden else { return }
                withAnimation(self.animation(.spring(response: 0.55, dampingFraction: 0.62))) { model.phase = .compact }
                if self.pill == nil { log(tr("isola entrata: \(list.filter { $0.isActive }.count) agenti al lavoro", "island shown: \(list.filter { $0.isActive }.count) agents working")) }
            }
        } else if !working && model.phase == .compact {
            retract()
        } else if working {
            model.agents = list
        }
    }

    /// Sospesa mentre c'è la schermata nera.
    func suspend(_ on: Bool) {
        guard suspended != on else { return }
        suspended = on
        if on {
            cancelPending(); stopRefreshing(); uncover?.cancel()
            panel?.ignoresMouseEvents = true
            panel?.orderOut(nil)
            model?.phase = .hidden
        } else {
            pill?.covered = false
            if pill != nil { panel?.orderFrontRegardless() }
            update(agents)
        }
    }

    /// Apre al passaggio del mouse, chiude quando se ne va (con un attimo di tolleranza).
    func pointerMoved(to p: NSPoint) {
        guard let model, let panel, !suspended, model.phase != .hidden else { return }
        let rect = model.geometry.rect(model.phase, rows: model.rows.count)
        // Verso l'alto l'area arriva fino al bordo dello schermo.
        var zone = model.phase == .open ? rect.insetBy(dx: -8, dy: -8) : rect
        zone.size.height = model.geometry.screenFrame.maxY + 1 - zone.minY
        let inside = zone.contains(p)
        if waitExit { if inside { return }; waitExit = false }
        if model.phase == .open { panel.ignoresMouseEvents = !rect.contains(p) }

        let wantOpen = inside
        if wantOpen == (model.phase == .open) { cancelPending(); return }
        if pending != nil && pendingOpen == wantOpen { return }
        cancelPending()
        let work = DispatchWorkItem { [weak self] in
            self?.pending = nil
            wantOpen ? self?.open() : self?.close()
        }
        pending = work; pendingOpen = wantOpen
        DispatchQueue.main.asyncAfter(deadline: .now() + (wantOpen ? 0.07 : 0.22), execute: work)
    }

    func pillClicked(at p: NSPoint) {
        guard let model, pill != nil, model.phase != .hidden else { return }
        var zone = model.geometry.rect(.compact, rows: 0)
        zone.size.height = model.geometry.screenFrame.maxY + 1 - zone.minY
        guard zone.contains(p) else { return }
        cancelPending(); close()
        waitExit = true
    }

    private func open() {
        guard let model, let panel, model.phase == .compact, !suspended, !systemExpanded() else { return }
        uncover?.cancel(); pill?.covered = true
        panel.ignoresMouseEvents = false
        withAnimation(animation(.spring(response: 0.42, dampingFraction: 0.76))) {
            model.agents = agents
            model.phase = .open
        }
        if !Self.loggedOpen { Self.loggedOpen = true; log(tr("isola aperta con il mouse (prima volta da quando è avviata)", "island opened with the mouse (first time since launch)")) }
        onNeedsRefresh?()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.pointerMoved(to: NSEvent.mouseLocation)   // se il mouse è uscito senza eventi
            self.onNeedsRefresh?()
        }
        // Un'altra attività (Musica, un timer) può sempre aprirsi con un clic: le si lascia il
        // posto. Due conferme di fila, perché la nostra pillola ci mette un attimo a ritirarsi.
        var seen = 0
        watchTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
            guard let self else { return }
            seen = self.systemExpanded() ? seen + 1 : 0
            if seen >= 2 { self.close() }
        }
    }

    /// macOS ha un riquadro aperto sotto il ritaglio? Si guarda di chi è la finestra che
    /// riceverebbe un clic lì: l'isola di sistema è di MenuBarAgent.
    func systemExpanded() -> Bool {
        guard let g = model?.geometry else { return false }
        let n = NSWindow.windowNumber(at: NSPoint(x: g.centerX, y: g.screenFrame.maxY - g.cutout.height - 16), belowWindowWithWindowNumber: 0)
        guard n > 0, n != panel?.windowNumber,
              let w = (CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(n)) as? [[String: Any]])?.first else { return false }
        return w[kCGWindowOwnerName as String] as? String == "MenuBarAgent"
    }

    /// Rimette la pillola nativa dopo che l'elenco si è chiuso, senza farla lampeggiare se il
    /// mouse torna subito e senza disturbare un riquadro di macOS aperto.
    private func uncoverLater() {
        uncover?.cancel()
        guard pill != nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.model?.phase != .open else { return }
            if self.systemExpanded() { self.uncoverLater(); return }
            self.pill?.covered = false
            if !self.suspended { self.pill?.sync(self.agents) }
        }
        uncover = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func close() {
        guard let model, let panel, model.phase == .open else { return }
        cancelPending(); stopRefreshing()
        panel.ignoresMouseEvents = true
        uncoverLater()
        guard agents.contains(where: { $0.isActive }) else { retract(); return }
        withAnimation(animation(.spring(response: 0.36, dampingFraction: 0.86))) { model.phase = .compact }
    }

    /// Rientra nel ritaglio e nasconde la finestra.
    private func retract() {
        guard let model, let panel else { return }
        withAnimation(animation(.spring(response: 0.38, dampingFraction: 0.9))) { model.phase = .hidden }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            if model.phase == .hidden && self?.pill == nil { panel.orderOut(nil) }
        }
    }

    private func animation(_ a: Animation) -> Animation {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .easeOut(duration: 0.15) : a
    }
    private func cancelPending() { pending?.cancel(); pending = nil }
    private func stopRefreshing() { refreshTimer?.invalidate(); refreshTimer = nil; watchTimer?.invalidate(); watchTimer = nil }
}
