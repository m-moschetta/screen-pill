# Screen Pill

[English](README.md) · Italiano

Un salvaschermo nero per i Mac con display OLED, pensato per chi lascia lavorare
gli agenti (Claude Code, Codex, Droid, Antigravity, Grok Build) mentre si allontana.
Fino alla versione 1.2 si chiamava **Schermo Agenti**.

Mentre un agente lavora, il Mac resta sveglio. Il guaio è che spesso resta acceso
anche lo schermo, e senza salvaschermo. Su un OLED il nero significa pixel spenti:
Screen Pill copre lo schermo di nero e mostra soltanto, in grigio tenue, a che
punto è ogni agente. Quando hanno finito tutti, spegne lo schermo e il Mac torna
a dormire da solo.

## Scarica

[Scarica Screen Pill per Mac](https://github.com/m-moschetta/screen-pill/releases/latest/download/ScreenPill.zip)

L’app è universale (Apple Silicon e Intel) e richiede macOS 14.4 o successivo.

Oppure installala con [Homebrew](https://brew.sh):

```bash
brew install --cask m-moschetta/tap/screen-pill
```

Se hai scaricato lo ZIP:

1. Decomprimi lo ZIP e trascina **Screen Pill** in **Applicazioni**.
2. Aprila. È firmata con Developer ID (THINKING SRL) e notarizzata da Apple.

Se avevi Schermo Agenti, chiudila e spostala nel Cestino prima di aprire Screen Pill: le impostazioni restano.

Al primo avvio l’app si aggiunge agli elementi di login. Per rimuoverla, deseleziona **Apri al login** nel menu dell’icona sulla barra dei menu.

L’app parla italiano se è la prima lingua del Mac, altrimenti inglese. Per cambiarla solo qui: Impostazioni di Sistema → Generali → Lingua e Zona → Applicazioni.

Se preferisci compilare dai sorgenti, puoi usare `./install.sh` come alternativa all’app.

## Cosa fa

- **Schermata nera dopo 90 secondi senza toccare nulla**, se almeno un agente è al
  lavoro: ora, batteria, numero di agenti al lavoro e, per ognuno, avanzamento (▰▰▱ 2/3),
  passo in corso e da quanto tempo lavora. Il testo si sposta ogni minuto per non
  segnare il pannello. Basta toccare mouse o tastiera per chiuderla.
- **Consumi**: nel menu, nell'elenco dell'isola e sulla schermata nera vedi quanti watt usa il
  Mac e dove vanno quelli dell'alimentatore (*L'alimentatore dà 67 W (massimo 94): 19 al Mac, 48
  alla batteria*), quindi se la batteria si carica davvero. Se
  l'alimentatore non basta diventa arancione: *collegato ma si scarica, −22 W*. Accanto a ogni
  agente al lavoro ci sono i suoi watt. Sono medie dell'ultimo minuto. Se il Mac alimenta un
  telefono o un disco dalle porte USB-C vedi anche quanto prende (*di cui 5 W ai dispositivi
  collegati*); quel dato macOS lo aggiorna una volta al minuto.
- **Aggiornamenti**: una volta al giorno l'app guarda su GitHub se c'è una versione nuova e
  mostra le novità; una freccia blu accanto all'icona avvisa quando ce n'è una. Con **Aggiorna
  da sola** nel menu installa senza chiedere, quando nessun agente lavora. È l'unica volta in
  cui si collega a internet, e non manda dati sugli agenti. Gli aggiornamenti li gestisce
  [Sparkle](https://sparkle-project.org) (MIT).
- **Schermo spento** 90 secondi dopo che tutti gli agenti hanno finito, oppure
  subito se ti allontani e non lavora nessuno.
- **Altri schermi**: senza OLED il nero usa comunque la retroilluminazione, quindi Screen
  Pill spegne il display e tiene sveglio il Mac finché gli agenti non finiscono (o la
  batteria scende sotto il 20%). Lo capisce da solo; per scegliere usa **Quando ti
  allontani** nel menu. Non è ancora stato provato su un Mac senza OLED.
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
- **Continua a coperchio chiuso** (sperimentale, spenta finché non la attivi dal menu): mentre gli
  agenti lavorano puoi chiudere il coperchio. Il Mac resta sveglio con lo schermo nero e
  si blocca appena lo riapri, e sui MacBook Pro con la mela luminosa la mela pulsa lentamente. Quando nessun
  agente è attivo la mela si spegne entro una decina di secondi, e un minuto dopo il Mac va in stop. Va in stop anche con la
  batteria sotto il 20%, se scalda troppo o dopo 8 ore. Non serve la password di amministratore.
- **Un agente aspetta te**: quando un agente si ferma per chiederti qualcosa diventa
  arancione nella barra dei menu, nell'isola e nella schermata nera. A coperchio chiuso
  la mela lampeggia invece di pulsare; scegli come dal menu (due lampi, veloce o tre
  lampi). Se non lavora nessun altro, dopo 10 minuti senza risposta il Mac va in stop.
  Claude Code lo segnala direttamente; per Codex e Droid si vedono solo le domande, non
  i permessi che Codex chiede per i comandi. Antigravity e Grok Build non sono coperti.
- **Monitor esterni**: lo stato resta sullo schermo OLED del Mac. Gli altri monitor diventano
  neri e, se accettano i comandi standard DDC/CI (solo Apple Silicon), scendono a luminosità
  zero finché non torni. Si disattiva da *Quando ti allontani*.
- **Coperchio chiuso con un monitor**: con *Continua a coperchio chiuso* attivo la mela pulsa e
  lampeggia anche qui, mentre lavori sul monitor. Il Mac non si blocca e lo stop lo decide macOS.
  La mela si spegne quando il monitor va a riposo, quindi se ti allontani *Automatico* mostra il
  nero sul monitor abbassato; se non si può abbassare, spegne il display e con lui la mela.
  Novità della 1.9: i lampi sono confermati a coperchio aperto, non ancora da chiuso.
- **Bip**: due note leggere suonano una volta quando un agente comincia ad aspettare te.
  Seguono il volume del Mac e si disattivano dal menu (*Bip quando un agente aspetta te*).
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
| Grok Build | `~/.grok/agent-host-daemon` (sessioni sul Mac) e `~/.grok/build-desktop/tracked-tasks.json` (bacheca attività) | la lista `TodoWrite` o le sotto-attività | apre Grok Build |

Un agente di Codex o Droid che non scrive niente da 15 minuti viene considerato fermo.
Grok Build dice quanti turni sono in corso ma non quali: risultano al lavoro le sessioni con
l'attività più recente. Le attività della sua bacheca contano solo mentre l'app è aperta.

Claude Code e Grok Build contano anche mentre aspettano un comando in background, come una
build o un rendering: Claude per un'ora al massimo, Grok finché il comando scrive (fino a 20
minuti di silenzio se la lista dei passi non è finita, altrimenti 5).

## Installazione

L'app gira da macOS 14.4 in poi. Per compilarla serve Xcode 27.3 o successivo,
perché l'attività nella Dynamic Island usa l'SDK di macOS 27.3.

```bash
git clone https://github.com/m-moschetta/screen-pill.git
cd screen-pill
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
- **La modalità a coperchio chiuso è sperimentale.** Finora è stata provata su un solo
  MacBook Pro, a batteria, fino a 4 minuti compreso lo stop finale. Durate di ore non sono
  ancora confermate, quindi le prime volte controlla il Mac. Da chiuso il Mac non è
  bloccato: si blocca appena lo riapri. Codex e Droid lo tengono sveglio fino a un'ora se
  un comando lungo non scrive niente.
- **Non mettere il Mac in borsa mentre lavora a coperchio chiuso**: resta acceso e
  scalda. Attaccare o staccare l'alimentatore a coperchio chiuso può comunque mandarlo in
  stop. Con un monitor esterno decide macOS, come al solito. Mentre gli agenti lavorano,
  scegliere Stop dal menu Apple può spegnere solo lo schermo.
- Coperchio e mela usano comandi di macOS non documentati: un aggiornamento può romperli.
  Se l'app si blocca, un piccolo processo di guardia rimette tutto a posto.
- Legge file interni di Claude, Codex, Droid, Antigravity e Grok Build e usa i link
  `claude://code/continue?session=…`, `codex://threads/…` e `factory-desktop://sessions/…`. Non sono interfacce
  documentate: un aggiornamento di quelle app può far sparire i loro agenti
  dalla schermata (il resto continua a funzionare).
- I watt di un agente sono solo quelli della CPU, per il suo processo e i comandi che lancia: la
  somma è sempre più bassa del consumo del Mac, che comprende schermo, GPU e tutto il resto. I
  comandi che durano pochi secondi sono in parte stimati. Le build di Xcode e i simulatori girano
  in processi di sistema e non vengono contati. Codex, Droid, Antigravity e Grok Build usano un
  processo comune: con più conversazioni al lavoro vedi il totale (*12 W in 3*). Sui Mac Intel i
  watt degli agenti non ci sono. I sensori del Mac non sono documentati da Apple.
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

Come si comandano coperchio e mela l'ha documentato
[LogoLight](https://github.com/Ark0N/LogoLight) (MIT), di Ark0N.

Progetto indipendente, non affiliato ad Anthropic.

## Licenza

MIT
