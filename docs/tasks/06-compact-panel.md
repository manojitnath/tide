# Task 06: a compact menu bar panel

The panel becomes one small card, like a clock-in widget. On the left there's a round icon whose ring fills as the block runs. Beside it are the big time and one coloured line of status. Below them sit a wide main button and a square bars button that opens the dashboard. The streak, the daily goal and the greeting card leave the panel. They stay in the dashboard's Progress tab.

Mockups: `06-compact-panel-light.png`, `06-compact-panel-dark.png`. The source is `06-compact-panel-mock.html`; copy its sizes and colours from there.

## Rules

- Only `src/panel.html` changes, plus the docs in Step 3. `game.js`, the dashboard, the Island and `main.swift` stay as they are.
- Keep every timer rule exactly as it is: start, pause, resume, end, breaks, keep going, the questions, the Island, badge, level and goal celebrations (`checkUnlocks`), sounds, the Space key, Escape, the menu bar clock text, `resize`, saving and the `?demo` states.
- Use `src/tide.css` tokens for sizes, spacing, corners and type. The state colours are page-local, as in the mock: `--amber`, `--blue`, `--green` with light and dark values.
- Never touch `~/Library/Application Support/Tide/`.
- One commit per step, with the message given.

## Step 1: the new layout

Remove:
- The greeting block (`.greet`, `#hello`, `#helloSub`). Move the menu (see below).
- The clock card: `.timecard`, `.head`, `.state` (the pill), the streak chip `.fchip`, `#progWrap`, `.prog` and `.progmeta`, plus their light-mode overrides and the corner rings.
- The streak and goal card: `.today`, `.trow`, `.wk`, `.goalrow`, `.gbar`, and the `CHECK` constant if nothing else uses it.
- In `renderStats()`: the streak, week and goal lines. Keep the function only if the status line needs it (below); otherwise delete it and its calls.

Add, in this order inside `.panel` (320px wide, `--space-7` padding and gap, same panel background and corners as now):
1. **Top row**: a 58px round glyph and a text block.
   - The glyph is a 4px ring track (`--ring`) plus a progress arc in the state colour, filled to the same `p` that drives the old progress bar (empty when ready). In the middle is a 26px icon: a timer while focusing, ready or paused, and a cup on a break. The SVGs are in the mock.
   - The time is `#time`, the same button as now: `--text-metric-lg`, semibold, tabular numbers. Clicking it when ready still switches the mode. Keep the `.long` class for times with hours, at `--text-metric`.
   - The status line is `#sub`: `--text-body-lg`, semibold, in the state colour, one line, with an ellipsis if it's too long.
2. **Menu**: the `···` button sits at the top right of the panel, without a round chip behind it, in `--muted` (`--ink` on hover). It opens the same drop-down list as now. Remove **Dashboard** from the list, because the bars button does that now. Theme, Settings and Quit stay.
3. **Button row** (`#actions`), `--space-4` gap, 42px tall, `--radius-md` corners:
   - The main button fills the row: the current blue primary style, with an icon and its label.
   - If the state has a second action, it becomes a 48px square button with only an icon, a `title` and an `aria-label`.
   - The last button is always a 48px square bars button (`#openLog`, the same icon). It opens the dashboard on the stats tab (`openDashboard`, `tab: 'stats'`). Square buttons use the chip look (`--shadow-chip` on a light or dark gradient, as in the mock).
4. The question card (`#ask`) stays below, unchanged.

Buttons per state, with the same actions as now:

| State | Main button | Square button |
|---|---|---|
| idle | clock icon, **Clock in** (`beginFocus`) | none |
| running | pause icon, **Pause** | none |
| paused | play icon, **Resume** | stop icon, title "End focus" |
| break | pause icon, **Pause** | skip icon, title "Skip break" |
| breakPaused | play icon, **Resume** | clock icon, title "Start focus" |

The status line and colour per state:

| State | `#sub` | Colour |
|---|---|---|
| idle | `Good evening · 1h 30m today` (`Game.greeting('', now)` plus today's focus from `Game.streak(...).today`). If nothing is focused yet: `Good evening · Pomodoro 60 min`, or `· Count up` | amber |
| running, Pomodoro | `Focus · ends 5:38 PM` (`Keep going · ends …` when chained) | blue |
| running, count up | `Focus · started 4:38 PM` | blue |
| paused | `Paused · 23m in` (time focused so far, including `carry`) | amber |
| break | `Break · ends 5:50 PM` | green |
| breakPaused | `Break paused` | green |

- Notes from `say()` replace the `#sub` text for their few seconds, in `--ink`, and then the status comes back. Rewrite `renderMsg()` for that.
- The paused and break-paused pulse moves from the pill to `#sub`.
- The ring and the status update in `renderClock()`/`render()` where the old bar and texts did.

Check:
- `grep -n -i "streak\|fchip\|goalBar\|timecard\|progmeta\|tStreak" src/panel.html` only finds the `checkUnlocks` celebration text and `Game.streak` calls.
- `panel.html?demo`, `?demo=idle`, `?demo=paused`, `?demo=break`, `?demo=done` and `?demo=topic` match the mockup in light and dark, with no console errors.
- The menu opens and closes, the theme cycles, and Escape closes the menu.

Commit: "Compact panel: clock-in card, no streak"

## Step 2: the built app

`./build.sh --install`, then check:
- The panel opens at the new, shorter height (the `resize` message), with no empty space below.
- Clock in, pause, resume and end a short session. The topic question shows and the session is logged.
- The bars button opens the dashboard on Progress or Stats.

Fix anything found, and commit only if code changed: "Compact panel: fixes from the app"

## Step 3: docs

- `CLAUDE.md`: the owner rule becomes "Game features stay quiet (a daily goal, streak, levels, badges), shown in the Progress tab and in short celebrations."
- `CONTRIBUTING.md`: rewrite the panel look line (the clock card, pill, rings and streak chip) and the menu line (Dashboard is now the bars button, and the menu has Theme, Settings and Quit) to describe the new card. Keep the `say()` note: it now replaces the status line.
- `README.md`: update the panel screenshot alt text. Re-take `docs/screenshots/panel-focus.png`, `panel-paused.png`, `panel-break.png` and `panel-topic.png` from `?demo` states at the same size as before.

Commit: "Docs: the compact panel"
