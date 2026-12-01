# Task 07: pause on lock, coloured screen edges

Two changes, and nothing about breaks:
1. Locking the Mac, closing the lid or sleeping **pauses focus**. Only the Resume button starts it again. (A session left running overnight logged 12 hours.)
2. The **edges of every screen flash blue** for a couple of seconds when a block starts, and again when it ends. The end already plays the chime; keep it.
3. While focus is **paused** (by the button or by a lock), the edges **stay amber** until Resume or End focus.

Mockups: `07-light.png`, `07-dark.png`. The source is `07-mock.html`; copy sizes and colours from there.

## Rules

- Keep every other timer rule as it is: Pomodoro blocks, Keep going, the existing breaks after a block, the questions, the Island, celebrations (`checkUnlocks`), the chime, the menu bar clock, saving, the `?demo` states.
- No new break features.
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

## Step 2: coloured screen edges

`src/main.swift`: `setEdges(mode:)`, with three modes: `flash`, `paused` and `off`.
- One overlay window per `NSScreen.screens`: borderless `NSWindow(contentRect: screen.frame, ...)`, `isOpaque = false`, `backgroundColor = .clear`, `hasShadow = false`, `ignoresMouseEvents = true`, `level = .screenSaver`, `collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]`. It never takes focus or clicks. Keep the windows and reuse them; rebuild them when screens change (`NSApplication.didChangeScreenParametersNotification`).
- Drawing: a layer-backed view with an inner glow on all four edges: a 2pt border at 90% alpha plus four `CAGradientLayer`s, 70pt deep, from 55% alpha at the edge to clear. Colours: `flash` = rgb(31, 92, 242), the app blue; `paused` = rgb(245, 176, 40), amber.
- `flash`: blue, `alphaValue` 0 → 1 over 0.5 s, hold 1.6 s, 1 → 0 over 0.9 s. A new flash while one is showing restarts it. After it, go back to the steady mode (amber if paused, else hidden).
- `paused`: amber, fade in over 0.5 s and **stay** until the mode changes. This is the steady mode.
- `off`: fade out over 0.5 s, then `orderOut`. This is the steady mode.
- With `NSWorkspace.shared.accessibilityDisplayShouldReduceMotion` on, skip the fades (the flash shows for 2 s).
- Handle a page message `{type: 'edges', mode}` by calling `setEdges(mode:)`.
- Add a hidden launch argument `--test-edges flash|paused` next to `--test-island` (for `paused`, show it for 5 s, then `off`).

`src/panel.html`:
- **Paused**: in `render()`, send `native({type: 'edges', mode: S.status === 'paused' ? 'paused' : 'off'})`, only when that value changes from the last one sent (and once at page start, so a session restored paused shows amber). This covers Pause, the lock pause, Resume, End focus and the app restarting.
- **Flash**: send `native({type: 'edges', mode: 'flash'})`:
  - **Block starts**: in `beginFocus()` (Clock in, Start focus, the shortcut, the nudge's Let's start) and in `keepGoing()`. Not on Resume.
  - **Block ends**: where a Pomodoro block finishes in `tick()`, next to the `chime()` that's already there. Also when a count-up session is ended with End focus and is long enough to log (the branch that asks the topic). Not on ending a Pomodoro early, and not after a pause on lock.

Check (after `./build.sh --install`):
- `--test-edges flash` and `--test-edges paused` show on every connected screen, also over a full-screen app, and clicks pass through while it shows.
- Clock in → flash. A Pomodoro block running out (shorten it in Web Inspector: `S.blockMin = 1`) → flash and chime. Count up for over a minute, End focus → flash. Pause → amber edges stay; Resume → they go, with no flash. Paused, then End focus → amber goes. Lock the Mac while focusing, unlock → amber edges and "Paused when the Mac locked".

Commit: "Screen edges: blue flash on block start and end, amber while paused"

## Step 3: docs

- `CONTRIBUTING.md`, Timer rules: add the lock and sleep pause (with the 90-second backstop) and the screen edges (blue flash when a block starts and ends, amber while paused). Add `edges` to "Page to app". Add `?demo=locked` and `--test-edges flash|paused` to Testing.
- `README.md`: mention the screen edges (blue flash, amber while paused) and that locking the Mac pauses focus.

Commit: "Docs: pause on lock, coloured screen edges"
