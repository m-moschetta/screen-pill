# Schermo Agenti

Un salvaschermo nero per i Mac con display OLED, pensato per chi lascia lavorare
gli agenti (Claude Code, Codex, Droid, Antigravity, Grok Build) mentre si allontana.

Mentre un agente lavora, il Mac resta sveglio. Il guaio è che spesso resta acceso
anche lo schermo, e senza salvaschermo. Su un OLED il nero significa pixel spenti:
Schermo Agenti copre lo schermo di nero e mostra soltanto, in grigio tenue, a che
punto è ogni agente. Quando hanno finito tutti, spegne lo schermo e il Mac torna
a dormire da solo.

## Scarica

[Scarica Schermo Agenti per Mac](https://github.com/m-moschetta/schermo-agenti/releases/latest/download/SchermoAgenti.zip)

L’app è universale (Apple Silicon e Intel) e richiede macOS 14.4 o successivo.

1. Decomprimi lo ZIP e trascina **Schermo Agenti** in **Applicazioni**.
2. L’app ha una firma locale, senza certificato Developer ID. Al primo avvio fai clic destro sull’app e scegli **Apri**. Se macOS la blocca, vai in **Impostazioni di Sistema → Privacy e sicurezza → Apri comunque**.

In alternativa, se hai scaricato l’app da questa pagina e ti fidi della provenienza, puoi rimuovere l’attributo di quarantena dal Terminale con `xattr -dr com.apple.quarantine "/Applications/Schermo Agenti.app"`.

Al primo avvio l’app si aggiunge agli elementi di login. Per rimuoverla, deseleziona **Apri al login** nel menu dell’icona sulla barra dei menu.

Se preferisci compilare dai sorgenti, puoi usare `./install.sh` come alternativa all’app.

## Cosa fa

- **Schermata nera dopo 90 secondi senza toccare nulla**, se almeno un agente è al
  lavoro: ora, numero di agenti al lavoro e, per ognuno, avanzamento (▰▰▱ 2/3),
  passo in corso e da quanto tempo lavora. Il testo si sposta ogni minuto per non
  segnare il pannello. Basta toccare mouse o tastiera per chiuderla.
- **Schermo spento** 90 secondi dopo che tutti gli agenti hanno finito, oppure
  subito se ti allontani e non lavora nessuno.
- **Rispetta i video**: se un'altra app tiene acceso lo schermo per un motivo
  legittimo (un video in riproduzione), non interviene.
- **Quanto tempo hai**: un conto alla rovescia, tipo pomodoro, stima quanto manca
  prima che il primo agente finisca, cioè quanto tempo hai per fare altro. Lo vedi
  in grande, con un anello, sulla schermata nera, e accanto all'icona nella barra
  dei menu (`● 2  12′`). La stima viene dal ritmo dei passi già fatti: tempo
  trascorso diviso per i passi completati (quello in corso conta metà), per i passi
  che restano. Compare dopo il primo passo completato, e solo per gli agenti che
  hanno una lista di passi.
- **Dynamic Island**: sui Mac con il ritaglio della fotocamera, quando un agente
  comincia a lavorare esce un'isola nera con quanti agenti lavorano e tra quanto
  finisce il primo. Passandoci sopra con il mouse si apre con l'elenco; un clic su
  una riga apre quella conversazione. Quando hanno finito tutti, rientra. Si toglie
  dal menu con **Mostra nella Dynamic Island**. Da macOS 27.3, su Apple Silicon,
  l'isola chiusa è una Live Activity di sistema: se c'è anche la musica, è macOS a
  decidere come mostrarle insieme.
- **Icona nella barra dei menu**: `● 2` quando due agenti lavorano, `○` quando non
  lavora nessuno. Il menu elenca le sessioni con il passo in corso; clicca una
  sessione per aprirla nell'app Claude.

Gli agenti che legge, tutti in locale:

| Agente | Da dove | Avanzamento | Clic nel menu |
|---|---|---|---|
| Claude Code (app e terminale) | `~/.claude/sessions`, transcript in `~/.claude/projects` | la lista di attività sotto i messaggi | apre proprio quella sessione |
| Codex | `~/.codex/sessions` | il piano a passi (`update_plan`) | apre la conversazione (`codex://threads/…`) |
| Droid (Factory) | `~/.factory/sessions` | la lista `TodoWrite` | apre la sessione (`factory-desktop://sessions/…`) |
| Antigravity | `~/.gemini/antigravity/conversation_summaries.db` | `task.md` dell'agente, altrimenti i passi fatti | apre Antigravity |
| Grok Build | `~/.grok/build-desktop/tracked-tasks.json` (bacheca attività) | le sotto-attività | apre Grok Build |

Un agente "al lavoro" che non scrive niente da 15 minuti viene considerato fermo.
Per Grok Build conta solo mentre l'app è aperta: il file è una copia che l'app tiene aggiornata.

## Installazione

L'app gira da macOS 14.4 in poi. Per compilarla serve Xcode 27.3 o successivo,
perché l'attività nella Dynamic Island usa l'SDK di macOS 27.3.

```bash
git clone https://github.com/m-moschetta/schermo-agenti.git
cd schermo-agenti
./install.sh
```

`install.sh` compila l'app, la mette in **Applicazioni** e la avvia; da lì si apre da
sola a ogni login. Se avevi la versione 1.1 o precedente installata così, toglie il
vecchio LaunchAgent. Per cambiare i tempi (restano salvati):

```bash
./install.sh --idle 120 --off-after 60
```

| Opzione | Default | Significato |
|---|---|---|
| `--idle SEC` | 90 | secondi di inattività prima di intervenire |
| `--off-after SEC` | 90 | con tutti gli agenti fermi, spegni lo schermo dopo SEC |
| `--ignore A,B` | Antigravity | app il cui blocco dello schermo va ignorato |

Per disinstallare:

```bash
./uninstall.sh
```

Il registro è in `~/Library/Logs/schermo-agenti.log`.

### Prove senza installare

Prima `mkdir -p bin && swiftc -O *.swift estensione/Attributi.swift -o bin/schermo-agenti`, poi:

```bash
./bin/schermo-agenti --status            # stato degli agenti e stima, nel terminale
./bin/schermo-agenti --status --links    # più il link che apre ogni sessione
./bin/schermo-agenti --menu              # il menu della barra, come testo
./bin/schermo-agenti --snapshot out.png  # la schermata nera, come immagine
./bin/schermo-agenti --preview           # la schermata nera, subito
```

## Perché il Mac non si spegneva

Controlla chi tiene acceso cosa:

```bash
pmset -g assertions
```

L'app Claude tiene sveglio solo il **sistema** (`NoIdleSleepAssertion`), non lo
schermo. Ma se un'altra app tiene acceso lo **schermo** (`NoDisplaySleepAssertion`),
macOS non fa partire né il salvaschermo né lo stop, perché il sistema non dorme
finché lo schermo è acceso. Nel nostro caso era Antigravity, per giorni interi:
per questo è nella lista `--ignore` di default.

## Limiti

- **La schermata nera non blocca il Mac**: al ritorno non chiede la password.
  La chiede di nuovo quando lo schermo si spegne davvero.
- Legge file interni di Claude, Codex, Droid, Antigravity e Grok Build e usa i link
  `claude://code/continue?session=…`, `codex://threads/…` e `factory-desktop://sessions/…`. Non sono interfacce
  documentate: un aggiornamento di quelle app può far sparire i loro agenti
  dalla schermata (il resto continua a funzionare).
- La stima del tempo è una media: se un passo è molto più lungo degli altri
  (una build, dei test), sbaglia per difetto finché quel passo non finisce.
- Nella Dynamic Island c'è posto per poche attività. Se è già occupata, per esempio
  da un video in riproduzione e da un'altra attività di sistema, macOS può non
  mostrare quella degli agenti. L'elenco al passaggio del mouse funziona comunque,
  e il conteggio resta nella barra dei menu.
- L'elenco al passaggio del mouse lo disegna l'app, perché le attività di sistema si
  aprono solo con un clic. Prima di macOS 27.3 e sui Mac Intel è disegnata dall'app
  anche l'isola chiusa: può sovrapporsi alle attività di sistema.
- L'isola può coprire le voci di menu più vicine al ritaglio.
- Sui MacBook con la tacca, se la barra dei menu è piena l'icona può finire sotto
  la tacca. Al primo avvio chiede una posizione vicino all'orologio; spostala con
  ⌘ + trascina.

Progetto indipendente, non affiliato ad Anthropic.

## Licenza

MIT
