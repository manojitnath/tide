# Task 07: pause on lock, breaks inside a session, screen-edge glow

Three changes:
1. Locking the Mac, closing the lid or sleeping **pauses focus**. Only the Resume button starts it again. (A session left running overnight logged 12 hours.)
2. A **break can be taken in the middle of a session**: paused → break → back to the same session, or break → end the session.
3. The **edges of every screen glow** for a moment when a block ends (green) or a break ends (blue).

Mockups: `07-glow-break-light.png`, `07-glow-break-dark.png`. The source is `07-glow-break-mock.html`; copy sizes, icons and colours from there.

## Rules

- Keep every other timer rule as it is: Pomodoro blocks, Keep going, the questions, the Island, celebrations (`checkUnlocks`), the menu bar clock, saving, the `?demo` states.
- Use `src/tide.css` tokens. State colours stay page-local (`--amber`, `--blue`, `--green`).
- Never touch `~/Library/Application Support/Tide/`.
- One commit per step, with the message given.

## Step 1: pause focus when the Mac locks or sleeps

`src/main.swift`, in `applicationDidFinishLaunching`, observe:
- `DistributedNotificationCenter.default()`: `"com.apple.screenIsLocked"`.
- `NSWorkspace.shared.notificationCenter`: `willSleepNotification`, `screensDidSleepNotification`, `sessionDidResignActiveNotification` (fast user switching).

Each calls `web.evaluateJavaScript("window.lockPause && lockPause()")`. Nothing happens on unlock or wake.

`src/panel.html`:
- `window.lockPause = () => {...}`: if `S.status === 'running'`, call `pauseFocus()` and set `S.lockPaused = true` (saved in the state). Breaks keep running: they're time away anyway.
- **Backstop for missed events** (the page may be frozen before the notification arrives): keep `let lastTick = Date.now()` and in `tick()`, before anything else: if `S.status === 'running'` and `Date.now() - lastTick > 90 * 1000`, count only up to the last tick: `S.acc += Math.max(0, lastTick - S.segStart); S.status = 'paused'; S.lockPaused = true; saveState(); render();`. Then set `lastTick = Date.now()`. This must run before the Pomodoro "block done" check, so a sleeping Mac never finishes a block.
- Status line while `S.lockPaused` and paused: `Paused when the Mac locked` (amber, pulsing like other pauses). `resumeFocus()`, `endFocus()` and `beginFocus()` clear `S.lockPaused`.
- Add `?demo=locked` (paused with `lockPaused`).

Check:
- `panel.html?demo=locked` matches the "Locked Mac" panel in the mockup.
- In the browser console with a running session: `lockPause()` pauses it; Resume continues from the same time.
- Backstop: run a session, then in the console set `lastTick = Date.now() - 5 * 60 * 1000` and wait one tick. It pauses, and the focused time doesn't jump by 5 minutes.

Commit: "Pause focus when the Mac locks or sleeps"

## Step 2: breaks inside a session

A break taken from a paused session keeps that session open. New state field `S.inSession` (saved; `false` by default).

`src/panel.html`:
- `takeBreak()`: only when `S.status === 'paused'`. Keep `acc`, `carry`, `startedAt`, `blockMin`, `chained` as they are, set `S.inSession = true`, then start a break of `breakFor(S.mode === 'pomo' ? S.pomoMin : 0)` (5 minutes when counting up). Change `startBreak()` so it doesn't reset the session fields (it doesn't today; keep it that way).
- `backToFocus()`: from a break with `S.inSession`: `S.inSession = false; S.status = 'running'; S.segStart = Date.now(); saveState(); render();`. The break time counts as paused time in the log, like any pause.
- `endFocus()` from a break with `S.inSession` works as from paused (it already uses `elapsed()` and `carry`); clear `S.inSession` in it.
- `skipBreak()` and `beginFocus()` clear `S.inSession`.
- When an in-session break runs out (`tick()`): set `S.status = 'paused'` (not idle), keep the session, chime, and ask a new question `N.breakOver()`: title "Break over", text "23m focused so far." (`dur(elapsed() + S.carry)`), buttons **End focus** (`endsession`, secondary) and **Back to focus** (`resume`, primary). Handle both ids in `noticeAction` (`endFocus()` and `resumeFocus()`). The Island shows it like the other questions.
- At start-up (next to the "running → paused" restore): an expired break with `S.inSession` becomes `paused`, not `idle`.
- `statusLine()`: a break with `S.inSession` reads `Break · 23m focused`.
- Buttons in `render()` (the square buttons use the existing chip style; add a `cupBtn` icon from the mock):

| State | Main button | Square buttons, then bars |
|---|---|---|
| paused | play, **Resume** | cup, title "Take a break" (`takeBreak`); stop, "End focus" |
| break, `inSession` | play, **Back to focus** (`backToFocus`) | stop, "End focus" (`endFocus`) |
| break, not in a session | unchanged: Pause / Skip break | |
| breakPaused | unchanged | |

- `start()` (the ⌃⌥Space shortcut) on an in-session break calls `backToFocus`.
- Add `?demo=sessionbreak`.

Check:
- `?demo=paused` and `?demo=sessionbreak` match the mockup, light and dark; the panel row fits 320px.
- Start count up, pause, take a break, Back to focus: time continues from where it was. Again with End focus from the break: the topic question shows, and the saved session's paused time includes the break.
- Let an in-session break run out (shorten it in the console: `S.breakEnds = Date.now() + 3000`): the Break over question shows and the timer is paused.

Commit: "Breaks inside a session"

## Step 3: screen-edge glow

`src/panel.html`: send `native({type: 'glow', color: 'done'})` where a Pomodoro block finishes (next to its `chime()`), and `native({type: 'glow', color: 'focus'})` where a break runs out (both the normal and the in-session case). Not on manual ends or skips.

`src/main.swift`: handle `glow` with `flashEdges(color:)`:
- One window per `NSScreen.screens`: borderless `NSWindow(contentRect: screen.frame, ...)`, `isOpaque = false`, `backgroundColor = .clear`, `hasShadow = false`, `ignoresMouseEvents = true`, `level = .screenSaver`, `collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]`. It must never take focus or clicks.
- Content: a layer-backed view drawing an inner glow on all four edges: a 2pt border at 90% alpha plus four `CAGradientLayer`s, 70pt deep, from 55% alpha at the edge to clear. Colours: `done` = rgb(52, 199, 89), `focus` = rgb(31, 92, 242). Rebuild the layers for each screen's size.
- Animation: `alphaValue` 0 → 1 over 0.5 s, hold 1.6 s, 1 → 0 over 0.9 s, then `orderOut`. A new glow while one is showing restarts it. Keep the windows and reuse them.
- If `NSWorkspace.shared.accessibilityDisplayShouldReduceMotion` is on, skip the fades (show for 2 s).

Check (after `./build.sh --install`): restart with `--test-island done` doesn't glow (test questions don't), so test with a real 30-minute Pomodoro shortened in Web Inspector, or add a hidden `--test-glow done|focus` launch argument next to `--test-island` that calls `flashEdges`. Check on every connected screen, over a full-screen app, and that clicks pass through during the glow.

Commit: "Glow the screen edges when a block or break ends"

## Step 4: docs

- `CONTRIBUTING.md`, Timer rules: replace "There is no manual break…" with the in-session break rules and buttons; add the lock and sleep pause (and the 90-second backstop); add the glow (`glow` message, colours, timing) to "Page to app" and the Timer rules; add `?demo=locked` and `?demo=sessionbreak` to Testing, and `--test-glow` if added.
- `README.md`: mention the edge glow and that locking the Mac pauses focus.

Commit: "Docs: pause on lock, breaks in a session, edge glow"
