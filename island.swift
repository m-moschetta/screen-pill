// Isola: lo stato degli agenti attorno alla Dynamic Island (o alla tacca) del Mac.
//
// Quando un agente comincia a lavorare, l'isola esce con un'animazione dal ritaglio
// della fotocamera: a sinistra quanti agenti lavorano, a destra tra quanto finisce
// il primo. Passandoci sopra con il mouse si apre con l'elenco degli agenti;
// un clic su una riga apre quella conversazione. Quando finiscono tutti, rientra.
//
// Non usa le Live Activity di macOS 27.3: quelle si aprono con un clic (non al
// passaggio del mouse), partono solo da un'app in primo piano e durano al massimo
// 8 ore. La finestra sta un livello sotto l'isola di sistema: se si sovrappongono,
// davanti resta quella di macOS.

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
        case .open: return NSSize(width: Self.openWidth, height: barHeight + 6 + CGFloat(rows) * Self.rowHeight + 12)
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

    init(geometry: IslandGeometry) { self.geometry = geometry }

    var busy: [Agent] { agents.filter { $0.isBusy }.sorted { $0.since < $1.since } }

    /// Righe dell'isola aperta: chi lavora, poi chi ha finito nell'ultima ora.
    var rows: [Agent] {
        let recent = agents.filter { !$0.isBusy && Date().timeIntervalSince($0.since) < 3600 }.sorted { $0.since > $1.since }
        let b = busy.prefix(7)
        return Array(b + recent.prefix(min(3, 8 - b.count)))
    }
}

// MARK: - Vista

private let islandGreen = Color(red: 0.30, green: 0.80, blue: 0.46)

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
        .padding(.top, IslandGeometry.topInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }

    private func compact(_ g: IslandGeometry) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 5) {
                Circle().fill(islandGreen).frame(width: 7, height: 7)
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
        .accessibilityLabel(model.busy.count == 1 ? "1 agente al lavoro" : "\(model.busy.count) agenti al lavoro")
    }

    private func open(_ g: IslandGeometry, _ rows: [Agent]) -> some View {
        VStack(spacing: 0) {
            // Intestazione ai due lati del ritaglio.
            HStack(spacing: 0) {
                Text(model.busy.isEmpty ? "Tutto finito" : "\(model.busy.count) al lavoro")
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: g.cutout.width)
                Text(soonest(model.busy).map { "~\(durationText($0.remaining)) liberi" } ?? "")
                    .foregroundStyle(islandGreen)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .font(.system(size: 12, weight: .semibold).monospacedDigit())
            .lineLimit(1)
            .padding(.horizontal, 20)
            .frame(height: g.barHeight)
            .padding(.bottom, 6)

            ForEach(Array(rows.enumerated()), id: \.offset) { _, a in
                IslandRow(agent: a) { onOpen(a) }
            }
        }
        .frame(width: IslandGeometry.openWidth)
    }
}

private struct IslandRow: View {
    let agent: Agent
    let action: () -> Void
    @State private var hovering = false

    private var detail: String {
        var parts = [agent.source]
        if agent.isBusy, let p = agent.plan, !p.allDone {
            parts.append("\(p.completed)/\(p.total)")
            if let c = p.current { parts.append(c) }
        } else if let n = agent.note { parts.append(n) }
        if parts.count == 1 && !agent.project.isEmpty { parts.append(agent.project) }
        return parts.joined(separator: " · ")
    }

    private var trailing: String {
        if let e = estimate(agent) { return "~\(durationText(e.remaining, short: true))" }
        return agent.isBusy ? durationText(Date().timeIntervalSince(agent.since), short: true) : "finito"
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Group {
                    if agent.isBusy, let p = agent.plan, p.total > 0, !p.allDone {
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
                    Text(agent.name).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(agent.isBusy ? 0.95 : 0.55))
                    Text(detail).font(.system(size: 11)).foregroundStyle(.white.opacity(agent.isBusy ? 0.55 : 0.35))
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(trailing).font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(agent.isBusy ? 0.7 : 0.35))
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

    init() {
        rebuild()
        // Movimenti del mouse: fuori dalla nostra finestra (globale) e dentro (locale).
        let events: NSEvent.EventTypeMask = [.mouseMoved]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] _ in self?.pointerMoved(to: NSEvent.mouseLocation) }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] e in self?.pointerMoved(to: NSEvent.mouseLocation); return e }) { monitors.append(m) }
    }

    deinit { monitors.forEach(NSEvent.removeMonitor); refreshTimer?.invalidate(); panel?.orderOut(nil) }

    /// Ricrea la finestra quando cambiano gli schermi.
    func rebuild() {
        cancelPending(); stopRefreshing()
        panel?.orderOut(nil); panel = nil; model = nil
        guard let g = IslandGeometry.current() else { return }
        let m = IslandModel(geometry: g)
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
        update(agents)
    }

    /// Nuovo stato degli agenti: fa entrare, aggiornare o rientrare l'isola.
    func update(_ list: [Agent]) {
        agents = list
        guard let model, let panel else { return }
        if suspended { return }
        let working = list.contains { $0.isBusy }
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
                log("isola entrata: \(list.filter { $0.isBusy }.count) agenti al lavoro")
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
            cancelPending(); stopRefreshing()
            panel?.ignoresMouseEvents = true
            panel?.orderOut(nil)
            model?.phase = .hidden
        } else { update(agents) }
    }

    /// Apre al passaggio del mouse, chiude quando se ne va (con un attimo di tolleranza).
    func pointerMoved(to p: NSPoint) {
        guard let model, let panel, !suspended, model.phase != .hidden else { return }
        let rect = model.geometry.rect(model.phase, rows: model.rows.count)
        // Verso l'alto l'area arriva fino al bordo dello schermo.
        var zone = model.phase == .open ? rect.insetBy(dx: -8, dy: -8) : rect
        zone.size.height = model.geometry.screenFrame.maxY + 1 - zone.minY
        let inside = zone.contains(p)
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

    private func open() {
        guard let model, let panel, model.phase == .compact, !suspended else { return }
        panel.ignoresMouseEvents = false
        withAnimation(animation(.spring(response: 0.42, dampingFraction: 0.76))) {
            model.agents = agents
            model.phase = .open
        }
        if !Self.loggedOpen { Self.loggedOpen = true; log("isola aperta con il mouse (prima volta da quando è avviata)") }
        onNeedsRefresh?()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.pointerMoved(to: NSEvent.mouseLocation)   // se il mouse è uscito senza eventi
            self.onNeedsRefresh?()
        }
    }

    private func close() {
        guard let model, let panel, model.phase == .open else { return }
        cancelPending(); stopRefreshing()
        panel.ignoresMouseEvents = true
        guard agents.contains(where: { $0.isBusy }) else { retract(); return }
        withAnimation(animation(.spring(response: 0.36, dampingFraction: 0.86))) { model.phase = .compact }
    }

    /// Rientra nel ritaglio e nasconde la finestra.
    private func retract() {
        guard let model, let panel else { return }
        withAnimation(animation(.spring(response: 0.38, dampingFraction: 0.9))) { model.phase = .hidden }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { if model.phase == .hidden { panel.orderOut(nil) } }
    }

    private func animation(_ a: Animation) -> Animation {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .easeOut(duration: 0.15) : a
    }
    private func cancelPending() { pending?.cancel(); pending = nil }
    private func stopRefreshing() { refreshTimer?.invalidate(); refreshTimer = nil }
}
