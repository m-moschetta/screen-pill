# Schermo Agenti

Un salvaschermo nero per i Mac con display OLED, pensato per chi lascia lavorare
gli agenti di [Claude Code](https://claude.com/claude-code) mentre si allontana.

Mentre un agente lavora, il Mac resta sveglio. Il guaio è che spesso resta acceso
anche lo schermo, e senza salvaschermo. Su un OLED il nero significa pixel spenti:
Schermo Agenti copre lo schermo di nero e mostra soltanto, in grigio tenue, a che
punto è ogni agente. Quando hanno finito tutti, spegne lo schermo e il Mac torna
a dormire da solo.

## Cosa fa

- **Schermata nera dopo 90 secondi senza toccare nulla**, se almeno un agente è al
  lavoro: ora, numero di agenti al lavoro e, per ognuno, avanzamento (▰▰▱ 2/3),
  passo in corso e da quanto tempo lavora. Il testo si sposta ogni minuto per non
  segnare il pannello. Basta toccare mouse o tastiera per chiuderla.
- **Schermo spento** 90 secondi dopo che tutti gli agenti hanno finito, oppure
  subito se ti allontani e non lavora nessuno.
- **Rispetta i video**: se un'altra app tiene acceso lo schermo per un motivo
  legittimo (un video in riproduzione), non interviene.
- **Icona nella barra dei menu**: `● 2` quando due agenti lavorano, `○` quando non
  lavora nessuno. Il menu elenca le sessioni con il passo in corso; clicca una
  sessione per aprirla nell'app Claude.

Gli agenti sono le sessioni di Claude Code sul Mac (app desktop e terminale).
L'avanzamento è la lista di attività che l'app Claude mostra sotto i messaggi.

## Installazione

Serve macOS 14.4 o successivo e gli strumenti da riga di comando di Xcode
(`xcode-select --install`).

```bash
git clone https://github.com/m-moschetta/schermo-agenti.git
cd schermo-agenti
./install.sh
```

`install.sh` compila l'app e la fa partire a ogni login. Per cambiare i tempi:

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

```bash
./bin/schermo-agenti --status            # stato degli agenti nel terminale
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
- Legge file interni dell'app Claude (`~/.claude/sessions/*.json` e i transcript in
  `~/.claude/projects/`) e usa il suo link `claude://code/continue?session=…`.
  Non sono interfacce documentate: un aggiornamento di Claude può romperle.
- Sui MacBook con la tacca, se la barra dei menu è piena l'icona può finire sotto
  la tacca. Al primo avvio chiede una posizione vicino all'orologio; spostala con
  ⌘ + trascina.

Progetto indipendente, non affiliato ad Anthropic.

## Licenza

MIT
