// Dati dell'attività nativa, condivisi tra l'app e l'estensione che la disegna.
#if arch(arm64) && canImport(ActivityKit)
import ActivityKit
import Foundation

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
        var alLavoro: Int
        var tempo: String        // tra quanto finisce il primo, es. "5′"; vuoto se non si sa
        var righe: [Riga]
    }
}
#endif
