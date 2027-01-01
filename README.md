# Screen Pill

English · [Italiano](README.it.md)

A black screensaver for Macs with an OLED display, made for people who leave their
AI agents (Claude Code, Codex, Droid, Antigravity, Grok Build) working while they
step away. Up to version 1.2 it was called **Schermo Agenti**.

While an agent works, the Mac stays awake. The trouble is that the screen often stays
on too, with no screensaver. On an OLED, black means pixels that are off: Screen Pill
covers the screen in black and shows only, in dim grey, how far along each agent is.
When they are all done, it turns the screen off and the Mac goes to sleep on its own.

## Download

[Download Screen Pill for Mac](https://github.com/m-moschetta/screen-pill/releases/latest/download/ScreenPill.zip)

The app is universal (Apple silicon and Intel) and needs macOS 14.4 or later.

Or install it with [Homebrew](https://brew.sh):

```bash
brew install --cask m-moschetta/tap/screen-pill
```

If you downloaded the ZIP:

1. Unzip it and drag **Screen Pill** to **Applications**.
2. Open it. It is signed with a Developer ID (THINKING SRL) and notarized by Apple.

If you had Schermo Agenti, quit it and move it to the Trash before opening Screen Pill: your settings are kept.

The first time it runs, the app adds itself to your login items. To remove it, untick **Open at login** in the menu bar icon's menu.

The app speaks Italian if that is your Mac's first language, and English otherwise. To change it for this app only: System Settings → General → Language & Region → Applications.

If you would rather build from source, use `./install.sh` instead of the download.

## What it does

- **Black screen after 90 seconds of no input**, if at least one agent is working:
  the time, the battery, how many agents are working and, for each one, progress (▰▰▱ 2/3), the
  current step and how long it has been running. The text moves every minute so it
  does not mark the panel. Touch the mouse or keyboard to close it.
- **Power**: the menu, the island's list and the black screen show how many watts the Mac is
  using and where the charger's watts go (*The charger gives 67 W (94 max): 19 to the Mac, 48 to
  the battery*), so you know whether the battery is really charging. If the charger isn't enough it turns orange: *plugged in but draining, −22 W*. Each
  working agent shows its own watts. All are averages over the last minute. If the Mac powers a
  phone or a drive over USB-C, you also see how much it takes (*5 W of it for connected
  devices*); macOS updates that figure once a minute.
- **Updates**: once a day the app checks GitHub for a new version and shows what changed; a blue
  arrow next to the icon tells you when there is one. With **Update automatically** in the menu
  it installs without asking, when no agent is working. This is the only time it goes online,
  and it sends nothing about your agents. Updates are handled by
  [Sparkle](https://sparkle-project.org) (MIT).
- **Screen off** 90 seconds after every agent has finished, or right away if you step
  away and nothing is working.
- **Other displays**: without an OLED, black still uses the backlight, so Screen Pill
  turns the display off instead and keeps the Mac awake until the agents finish (or the
  battery drops below 20%). It works this out by itself; to choose, use **When you step
  away** in the menu. This has not been tried on a Mac without an OLED yet.
- **Leaves videos alone**: if another app keeps the screen on for a good reason (a
  video playing), it does not step in.
- **How much time you have**: a pomodoro-style countdown estimates how long until the
  first agent finishes, so how long you have for something else. It is shown large,
  with a ring, on the black screen, and next to the menu bar icon (`● 2  12′`). The
  estimate comes from the pace so far: time elapsed divided by steps completed (the
  current one counts as half), times the steps left. It appears after the first
  completed step, and only for agents that have a list of steps.
- **Dynamic Island**: on Macs with a camera cutout, a black island comes out when an
  agent starts working, with how many are working and how long until the first one
  finishes. Hover over it to open the list; click a row to open that conversation.
  When they are all done, it goes back in. Turn it off in the menu with **Show in the
  Dynamic Island**. From macOS 27.3, on Apple silicon, the closed island is a system
  Live Activity: if music is playing too, macOS decides how to show them together.
- **Keep working with the lid closed** (experimental, off until you turn it on in the menu): while
  agents work you can close the lid. The Mac stays awake with a black screen and locks
  as you open it again, and on MacBook Pros with an illuminated Apple logo the logo
  slowly pulses. When no agent is active the logo goes dark within about 10 seconds, and the Mac goes to sleep a minute later. It also sleeps on battery below
  20%, if it gets too hot, or after 8 hours. No administrator password needed.
- **An agent needs you**: when an agent stops to ask you something, it turns orange in
  the menu bar, the island and the black screen. With the lid closed, the logo blinks
  instead of pulsing; choose how in the menu (two flashes, fast, or three flashes). If
  nothing else is working, the Mac sleeps after 10 minutes without an answer.
  Claude Code reports it directly; for Codex and Droid only their questions are seen, not
  Codex's requests to approve a command. Antigravity and Grok Build are not covered.
- **External monitors**: the status stays on the Mac's own OLED screen. The other monitors go
  black and, if they accept standard DDC/CI commands (Apple silicon only), drop to zero
  brightness until you come back. Turn it off under *When you step away*.
- **Lid closed with a monitor**: with *Keep working with the lid closed* on, the logo pulses and
  blinks here too, while you work on the monitor. The Mac isn't locked and macOS handles sleep.
  The logo goes dark whenever the monitor sleeps, so when you step away *Automatic* shows black
  on a dimmed monitor; if it can't be dimmed, the display turns off and the logo with it.
  New in 1.9: the blinking is confirmed with the lid open, not yet with it closed.
- **Beep**: two soft notes play once when an agent starts waiting for you. They follow the
  Mac's volume, and you can turn them off from the menu (*Beep when an agent needs you*).
- **Menu bar icon**: `● 2` when two agents are working, `○` when none are. The menu
  lists the sessions with their current step; click one to open it.

The agents it reads, all locally:

| Agent | From | Progress | Click in the menu |
|---|---|---|---|
| Claude Code (app and terminal) | `~/.claude/sessions`, transcripts in `~/.claude/projects` | the task list under the messages | opens that session |
| Codex | `~/.codex/sessions` | its step plan (`update_plan`) | opens the conversation (`codex://threads/…`) |
| Droid (Factory) | `~/.factory/sessions` | the `TodoWrite` list | opens the session (`factory-desktop://sessions/…`) |
| Antigravity | `~/.gemini/antigravity/conversation_summaries.db` | the agent's `task.md`, otherwise the steps taken | opens Antigravity |
| Grok Build | `~/.grok/agent-host-daemon` (sessions on this Mac) and `~/.grok/build-desktop/tracked-tasks.json` (task board) | the `TodoWrite` list or the subtasks | opens Grok Build |

A Codex or Droid agent that has written nothing for 15 minutes is treated as stopped.
Grok Build says how many turns are
running but not which ones, so the most recently active sessions are shown as working.
Tasks on its board only count while the app is open.

Claude Code and Grok Build also count while they wait for a background command, such as a
build or a render: Claude for up to an hour, Grok while the command keeps writing (up to
20 minutes of silence if its to-do list is unfinished, 5 otherwise).

## Build and install

The app runs on macOS 14.4 or later. Building it takes Xcode 27.3 or later, because
the Dynamic Island activity uses the macOS 27.3 SDK.

```bash
git clone https://github.com/m-moschetta/screen-pill.git
cd screen-pill
./install.sh
```

`install.sh` builds the app, puts it in **Applications** and starts it; from then on it
opens at every login. If you had installed version 1.1 or earlier this way, it removes
the old LaunchAgent. To change the timings (they are saved):

```bash
./install.sh --idle 120 --off-after 60
```

| Option | Default | Meaning |
|---|---|---|
| `--idle SEC` | 90 | seconds of no input before it steps in |
| `--off-after SEC` | 90 | once every agent has stopped, turn the screen off after SEC |
| `--ignore A,B` | Antigravity | apps whose hold on the screen should be ignored |

To uninstall:

```bash
./uninstall.sh
```

The log is in `~/Library/Logs/schermo-agenti.log`. Code comments are in Italian.

### Try it without installing

First `mkdir -p bin && swiftc -O *.swift estensione/Attributi.swift -o bin/schermo-agenti`, then:

```bash
./bin/schermo-agenti --status            # agent status and estimate, in the terminal
./bin/schermo-agenti --status --links    # plus the link that opens each session
./bin/schermo-agenti --menu              # the menu, as text
./bin/schermo-agenti --snapshot out.png  # the black screen, as an image
./bin/schermo-agenti --preview           # the black screen, right now
```

Add `-AppleLanguages "(it)"` or `"(en)"` to try a language.

## Why the Mac would not sleep

Check what is keeping what awake:

```bash
pmset -g assertions
```

The Claude app only keeps the **system** awake (`NoIdleSleepAssertion`), not the
screen. But if another app keeps the **screen** on (`NoDisplaySleepAssertion`), macOS
starts neither the screensaver nor sleep, because the system does not sleep while the
screen is on. In our case it was Antigravity, for days on end: that is why it is in the
`--ignore` list by default.

## Limits

- **The black screen does not lock the Mac**: it does not ask for your password when
  you come back. It asks again once the screen has really turned off.
- **The lid mode is experimental.** So far it has only been tried on one MacBook Pro, on
  battery, for up to 4 minutes including the sleep at the end. Runs of hours are not
  confirmed yet, so check on the Mac the first times. While the lid is closed the Mac isn't locked; it locks
  as you open it. Codex and Droid keep it awake for up to an hour while a long command
  writes nothing.
- **Don't put the Mac in a bag while it works with the lid closed**: it stays on and
  gets warm. Connecting or disconnecting the charger with the lid closed can still put it
  to sleep. With an external display, macOS decides, as usual. While agents work,
  choosing Sleep from the Apple menu may only turn the screen off.
- Lid and logo use undocumented macOS commands, so a macOS update can break them. If the
  app crashes, a small helper process puts everything back.
- It reads internal files of Claude, Codex, Droid, Antigravity and Grok Build, and uses
  the links `claude://code/continue?session=…`, `codex://threads/…` and
  `factory-desktop://sessions/…`. None of these are documented interfaces: an update to
  one of those apps can make its agents disappear from the screen (the rest keeps
  working).
- An agent's watts are CPU only, for its process and the commands it runs: they always add up to
  less than what the Mac uses, which includes the display, the GPU and everything else. Commands
  that last a few seconds are partly estimated. Xcode builds and simulators run in system
  processes and are not counted. Codex, Droid, Antigravity and Grok Build share one process: with
  several conversations working you see the total (*12 W across 3*). Intel Macs don't show watts
  per agent. Apple does not document the Mac's sensors.
- The time estimate is an average: if one step is much longer than the others (a build,
  some tests), it is too low until that step finishes.
- The Dynamic Island has room for few activities. If it is already taken, for example
  by a playing video and another system activity, macOS may not show the agents' one.
  The list on hover still works, and the count stays in the menu bar.
- The app draws the list you see on hover, because system activities only open with a
  click. Before macOS 27.3 and on Intel Macs the app draws the closed island too, and it
  can overlap system activities.
- The island can cover the menu items closest to the cutout.
- On MacBooks with a notch, if the menu bar is full the icon can end up under the notch.
  The first time it runs it asks for a spot near the clock; move it with ⌘ + drag.

How the lid and the logo are controlled was documented by
[LogoLight](https://github.com/Ark0N/LogoLight) (MIT), by Ark0N.

An independent project, not affiliated with Anthropic.

## License

MIT
