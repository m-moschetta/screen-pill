// Ciò che l'app e l'estensione condividono: la lingua e i dati dell'attività nativa.
import Foundation

/// Italiano se è la prima lingua scelta (del Mac o dell'app), altrimenti inglese.
let inItaliano = Locale.preferredLanguages.first?.lowercased().hasPrefix("it") ?? false
func tr(_ it: String, _ en: String) -> String { inItaliano ? it : en }

#if arch(arm64) && canImport(ActivityKit)
import ActivityKit

@available(macOS 27.3, *)
struct AgentiAttributes: ActivityAttributes {
    /// Tutto ciò che cambia. Il limite di macOS è 4 KB, quindi poche righe e testi corti.
    struct ContentState: Codable, Hashable {
        struct Riga: Codable, Hashable {
            var nome: String
            var dettaglio: String
            var tempo: String
            var fonte: String

            /// Riporta all'app, che ritrova l'agente e apre la sua conversazione.
            var url: URL? {
                var c = URLComponents()
                c.scheme = "schermoagenti"; c.host = "agente"
                c.queryItems = [.init(name: "nome", value: nome), .init(name: "fonte", value: fonte)]
                return c.url
            }
        }
        var alLavoro: Int       // al lavoro o in attesa di te
        var inAttesa: Int       // quanti di loro aspettano te
        var tempo: String        // tra quanto finisce il primo, es. "5′"; vuoto se non si sa
        var righe: [Riga]
    }
}
#endif
