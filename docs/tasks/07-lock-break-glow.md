# Task 07: pause on lock, breaks inside a session, screen-edge glow

Three changes:
1. Locking the Mac, closing the lid or sleeping **pauses focus**. Only the Resume button starts it again. (A session left running overnight logged 12 hours.)
2. A **break can be taken in the middle of a session** (paused → break → back to the same session, or end it), and **a break locks the screen**. Unlocking early asks, in the Island, whether to end the break or continue it (which locks again). Breaks are still not logged.
3. **Screen edges**: blue the whole time you're on a break (while unlocked), nothing while focusing, a short green flash when a block ends.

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

A break taken from a paused session keeps that session open. New state field `S.inSession` (saved; `false` by default). Breaks are still not logged; the break time simply counts as paused time of the session.

`src/panel.html`:
- `takeBreak()`: only when `S.status === 'paused'`. Keep `acc`, `carry`, `startedAt`, `blockMin`, `chained` as they are, set `S.inSession = true`, then `startBreak(breakFor(S.mode === 'pomo' ? S.pomoMin : 0))` (5 minutes when counting up). `startBreak()` must not reset the session fields (it doesn't today).
- `backToFocus()`: from a break with `S.inSession`: `S.inSession = false; S.status = 'running'; S.segStart = Date.now(); S.lockPaused = false; saveState(); render();`.
- `endFocus()` from a break with `S.inSession` works as from paused (it already uses `elapsed()` and `carry`); clear `S.inSession` in it.
- `skipBreak()` and `beginFocus()` clear `S.inSession`.
- When an in-session break runs out (`tick()`): `S.status = 'paused'` (not idle), keep the session, chime, and ask a new question `N.breakOver()`: title "Break over", text "23m focused so far." (`dur(elapsed() + S.carry)`), buttons **End focus** (`endsession`, secondary) and **Back to focus** (`resume`, primary). Handle both ids in `noticeAction` (`endFocus()` and `resumeFocus()`). The Island shows it like the other questions.
- At start-up (next to the "running → paused" restore): an expired break with `S.inSession` becomes `paused`, not `idle`.
- `statusLine()`: a break with `S.inSession` reads `Break · 23m focused`.
- Buttons in `render()` (the square buttons use the existing chip style; add the `cupBtn` icon from the mock):

| State | Main button | Square buttons, then bars |
|---|---|---|
| paused | play, **Resume** | cup, title "Take a break" (`takeBreak`); stop, "End focus" |
| break, `inSession` | play, **Back to focus** (`backToFocus`) | stop, "End focus" (`endFocus`) |
| break, not in a session | unchanged: Pause / Skip break | |
| breakPaused | unchanged | |

- `start()` (the ⌃⌥Space shortcut) on an in-session break calls `backToFocus`.
- Add `?demo=sessionbreak`.

Check:
- `?demo=paused` and `?demo=sessionbreak` match the mockup, light and dark; the button row fits 320px.
- Count up, pause, take a break, Back to focus: the time continues from where it was. Again with End focus from the break: the topic question shows, and the saved session's paused time includes the break.
- Let an in-session break run out (`S.breakEnds = Date.now() + 3000` in the console): the Break over question shows and the timer is paused.

Commit: "Breaks inside a session"

## Step 3: a break locks the screen

Every break (in a session, after a Pomodoro block, `+5 min`) locks the screen when it starts, if the setting is on. The focus timer can't be running during a break, so Step 1's pause doesn't interfere.

**Setting**: `lockOnBreak` in the game settings (`tide.game`), `true` by default (add the default in `Game.settings`). The dashboard Settings tab gets a switch (`t-switch`): **Lock the screen on breaks**, with the hint "Unlock early to end the break or keep going." It saves like the other game settings.

`src/main.swift`:
- `lockScreen()`: load `SACLockScreenImmediate` from `/System/Library/PrivateFrameworks/login.framework/login` with `dlopen`/`dlsym` and call it. If it can't be found, do nothing (log it). Handle a `lockScreen` message from the page.
- Observe `"com.apple.screenIsUnlocked"` (`DistributedNotificationCenter`) and call `web.evaluateJavaScript("window.screenUnlocked && screenUnlocked()")`.
- `wakeForBreakEnd()`: wake the display with `IOPMAssertionDeclareUserActivity` (`kIOPMUserActiveLocal`), so the lock screen lights up. Handle a `breakOver` message from the page with this plus a notification "Break over" / "Unlock to get back to it.", posted even in quiet hours (the person asked for this break). macOS can't unlock the screen for you; this only lights it up.

`src/panel.html`:
- `startBreak()`: after saving, if `G.lockOnBreak`, `native({type: 'lockScreen'})`. Set `S.lockedBreak = true` (saved) when it locks.
- When a break runs out (both kinds in `tick()`), if `S.lockedBreak`: `native({type: 'breakOver'})` as well as the chime and question it already shows. Clear `S.lockedBreak`.
- `window.screenUnlocked = () => {...}`: if the status is `break` and the break hasn't ended, show a question `N.onBreak()`: title "On a break · 3 min left" (minutes left, rounded up), text "Continue locks the screen again.", buttons **End break** (`endbreak`, secondary) and **Continue break** (`continuebreak`, primary).
  - `continuebreak`: `present(null)`, then `native({type: 'lockScreen'})`. The break timer is untouched.
  - `endbreak`: a break with `S.inSession` becomes `paused` (the session stays open; Resume or End focus in the panel, nothing starts on its own); otherwise `skipBreak()`. Clear `S.lockedBreak`.
  - If the break already ended while locked, nothing new is asked: the Break over / Start focus question from `tick()` is already waiting.
- In a browser (no `NATIVE`), `lockScreen` does nothing, so previews work as before. Add `?demo=onbreak` showing the `N.onBreak()` question.

Check:
- `island.html` and `panel.html?demo=onbreak` show the question as in the mockup.
- In the app: take a break from a paused session → the screen locks. Unlock early → the Island asks; Continue locks again, End break leaves the session paused. Let a short break run out while locked (`S.breakEnds = Date.now() + 10000` in Web Inspector before locking) → the screen lights up and the notification shows on the lock screen; after unlocking, Break over waits. With the setting off, breaks don't lock.

Commit: "A break locks the screen"

## Step 4: screen edges

`src/main.swift`: one overlay window per `NSScreen.screens`: borderless `NSWindow(contentRect: screen.frame, ...)`, `isOpaque = false`, `backgroundColor = .clear`, `hasShadow = false`, `ignoresMouseEvents = true`, `level = .screenSaver`, `collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]`. It never takes focus or clicks. Rebuild them when screens change (`NSApplication.didChangeScreenParametersNotification`).
- Drawing: a layer-backed view with an inner glow on all four edges: a 2pt border at 90% alpha plus four `CAGradientLayer`s, 70pt deep, from 55% alpha at the edge to clear. Colours: `done` = rgb(52, 199, 89), `break` = rgb(31, 92, 242).
- Message `edges` with `mode`:
  - `"done"`: green flash: fade in 0.5 s, hold 1.6 s, fade out 0.9 s, then hide. Afterwards return to whatever the current mode is.
  - `"break"`: blue, fade in 0.5 s, and **stay** until told otherwise.
  - `"off"`: fade out 0.5 s and hide.
- With `NSWorkspace.shared.accessibilityDisplayShouldReduceMotion` on, skip the fades.

`src/panel.html`: in `render()`, send `native({type: 'edges', mode: S.status === 'break' || S.status === 'breakPaused' ? 'break' : 'off'})` only when that value changes. Where a Pomodoro block finishes (next to its `chime()`), send `native({type: 'edges', mode: 'done'})`. Nothing while focusing.

Add a hidden launch argument `--test-edges done|break|off` next to `--test-island` that calls the same code (for `break`, show for 5 s then turn off).

Check (after `./build.sh --install`): `--test-edges done` and `break` on every connected screen and over a full-screen app; clicks pass through; a real break shows blue edges after unlocking and they go when the break ends or is ended; focusing shows nothing.

Commit: "Screen edges: blue on breaks, green when a block ends"

## Step 5: docs

- `CONTRIBUTING.md`, Timer rules: replace "There is no manual break…" with the in-session break rules and buttons; add the lock and sleep pause (and the 90-second backstop), break screen lock (`lockOnBreak`, the unlock question, the wake at break end) and the screen edges. Add `lockScreen`, `breakOver` and `edges` to "Page to app" and `screenUnlocked()` to "App to page". Add `?demo=locked`, `?demo=sessionbreak`, `?demo=onbreak` and `--test-edges` to Testing.
- `README.md`: mention that a break locks the screen, the edges, and that locking the Mac pauses focus.

Commit: "Docs: pause on lock, breaks that lock the screen, screen edges"
