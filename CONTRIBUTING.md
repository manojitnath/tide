# Contributing to Tide

## Files

| Path | What it is |
|---|---|
| `src/panel.html` | The menu bar panel: timer, today's stats, and the end-of-session questions. Markup, styles and script in one file. |
| `src/dashboard.html` | The dashboard window: Stats, Sessions and Settings tabs. |
| `src/game.js` | The game rules (daily and category goals, streak, levels, badges and their coin pictures), shared by the panel and the dashboard. The app adds it to both pages; in a browser preview they load it themselves. |
| `src/island.html` | **The Island**: a card that drops from the notch at the top of the screen, blue in light mode and near-black in dark mode. It only displays what the panel sends and reports button presses back. |
| `src/tide.css` | The shared design tokens and `t-` part styles used by all three pages. The preview pages link it; the app injects it before the page's own style. `build.sh` copies it into the app. |
| `src/main.swift` | The native app: menu bar item, the panel window, the dashboard window, file storage, notifications, the global shortcut, open at login, the update check. |
| `src/AppIcon.icns` | The app icon, made by `docs/icon/make-icns.sh` from `docs/icon/icon.html`. |
| `build.sh` | Builds `build.noindex/Tide.app`, copying the pages, `game.js` and `tide.css` into it. `--install` copies it to `/Applications` and opens it; `--zip` makes the release zip. |
| `src/fonts/` | Manrope, the bundled font, and its licence. |
| `docs/screenshots/`, `docs/promo/` | README images, rendered from the pages' `?demo` modes, and the pages that build them. |

## How it fits together

- **The panel** is a borderless window with 20pt rounded corners (an `NSVisualEffectView` masked to the corners, with a `WKWebView` on top; the page paints its own background) placed under the menu bar item. It hides when it loses focus, like a menu, but is never closed, so the timer keeps running.
- **Keeping the hidden page alive:** WebKit suspends pages in hidden windows, which froze the timer. The app sets `inactiveSchedulingPolicy = .none`, holds a `ProcessInfo` activity against App Nap, and calls `tick()` every second as a backstop. Keep all three.
- **Questions** (block done, break done, the topic, what next) are built by the panel page (`present()`, the `N` object). With the panel open they show in it; when it closes, the app shows the same question in the Island (`notice` message), and the Island's answer comes back through `noticeAction(id, topic)`.
- **Both pages** are loaded with base URL `https://localhost/`, so the pages' storage stays in one place. The app injects `window.__NATIVE` and the saved files (`window.__STORE`) before the page's script runs; the dashboard also gets `window.__SETTINGS` and `window.__TAB`.
- **Page to app:** `window.webkit.messageHandlers.native.postMessage({type, ...})`. Types:
  - `store`: save a key to disk. Log saves are mirrored to the other page via `__syncLogs`.
  - `resize` (panel or Island height), `showPanel`, `hidePanel`, `clock` (menu bar text), `notice` (show or clear the Island), `edges` (`mode`: `flash`, `paused` or `off`), `notify`.
  - `openDashboard` (with a `tab`), `quit`, `copy`, `csv`.
  - Dashboard settings: `setLaunchAtLogin`, `chooseLogFolder`, `revealLogFolder`, `checkUpdates`; answered with `settingsChanged({...})`.
- **App to page:** `start()` (the ⌃⌥Space shortcut), `tick()`, `panelVisible()`, `noticeAction()`, `__syncLogs()`, `settingsChanged()`, `showTab()`.

## Timer rules

- Look: the panel is one compact card (320px, 20px corners): a 58px ring with a timer icon (a cup on a break) that fills as the block runs, the time beside it, and one status line under the time in the state's colour (amber when ready or paused, blue while focusing, green on a break; `--amber`, `--blue`, `--green`). Below is the button row. Light mode is a soft blue-grey, dark mode near-black. All text uses Manrope (`--font`), except the log folder path (system monospace). The streak and goal are not in the panel; they're in the dashboard's Progress tab and the celebrations.
- Game (`game.js`), all worked out from the log: the **streak** counts days that reach the daily goal (`goalMin`, 120 by default); vacation days (`vacation` date ranges) are skipped, and today can still be closed. **Levels**: 1 XP per focused minute, level n needs 150·(n−1)² XP. **Badges**: focus hours (10 to 1,000), best streak (7 to 365) and specials; a new one, a new level or a reached goal shows in the Island once nothing else is asked (`checkUnlocks`, remembered in the state as `badgesSeen`, `levelSeen`, `goalSeen`).
- **Categories** are in `tide.game` as `categories` (`{id, name, color, goalMin, per}`, where `per` is `'day'` or `'week'`) and `topicCats` (`{topicKey: [categoryId]}`, keyed by `Game.topicKey`). `Game.categoryProgress(logs, g, now)` counts a session toward every category its topic belongs to, by start time: daily goals count today, weekly goals count from Monday. `Game.PALETTE` (in `game.js`) holds the shared 10 colours for topics and categories. Category chips appear only in the panel's end-of-session question; answering from the Island saves the topic but leaves `topicCats` unchanged.
- macOS notifications (the idle nudge, update notices) stay quiet from 10 PM to 5 AM (`quietHours`); a manual Check for Updates still answers.
- Sessions can be edited in the dashboard (`openEdit`): topic, start and end (end before start means past midnight) and focus time, which can't be longer than the session. Moving the times keeps the paused minutes the same. Saving shows a toast with Undo. **+ Add session** opens the same dialog with a date field, set to the last hour; future sessions are refused.
- Clicking the time cycles count up → Pomodoro 30 → 60 → 90. Breaks: 5, 15 and 20 minutes (`BREAK_FOR`); a break started from count up is 5 minutes. Naming: **the Island** is the card that drops from the notch; **notifications** are macOS's own (the idle nudge, updates).
- Buttons by state: idle *Clock in*; focusing *Pause*; paused *Resume, End focus*; break *Pause, Skip break*; break paused *Resume, Start focus*. There is no manual break: breaks aren't logged, so ending focus and starting again later does the same. A break is only offered after a finished Pomodoro block.
- The button row (`#actions`): the main action is a wide blue button with an icon; a second action is a 48px square icon button (with a tooltip); the last square button (bars) opens the dashboard. Question buttons still sit side by side (`.duo`).
- Short notes ("Under 1 min, so not logged.") replace the status line under the time for a few seconds (`say()`). When ready, the status line shows the greeting and today's focus. Settings, Theme and Quit are in the `···` menu at the top right of the panel. Theme cycles Match the Mac → Light → Dark; the app saves it (`theme` in UserDefaults) and sets `NSApp.appearance`, so every window follows.
- A finished block asks *Log it / Keep going*. Log it asks the topic, then *Take break / Start Focus*. Keep going adds a 30-minute block, logged as one session with the first; ending it early asks *Log it / Keep going* again.
- Ending a Pomodoro early isn't logged; count-up under a minute isn't logged; breaks aren't logged. A finished break asks *Start Focus / +5 min*.
- A session running when the app quits comes back paused, counting time up to the last save.
- **Locking the Mac, closing the lid, sleeping or switching user pauses focus** (`lockPause()` in the panel, called by the app). The status line reads *Paused when the Mac locked*; only Resume starts it again, and unlocking or waking does nothing. Breaks keep running: they're time away anyway. If the notice is missed because the page froze first, a tick more than 90 seconds after the last one counts only up to that tick and pauses, so a sleeping Mac never counts as focus and never finishes a block. `resumeFocus()`, `endFocus()` and `beginFocus()` clear `lockPaused`.
- **Screen edges:** every screen gets a blue flash at the edges (a 2pt border and a 55%-to-clear glow, 70pt deep) for about 3 seconds when a block starts (Clock in, Start focus, the shortcut, the nudge's Let's start, Keep going) and when one ends (a finished Pomodoro block, next to the chime, or a count-up long enough to log). While focus is paused, by the button or by a lock, the edges stay amber until Resume or End focus. The overlays ignore clicks, never take focus, and sit over full-screen apps on every space; Reduce Motion skips the fades.
- After 30 minutes idle (no timer, no break, no open question) the panel sends a `nudge`; the app posts a notification in the `NUDGE` category, whose **Let's start** action calls `startCountUp()`. It repeats every 30 minutes while idle.

## Design

- `src/tide.css` holds the shared design tokens and the `t-` parts. The preview pages link it; the app injects it before the page's own style, and `build.sh` copies it into the app.
- All text is Manrope, in weights 580, 600, 700 and 800. Light and dark mode follow `prefers-color-scheme`. The type scale:

| Token | px | Use |
|---|---:|---|
| `--text-display` | 52 | panel timer |
| `--text-display-sm` | 44 | long timer |
| `--text-metric-lg` | 40 | level |
| `--text-metric` | 34 | dashboard stat |
| `--text-title` | 30 | page title |
| `--text-metric-sm` | 26 | dashboard values |
| `--text-heading` | 18 | card, dialog and Island titles |
| `--text-subheading` | 16 | question title and buttons |
| `--text-lede` | 15 | Island input and buttons |
| `--text-body-lg` | 14 | inputs and the panel's status line |
| `--text-body` | 13 | body text |
| `--text-small` | 12 | secondary text |
| `--text-caption` | 11 | labels |
| `--text-micro` | 10 | badges |

- Spacing uses `--space-1` to `--space-13`: 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 24, 32 and 40px.
- Corners use `--radius-sm` 6, `--radius-md` 10, `--radius-card` 14, `--radius-lg` 16, `--radius-xl` 20, `--radius-2xl` 24, `--radius-pill` 99 and `--radius-round` 50%.
- Shared parts: `t-title`, `t-heading`, `t-body`, `t-small`, `t-caption`, `t-muted`; `t-card` and `t-panel-card`; `t-btn` and `t-primary`; `t-field`; `t-chip`; `t-switch`; `t-seg`; `t-toast`.
- Use a token or a shared part; don't type sizes.
- Page-local on purpose: the panel's 20px cards and 12px card gaps, the dashboard's 14px cards, the Island's 24px card and blue (`#1f5cf2`) / near-black (`#1c1c1c`) colours, and the panel's compact category chips. The dashboard's Settings chips are sized for the wide page; the 320px panel keeps its smaller chips.
- Manrope is bundled (`src/fonts/Manrope.ttf`, SIL Open Font License in `src/fonts/OFL.txt`, shipped with the app as `Manrope-OFL.txt`). Pages are loaded from a web address and can't read files, so the app adds the font as data at page start (`fontScript` in `main.swift`); the pages' own `@font-face` ("Manrope Preview") is only for the browser preview. Keep the panel short: it should fit under the menu bar on a small laptop screen.
- Show a mockup (a PNG rendered with headless Chrome) before building a new screen.

## Testing

- Browser previews: `python3 -m http.server 8765 --directory src`, then:
  - `panel.html?demo` (focusing), `?demo=idle`, `?demo=paused`, `?demo=locked`, `?demo=break`, `?demo=done`, `?demo=topic`
  - `dashboard.html?demo&tab=progress`
  - `island.html?demo=break`, `?demo=done`, `?demo=topic`, `?demo=bed`
- The real Island, without a real session: restart the app with a test question. It waits for the old copy to exit and retries `open`, which fails with error -600 while macOS is still closing the app. Any button just closes the Island; nothing is logged and the timer isn't touched.
  ```bash
  osascript -e 'quit app "Tide"'; while pgrep -xq "Tide"; do sleep 0.2; done; until open -a "Tide" --args --test-island done 2>/dev/null; do sleep 0.5; done    # or break, topic, badge
  ```
  - `dashboard.html?demo` (two weeks of sample sessions), `&tab=sessions`, `&tab=settings`
- Screen edges without a session: `open -a "Tide" --args --test-edges flash` (or `paused`, which shows for 5 seconds, then goes). They show on every screen, also over a full-screen app, and clicks pass through.
- In a browser, data is kept in localStorage, not in your real log.
- After `./build.sh --install`, check the real app: the panel opens from the menu bar, a session logs, and the timer keeps running with the panel closed.
- README images: serve the project root (`python3 -m http.server 8765`) and render with headless Chrome.
  - Screenshots go through `docs/promo/shot.html`, which shows one demo page at a set size. For example:

    ```bash
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --hide-scrollbars --force-device-scale-factor=2 --blink-settings=preferredColorScheme=1 --window-size=380,560 --screenshot=docs/screenshots/panel-focus.png "http://127.0.0.1:8765/docs/promo/shot.html?w=380&h=560&src=..%2F..%2Fsrc%2Fpanel.html%3Fdemo%3Dfocus"
    ```

    `preferredColorScheme=0` gives dark mode.
  - The feature image at the top is `docs/promo/features.html` (1800 × 1560, 2x) saved as `docs/promo/tide-features.png`; `docs/promo/promo.html` is the MacBook showcase.
