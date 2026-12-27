// Estensione WidgetKit: disegna l'attività nativa di Screen Pill nella Dynamic Island.
// L'elenco al passaggio del mouse invece lo disegna l'app (island.swift).
import ActivityKit
import SwiftUI
import WidgetKit

@main
struct EstensioneAgenti: WidgetBundle {
    var body: some Widget { AttivitaAgenti() }
}

private let verde = Color(red: 0.30, green: 0.80, blue: 0.46)
private let arancione = Color(red: 1.0, green: 0.62, blue: 0.20)

private extension AgentiAttributes.ContentState {
    /// Arancione se qualcuno aspetta te.
    var colore: Color { inAttesa > 0 ? arancione : verde }
}

struct AttivitaAgenti: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AgentiAttributes.self) { c in
            VStack(alignment: .leading, spacing: 8) {
                HStack { Conteggio(stato: c.state); Spacer(); Tempo(stato: c.state) }
                Righe(stato: c.state)
            }
            .padding()
        } dynamicIsland: { c in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Conteggio(stato: c.state) }
                DynamicIslandExpandedRegion(.trailing) { Tempo(stato: c.state) }
                DynamicIslandExpandedRegion(.bottom) { Righe(stato: c.state) }
            } compactLeading: {
                HStack(spacing: 4) {
                    Circle().fill(c.state.colore).frame(width: 7, height: 7)
                    Text("\(c.state.alLavoro)").monospacedDigit()
                }
                .opacity(c.isStale ? 0.4 : 1)
                .accessibilityLabel(tr("\(c.state.alLavoro) agenti al lavoro", "\(c.state.alLavoro) agents working"))
            } compactTrailing: {
                Text(c.isStale ? "" : c.state.tempo).monospacedDigit().foregroundStyle(.secondary)
            } minimal: {
                Text("\(c.state.alLavoro)").monospacedDigit().foregroundStyle(c.state.colore).opacity(c.isStale ? 0.4 : 1)
            }
            .keylineTint(c.state.colore)
        }
    }
}

private struct Conteggio: View {
    let stato: AgentiAttributes.ContentState
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(stato.colore).frame(width: 7, height: 7)
            Text(stato.alLavoro == 1 ? tr("1 agente", "1 agent") : tr("\(stato.alLavoro) agenti", "\(stato.alLavoro) agents")).font(.headline)
        }
    }
}

private struct Tempo: View {
    let stato: AgentiAttributes.ContentState
    var body: some View {
        Text(stato.tempo.isEmpty ? "" : "~\(stato.tempo)").font(.headline).monospacedDigit().foregroundStyle(verde)
    }
}

private struct Righe: View {
    let stato: AgentiAttributes.ContentState
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(stato.righe, id: \.self) { r in
                if let u = r.url { Link(destination: u) { riga(r) } } else { riga(r) }
            }
        }
    }
    private func riga(_ r: AgentiAttributes.ContentState.Riga) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(r.nome).font(.subheadline.weight(.medium))
                Text(r.dettaglio).font(.caption).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            Text(r.tempo).font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }
    }
}
