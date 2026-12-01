// Tide: a focus timer in the menu bar.
// Clicking the menu bar time opens a panel (panel.html); Open Log and Settings open the dashboard (dashboard.html).
// The study log and the timer settings are saved in ~/Library/Application Support/Tide.
// To keep the log somewhere else, choose a folder in Settings, or:
//   defaults write local.focusmn.app LogFolder ~/path/to/folder
import Cocoa
import WebKit
import UserNotifications
import ServiceManagement
import Carbon
import QuartzCore

// A borderless window that can still take typing (for the session topic).
final class PanelWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// A web view that acts on the first click even while another app is active, so the Island's buttons need one click.
final class FirstClickWebView: WKWebView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// A click-through window for the screen edges: it never takes clicks or focus.
final class EdgeWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// One screen's inner glow: a 2pt border and a soft gradient down each edge, drawn in the window's layer.
final class EdgeView: NSView {
    static let blue = NSColor(srgbRed: 31 / 255.0, green: 92 / 255.0, blue: 242 / 255.0, alpha: 1).cgColor
    static let amber = NSColor(srgbRed: 245 / 255.0, green: 176 / 255.0, blue: 40 / 255.0, alpha: 1).cgColor
    private let depth: CGFloat = 70
    private let border = CALayer()
    // top, bottom, left, right
    private let sides = (0..<4).map { _ in CAGradientLayer() }
    private var color = EdgeView.blue

    // The border and the four gradients take the state's colour.
    var glow: CGColor {
        get { color }
        set {
            color = newValue
            border.borderColor = color.copy(alpha: 0.9)
            let clear = color.copy(alpha: 0) ?? color
            for side in sides { side.colors = [color.copy(alpha: 0.55) ?? color, clear] }
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        border.borderWidth = 2
        layer?.addSublayer(border)
        sides.forEach { layer?.addSublayer($0) }
        glow = color
        placeSides()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        placeSides()
    }

    // The border follows the view; each gradient starts at its edge and fades inward.
    private func placeSides() {
        let b = bounds, d = depth
        border.frame = b
        sides[0].frame = CGRect(x: 0, y: b.height - d, width: b.width, height: d)
        sides[1].frame = CGRect(x: 0, y: 0, width: b.width, height: d)
        sides[2].frame = CGRect(x: 0, y: 0, width: d, height: b.height)
        sides[3].frame = CGRect(x: b.width - d, y: 0, width: d, height: b.height)
        sides[0].startPoint = CGPoint(x: 0.5, y: 1); sides[0].endPoint = CGPoint(x: 0.5, y: 0)
        sides[1].startPoint = CGPoint(x: 0.5, y: 0); sides[1].endPoint = CGPoint(x: 0.5, y: 1)
        sides[2].startPoint = CGPoint(x: 0, y: 0.5); sides[2].endPoint = CGPoint(x: 1, y: 0.5)
        sides[3].startPoint = CGPoint(x: 1, y: 0.5); sides[3].endPoint = CGPoint(x: 0, y: 0.5)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, WKScriptMessageHandler, UNUserNotificationCenterDelegate {
    var statusItem: NSStatusItem!
    var panel: PanelWindow!
    var web: WKWebView!
    var dashWindow: NSWindow?
    var dashWeb: WKWebView?
    var rightMenu = NSMenu()
    var updateItem: NSMenuItem?
    var updateURL: URL?
    var panelHeight: CGFloat = 520
    var lastHidden = Date.distantPast
    var hotKeyRef: EventHotKeyRef?
    var island: PanelWindow!
    var islandWeb: WKWebView!
    var islandHeight: CGFloat = 165
    var currentNotice: [String: Any]?
    var lastNoticeId = -1
    let islandWidth: CGFloat = 360
    var activity: NSObjectProtocol?
    var edgeWindows: [NSWindow] = []
    var edgeMode = "off"        // what the edges show now: flash, paused or off
    var edgeSteady = "off"      // where they rest after a flash
    var edgeFlashRun = 0        // a new flash restarts the one showing
    let panelWidth: CGFloat = 320
    let supportDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    lazy var stateDir = supportDir.appendingPathComponent("Tide")
    var logDir: URL {
        guard let folder = UserDefaults.standard.string(forKey: "LogFolder"), !folder.isEmpty else { return stateDir }
        return URL(fileURLWithPath: (folder as NSString).expandingTildeInPath, isDirectory: true)
    }
    var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }

    func fileURL(for key: String) -> URL {
        key == "studyradio.logs"
            ? logDir.appendingPathComponent("Study Log.json")
            : stateDir.appendingPathComponent(key + ".json")
    }

    // Earlier builds (called Focus MN, Mono FM and Study Radio) kept their data in a folder of that name; copy it over once.
    // The old folder is left in place as a backup.
    func moveOldSettings() {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: stateDir.path) else { return }
        for name in ["Focus MN", "Mono FM", "Study Radio"] {
            let old = supportDir.appendingPathComponent(name)
            if fm.fileExists(atPath: old.path) { try? fm.copyItem(at: old, to: stateDir); return }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setUpNotifications()
        moveOldSettings()
        try? FileManager.default.createDirectory(at: stateDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: logDir, withIntermediateDirectories: true)
        buildMainMenu()
        applyTheme()
        // The timer runs in the panel's page, which is hidden most of the time: keep macOS from napping the app.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Focus timer")
        buildPanel()
        buildIsland()
        buildEdgeWindows()
        buildStatusItem()
        registerHotKey()
        watchForLockAndSleep()
        // Screens come and go; the edge windows follow.
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in self?.screensChanged() }
        // A backstop for the page's own clock: tick every second even if WebKit slows the hidden page down.
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.web.evaluateJavaScript("window.tick && tick()")
        }
        // Look for a newer release now and once a day.
        checkForUpdate()
        Timer.scheduledTimer(withTimeInterval: 24 * 60 * 60, repeats: true) { [weak self] _ in self?.checkForUpdate() }
        let args = CommandLine.arguments
        // Testing: `open -a "Tide" --args --test-edges flash` (or paused) shows the screen edges.
        if let i = args.firstIndex(of: "--test-edges") {
            let kind = i + 1 < args.count ? args[i + 1] : "flash"
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                if kind == "paused" {
                    self?.setEdges(mode: "paused")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self?.setEdges(mode: "off") }
                } else {
                    self?.setEdges(mode: "flash")
                }
            }
        }
        // Testing: `open -a "Tide" --args --test-island done` (or break, topic) shows that question in the Island.
        if let i = args.firstIndex(of: "--test-island") {
            let kind = i + 1 < args.count ? args[i + 1] : "done"
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                self?.web.evaluateJavaScript("testIsland(\(self?.json(kind) ?? "\"done\""))")
            }
        }
    }

    // MARK: lock and sleep

    // Locking the Mac, closing the lid, sleeping or fast user switching pauses the focus timer;
    // waking up changes nothing, so only Resume starts it again.
    func watchForLockAndSleep() {
        let space = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            _ = space.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.lockPause() }
        }
        _ = DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name("com.apple.screenIsLocked"),
                                                                object: nil, queue: .main) { [weak self] _ in self?.lockPause() }
    }

    func lockPause() { web.evaluateJavaScript("window.lockPause && lockPause()") }

    // MARK: screen edges

    // A coloured glow around the edge of every screen: a blue flash when a block starts or ends, amber while paused,
    // and off otherwise. The windows are click-through and never take focus.
    func buildEdgeWindows() {
        edgeWindows.forEach { $0.orderOut(nil) }
        edgeWindows = NSScreen.screens.map { screen in
            let window = EdgeWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.level = .screenSaver
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            window.isReleasedWhenClosed = false
            window.alphaValue = 0
            window.contentView = EdgeView(frame: NSRect(origin: .zero, size: screen.frame.size))
            return window
        }
    }

    // A screen was added, removed or resized: rebuild the windows and put the steady state back.
    func screensChanged() {
        buildEdgeWindows()
        edgeFlashRun += 1   // any flash in flight was drawn on the old windows
        edgeMode = edgeSteady
        if edgeSteady == "paused" {
            showEdges(EdgeView.amber, from: 1)
        }
    }

    func setEdges(mode: String) {
        switch mode {
        case "flash":
            flashEdges()
        case "paused":
            edgeSteady = "paused"
            if edgeMode != "flash" { steadyEdges("paused") }
        default:
            edgeSteady = "off"
            if edgeMode != "flash" { steadyEdges("off") }
        }
    }

    // Block starts or ends: blue, in over half a second, held, then out; then back to the steady mode.
    func flashEdges() {
        edgeFlashRun += 1
        let run = edgeFlashRun
        edgeMode = "flash"
        showEdges(EdgeView.blue, from: 0)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            setEdgesAlpha(1)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self, self.edgeFlashRun == run else { return }
                self.settleEdges()
            }
            return
        }
        animateEdgesAlpha(1, duration: 0.5)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5 + 1.6) { [weak self] in
            guard let self, self.edgeFlashRun == run else { return }
            self.animateEdgesAlpha(0, duration: 0.9) { [weak self] in
                guard let self, self.edgeFlashRun == run else { return }
                self.settleEdges()
            }
        }
    }

    // After a flash: amber while paused, nothing otherwise.
    func settleEdges() {
        edgeMode = edgeSteady
        steadyEdges(edgeSteady)
    }

    // The steady mode. Paused fades in and stays; off fades out and hides.
    func steadyEdges(_ mode: String) {
        edgeMode = mode
        if mode == "paused" {
            showEdges(EdgeView.amber, from: edgeWindows.first?.alphaValue ?? 0)
            animateEdgesAlpha(1, duration: 0.5)
        } else {
            animateEdgesAlpha(0, duration: 0.5) { [weak self] in
                guard let self, self.edgeMode == "off" else { return }
                self.edgeWindows.forEach { $0.orderOut(nil) }
            }
        }
    }

    // Put the colour on every screen's overlay, at the given fade.
    func showEdges(_ color: CGColor, from alpha: CGFloat) {
        if edgeWindows.count != NSScreen.screens.count { buildEdgeWindows() }
        for (i, screen) in NSScreen.screens.enumerated() where i < edgeWindows.count {
            let window = edgeWindows[i]
            window.setFrame(screen.frame, display: false)
            (window.contentView as? EdgeView)?.glow = color
            window.alphaValue = alpha
            if !window.isVisible { window.orderFrontRegardless() }
        }
    }

    func setEdgesAlpha(_ alpha: CGFloat) {
        edgeWindows.forEach { $0.alphaValue = alpha }
    }

    // With Reduce Motion on, the fades are skipped and the change is instant.
    func animateEdgesAlpha(_ alpha: CGFloat, duration: TimeInterval, then: (() -> Void)? = nil) {
        guard !edgeWindows.isEmpty else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            setEdgesAlpha(alpha)
            then?()
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            for window in edgeWindows { window.animator().alphaValue = alpha }
        } completionHandler: {
            then?()
        }
    }

    // MARK: pages

    // Both pages get the saved data before their script runs; the dashboard also gets its settings and first tab.
    func pageConfig(extra: String = "") -> WKWebViewConfiguration {
        var saved: [String: String] = [:]
        for key in ["studyradio.logs", "studyradio.state", "tide.game"] {
            if let text = try? String(contentsOf: fileURL(for: key), encoding: .utf8) { saved[key] = text }
        }
        let json = String(data: try! JSONSerialization.data(withJSONObject: saved), encoding: .utf8)!
        let content = WKUserContentController()
        content.add(self, name: "native")
        content.addUserScript(WKUserScript(source: cssScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        content.addUserScript(WKUserScript(source: "window.__NATIVE = true; window.__STORE = \(json); window.__THEME = \(self.json(theme)); window.__USER = \(self.json(firstName)); \(extra)",
                                           injectionTime: .atDocumentStart, forMainFrameOnly: true))
        content.addUserScript(WKUserScript(source: fontScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        content.addUserScript(WKUserScript(source: gameScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let config = WKWebViewConfiguration()
        config.userContentController = content
        // Keep pages running while their window is hidden, so the timer doesn't stop when the panel closes.
        if #available(macOS 14.0, *) { config.preferences.inactiveSchedulingPolicy = .none }
        return config
    }

    // Theme: "system" follows the Mac; "light" or "dark" fixes every window of the app.
    var theme: String { UserDefaults.standard.string(forKey: "theme") ?? "system" }
    func applyTheme() {
        NSApp.appearance = theme == "light" ? NSAppearance(named: .aqua) : theme == "dark" ? NSAppearance(named: .darkAqua) : nil
    }

    // Pages are loaded from a web address, so they can't read the bundled font file: it goes in as data instead.
    // The game rules (game.js), shared by the panel and the dashboard.
    lazy var gameScript: String = {
        guard let url = Bundle.main.url(forResource: "game", withExtension: "js") else { return "" }
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }()
    // The shared stylesheet (tide.css), injected before the page's own style.
    lazy var cssScript: String = {
        guard let url = Bundle.main.url(forResource: "tide", withExtension: "css"),
              let css = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return "(function(){var s=document.createElement('style');s.id='tide-css';s.textContent=\(json(css));(document.head||document.documentElement).appendChild(s);})();"
    }()
    // For the greeting: the first word of the Mac account's full name.
    var firstName: String { (NSFullUserName().split(separator: " ").first.map(String.init) ?? "").capitalized }

    lazy var fontScript: String = {
        guard let url = Bundle.main.url(forResource: "Manrope", withExtension: "ttf"), let data = try? Data(contentsOf: url) else { return "" }
        return "document.fonts.add(new FontFace('Manrope', 'url(data:font/ttf;base64,\(data.base64EncodedString()))', {weight: '200 800'}));"
    }()

    func loadPage(_ name: String, into view: WKWebView) {
        let html = Bundle.main.url(forResource: name, withExtension: "html")!
        // Served from a web address rather than a file, so the pages' storage stays in one place.
        let page = (try? String(contentsOf: html, encoding: .utf8)) ?? ""
        view.loadHTMLString(page, baseURL: URL(string: "https://localhost/"))
    }

    func json(_ object: Any) -> String {
        String(data: (try? JSONSerialization.data(withJSONObject: object, options: .fragmentsAllowed)) ?? Data("null".utf8), encoding: .utf8) ?? "null"
    }

    // MARK: the panel

    // A frosted, rounded window that drops down from the menu bar time. It stays alive while hidden,
    // so the timer keeps ticking.
    func buildPanel() {
        panel = PanelWindow(contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight),
                            styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isReleasedWhenClosed = false
        panel.delegate = self

        let blur = NSVisualEffectView(frame: panel.contentView!.bounds)
        blur.autoresizingMask = [.width, .height]
        blur.material = .popover
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.maskImage = roundedMask(20)
        panel.contentView = blur

        web = WKWebView(frame: blur.bounds, configuration: pageConfig())
        web.autoresizingMask = [.width, .height]
        web.setValue(false, forKey: "drawsBackground")
        web.wantsLayer = true
        web.layer?.cornerRadius = 20
        web.layer?.masksToBounds = true
        blur.addSubview(web)
        loadPage("panel", into: web)
        // Off screen until first opened; the page runs from the start so the timer works.
        panel.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        panel.orderFront(nil)
        panel.orderOut(nil)
    }

    // A rounded-rectangle mask that stretches to any size.
    func roundedMask(_ r: CGFloat) -> NSImage {
        let edge = 2 * r + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.set()
            NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        image.resizingMode = .stretch
        return image
    }

    // Under the menu bar time, kept on screen. While open it stays put when its height changes,
    // even though the menu bar item gets wider once the time shows.
    func placePanel(recenter: Bool = true) {
        guard let button = statusItem.button, let bw = button.window else { return }
        let b = bw.convertToScreen(button.convert(button.bounds, to: nil))
        var x = recenter ? b.midX - panelWidth / 2 : panel.frame.minX
        if let visible = (bw.screen ?? NSScreen.main)?.visibleFrame {
            x = min(max(x, visible.minX + 8), visible.maxX - panelWidth - 8)
        }
        let top = recenter ? b.minY - 6 : panel.frame.maxY
        panel.setFrame(NSRect(x: x, y: top - panelHeight, width: panelWidth, height: panelHeight), display: true)
    }

    func showPanel() {
        if !panel.isVisible { placePanel() }
        trackIslandHover(false); island.orderOut(nil)
        web.evaluateJavaScript("panelVisible(true)")
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        statusItem.button?.highlight(true)
    }

    // Closing the panel hands any unanswered question to the top island.
    func hidePanel() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        lastHidden = Date()
        statusItem.button?.highlight(false)
        web.evaluateJavaScript("panelVisible(false)")
    }

    // MARK: the Island

    // The Island: a black, rounded box hanging from the notch at the top centre of the screen, for a finished block or break while the panel
    // is closed. It stays until answered; its buttons are handled by the panel page through noticeAction().
    func buildIsland() {
        island = PanelWindow(contentRect: NSRect(x: 0, y: 0, width: islandWidth, height: islandHeight),
                             styleMask: [.borderless], backing: .buffered, defer: false)
        island.isOpaque = false
        island.backgroundColor = .clear
        island.hasShadow = true
        island.level = .popUpMenu
        island.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        island.isReleasedWhenClosed = false
        islandWeb = FirstClickWebView(frame: island.contentView!.bounds, configuration: pageConfig())
        islandWeb.autoresizingMask = [.width, .height]
        islandWeb.setValue(false, forKey: "drawsBackground")
        island.contentView!.addSubview(islandWeb)
        loadPage("island", into: islandWeb)
    }

    func placeIsland() {
        guard let screen = NSScreen.main else { return }
        let f = screen.frame
        island.setFrame(NSRect(x: f.midX - islandWidth / 2, y: f.maxY - islandHeight, width: islandWidth, height: islandHeight), display: true)
    }

    // WebKit only follows the mouse in the active app's windows, and the Island shows over other apps. So while it's up,
    // the app checks the mouse ~30 times a second and tells the page which point is under it; the page lights that button.
    var hoverTimer: Timer?
    var lastHover = CGPoint(x: -2, y: -2)
    func trackIslandHover(_ on: Bool) {
        hoverTimer?.invalidate(); hoverTimer = nil
        lastHover = CGPoint(x: -2, y: -2)
        guard on else { islandWeb.evaluateJavaScript("window.hoverAt && hoverAt(-1, -1)"); return }
        hoverTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            guard let self, self.island.isVisible else { return }
            let p = self.island.convertPoint(fromScreen: NSEvent.mouseLocation), h = self.islandWeb.bounds.height
            let inside = self.islandWeb.frame.contains(p)
            let point = inside ? CGPoint(x: p.x.rounded(), y: (h - p.y).rounded()) : CGPoint(x: -1, y: -1)
            guard point != self.lastHover else { return }
            self.lastHover = point
            self.islandWeb.evaluateJavaScript("window.hoverAt && hoverAt(\(point.x), \(point.y))")
        }
    }

    func showNotice(_ notice: [String: Any]?) {
        currentNotice = notice
        guard let notice else { trackIslandHover(false); island.orderOut(nil); return }
        if panel.isVisible { return }   // the panel shows it itself
        // Start the Island's text below the menu bar (and the notch, where there is one).
        if let screen = NSScreen.main {
            var inset = screen.frame.maxY - screen.visibleFrame.maxY
            if #available(macOS 12.0, *) { inset = max(inset, screen.safeAreaInsets.top) }
            islandWeb.evaluateJavaScript("setTopInset(\(Int(inset.rounded())))")
        }
        islandWeb.evaluateJavaScript("setNotice(\(json(notice)))")
        placeIsland()
        let id = notice["id"] as? Int ?? 0
        if id != lastNoticeId { lastNoticeId = id; NSSound(named: "Glass")?.play() }
        if notice["input"] as? Bool ?? false {
            NSApp.activate(ignoringOtherApps: true)
            island.makeKeyAndOrderFront(nil)
        } else {
            island.orderFrontRegardless()
        }
        trackIslandHover(true)
    }

    // Clicking anywhere else closes the panel, like a menu.
    func windowDidResignKey(_ notification: Notification) {
        if (notification.object as? NSWindow) === panel { hidePanel() }
    }

    @objc func togglePanel() {
        // A click on the menu bar time first takes focus from the panel, which hides it; don't reopen it straight away.
        if panel.isVisible { hidePanel(); return }
        if Date().timeIntervalSince(lastHidden) < 0.3 { return }
        showPanel()
    }

    // MARK: messages from the pages

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        if message.webView === islandWeb {
            if type == "noticeAction" {
                web.evaluateJavaScript("noticeAction(\(json(body["id"] ?? "")), \(json(body["topic"] ?? "")))")
            } else if type == "resize", let h = body["h"] as? Double, h.isFinite, h >= 60, h <= 600 {
                islandHeight = CGFloat(h)
                if island.isVisible { placeIsland() }
            }
            return
        }
        let fromDash = dashWeb != nil && message.webView === dashWeb
        switch type {
        case "store":
            if let key = body["key"] as? String, let value = body["value"] as? String {
                if fromDash && key != "studyradio.logs" && key != "tide.game" { return }
                try? value.write(to: fileURL(for: key), atomically: true, encoding: .utf8)
                // Keep the other page's copy of the log, and the game settings in step.
                if key == "studyradio.logs" {
                    (fromDash ? web : dashWeb)?.evaluateJavaScript("window.__syncLogs && __syncLogs(\(value))")
                } else if key == "tide.game" {
                    (fromDash ? web : dashWeb)?.evaluateJavaScript("window.__syncGame && __syncGame(\(value))")
                }
            }
        case "resize":
            if !fromDash, let h = body["h"] as? Double, h.isFinite, h >= 100, h <= 1200 {
                panelHeight = CGFloat(h)
                if panel.isVisible { placePanel(recenter: false) } else { panel.setContentSize(NSSize(width: panelWidth, height: panelHeight)) }
            }
        case "clock":
            // Running timer next to the menu bar icon; empty when no session is going.
            let text = body["text"] as? String ?? ""
            statusItem.button?.title = text.isEmpty ? "" : " " + text
        case "edges":
            if !fromDash, let mode = body["mode"] as? String, ["flash", "paused", "off"].contains(mode) {
                setEdges(mode: mode)
            }
        case "notice":
            if !fromDash { showNotice(body["notice"] as? [String: Any]) }
        case "showPanel":
            if !fromDash { showPanel() }
        case "hidePanel":
            hidePanel()
        case "nudge":
            if !fromDash && !quietHours {
                // Replace an earlier nudge instead of piling them up.
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["nudge"])
                let content = UNMutableNotificationContent()
                content.title = body["title"] as? String ?? "Start a session?"
                content.body = body["body"] as? String ?? ""
                content.categoryIdentifier = "NUDGE"
                content.sound = .default
                UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "nudge", content: content, trigger: nil))
            }
        case "notify":
            notify(title: body["title"] as? String ?? "Tide", body: body["body"] as? String ?? "")
            if body["show"] as? Bool ?? false { showPanel() }
        case "openDashboard":
            openDashboard(tab: body["tab"] as? String ?? "stats")
        case "theme":
            if let value = body["value"] as? String, ["system", "light", "dark"].contains(value) {
                UserDefaults.standard.set(value, forKey: "theme")
                applyTheme()
            }
        case "quit":
            NSApp.terminate(nil)
        case "copy":
            if let text = body["text"] as? String {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
        case "csv":
            if let text = body["text"] as? String {
                let url = logDir.appendingPathComponent("Study Log.csv")
                try? text.write(to: url, atomically: true, encoding: .utf8)
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        case "setLaunchAtLogin":
            setLaunchAtLogin(body["on"] as? Bool ?? false)
        case "chooseLogFolder":
            chooseLogFolder()
        case "revealLogFolder":
            NSWorkspace.shared.activateFileViewerSelecting([fileURL(for: "studyradio.logs")])
        case "checkUpdates":
            checkForUpdate(manual: true)
        default:
            break
        }
    }

    // MARK: the dashboard

    func settingsJSON() -> String {
        json(["launchAtLogin": SMAppService.mainApp.status == .enabled,
              "logFolder": (logDir.path as NSString).abbreviatingWithTildeInPath,
              "version": version])
    }

    @objc func openDashboard(tab: String = "stats") {
        hidePanel()
        if let window = dashWindow, let view = dashWeb {
            if let text = try? String(contentsOf: fileURL(for: "studyradio.logs"), encoding: .utf8) {
                view.evaluateJavaScript("window.__syncLogs && __syncLogs(\(text))")
            }
            view.evaluateJavaScript("settingsChanged(\(settingsJSON())); showTab(\(json(tab)))")
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 760),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Tide"
        // The title bar takes the page's colour and stays draggable.
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: 0x12 / 255.0, green: 0x12 / 255.0, blue: 0x12 / 255.0, alpha: 1)   // --bg, dark
                : NSColor(srgbRed: 0xea / 255.0, green: 0xee / 255.0, blue: 0xf6 / 255.0, alpha: 1)   // --bg, light
        }
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 640, height: 520)
        let view = WKWebView(frame: window.contentView!.bounds,
                             configuration: pageConfig(extra: "window.__SETTINGS = \(settingsJSON()); window.__TAB = \(json(tab));"))
        view.autoresizingMask = [.width, .height]
        view.setValue(false, forKey: "drawsBackground")
        window.contentView!.addSubview(view)
        loadPage("dashboard", into: view)
        dashWeb = view
        dashWindow = window
        if !window.setFrameUsingName("TideDashboard") { window.center() }
        window.setFrameAutosaveName("TideDashboard")
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc func openLog() { openDashboard(tab: "stats") }
    @objc func openSettings() { openDashboard(tab: "settings") }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            notify(title: "Couldn't change Open at Login", body: error.localizedDescription)
        }
        dashWeb?.evaluateJavaScript("settingsChanged(\(settingsJSON()))")
    }

    // A new log folder gets a copy of the current log if it doesn't have one yet.
    func chooseLogFolder() {
        let open = NSOpenPanel()
        open.canChooseDirectories = true
        open.canChooseFiles = false
        open.canCreateDirectories = true
        open.prompt = "Use This Folder"
        open.message = "Choose where Tide keeps Study Log.json"
        NSApp.activate(ignoringOtherApps: true)
        guard open.runModal() == .OK, let folder = open.url else { return }
        let current = fileURL(for: "studyradio.logs")
        let target = folder.appendingPathComponent("Study Log.json")
        if !FileManager.default.fileExists(atPath: target.path), let data = try? Data(contentsOf: current) {
            try? data.write(to: target)
        }
        UserDefaults.standard.set(folder.path, forKey: "LogFolder")
        if let text = try? String(contentsOf: target, encoding: .utf8) {
            web.evaluateJavaScript("window.__syncLogs && __syncLogs(\(text))")
            dashWeb?.evaluateJavaScript("window.__syncLogs && __syncLogs(\(text))")
        }
        dashWeb?.evaluateJavaScript("settingsChanged(\(settingsJSON()))")
    }

    // MARK: menu bar

    // Click opens the panel; right-click (or Control-click) shows a small menu.
    func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "timer", accessibilityDescription: "Tide")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 14, weight: .medium))
        statusItem.button?.imageScaling = .scaleProportionallyDown
        statusItem.button?.imagePosition = .imageLeft
        statusItem.button?.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusClicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])

        rightMenu.addItem(NSMenuItem(title: "Open Tide", action: #selector(togglePanel), keyEquivalent: ""))
        rightMenu.addItem(NSMenuItem(title: "Open Log", action: #selector(openLog), keyEquivalent: ""))
        rightMenu.addItem(NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ","))
        rightMenu.addItem(.separator())
        rightMenu.addItem(NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdatesNow), keyEquivalent: ""))
        rightMenu.items.forEach { $0.target = self }
        rightMenu.addItem(NSMenuItem(title: "Quit Tide", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc func statusClicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            hidePanel()
            statusItem.menu = rightMenu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            togglePanel()
        }
    }

    // An Edit menu so copy and paste work in the topic field.
    func buildMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(), editItem = NSMenuItem()
        main.addItem(appItem)
        main.addItem(editItem)
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "Quit Tide", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu
        let edit = NSMenu(title: "Edit")
        edit.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        edit.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = edit
        NSApp.mainMenu = main
    }

    // Control-Option-Space starts or pauses the timer from any app. (Option-Command-Space is Finder's search.)
    func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return noErr }
            let me = Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { me.web.evaluateJavaScript("start()") }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
        let id = EventHotKeyID(signature: OSType(0x464D4E31), id: 1)
        RegisterEventHotKey(UInt32(kVK_Space), UInt32(controlKey | optionKey), id, GetApplicationEventTarget(), 0, &hotKeyRef)
    }

    // MARK: notifications

    func setUpNotifications() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        // The idle nudge gets a "Let's start" button (shown when you hover over the notification).
        let start = UNNotificationAction(identifier: "START", title: "Let\u{2019}s start", options: [])
        center.setNotificationCategories([UNNotificationCategory(identifier: "NUDGE", actions: [start], intentIdentifiers: [])])
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    // No macOS notifications from 10 PM to 5 AM, unless you asked (Check for Updates).
    var quietHours: Bool { let h = Calendar.current.component(.hour, from: Date()); return h >= 22 || h < 5 }

    func notify(title: String, body: String, url: URL? = nil, category: String? = nil, sound: Bool = false) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if let url { content.userInfo = ["url": url.absoluteString] }
        if let category { content.categoryIdentifier = category }
        if sound { content.sound = .default }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    // Show notification banners even while Tide is the active app.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }

    // Clicking an update notice opens the download page; any other opens the panel.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if response.actionIdentifier == "START" {
            web.evaluateJavaScript("startCountUp()")   // starts counting up without opening the panel
        } else if let link = response.notification.request.content.userInfo["url"] as? String, let url = URL(string: link) {
            NSWorkspace.shared.open(url)
        } else {
            showPanel()
        }
        completionHandler()
    }

    // Updates: ask GitHub for the latest release and compare it with this build's version.
    // Nothing is downloaded or installed; the menu and a notification point to the release page.
    func checkForUpdate(manual: Bool = false) {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/manojitnath/tide/releases/latest")!, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: request) { data, _, _ in
            let release = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            DispatchQueue.main.async { self.handleRelease(release, manual: manual) }
        }.resume()
    }

    func handleRelease(_ release: [String: Any]?, manual: Bool) {
        let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        guard let tag = release?["tag_name"] as? String, let page = (release?["html_url"] as? String).flatMap(URL.init(string:)) else {
            if manual { notify(title: "Couldn't check for updates", body: "GitHub didn't answer. Try again later.") }
            return
        }
        let latest = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
        guard isVersion(latest, newerThan: current) else {
            if manual { notify(title: "Tide is up to date", body: "You have the latest version, \(current).") }
            return
        }
        updateURL = page
        if updateItem == nil {
            let menu = rightMenu
            let item = NSMenuItem(title: "", action: #selector(openUpdate), keyEquivalent: "")
            item.target = self
            menu.insertItem(item, at: 0)
            menu.insertItem(.separator(), at: 1)
            updateItem = item
        }
        updateItem?.title = "Update Available: \(latest)…"
        // Each new version is announced once; a manual check always answers.
        // Outside quiet hours; the daily check tries again tomorrow.
        if manual || (!quietHours && UserDefaults.standard.string(forKey: "NotifiedVersion") != latest) {
            UserDefaults.standard.set(latest, forKey: "NotifiedVersion")
            notify(title: "Tide \(latest) is out", body: "Click to download it. Your log and settings are kept.", url: page)
        }
    }

    // Compares dotted versions number by number, so 1.10 is newer than 1.9.
    func isVersion(_ a: String, newerThan b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    @objc func openUpdate() { if let updateURL { NSWorkspace.shared.open(updateURL) } }
    @objc func checkForUpdatesNow() { checkForUpdate(manual: true) }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
