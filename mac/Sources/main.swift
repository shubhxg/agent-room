import Cocoa
import WebKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, WKNavigationDelegate, NSMenuDelegate {
    private var server: Server!
    private var watcher: AppWatcher!
    private var window: NSWindow!
    private var webView: WKWebView!
    private var statusItem: NSStatusItem!
    private var working = 0
    private let roomURL = URL(string: "http://127.0.0.1:\(Server.port)/")!
    private let defaults = UserDefaults.standard

    // MARK: - Launch

    func applicationDidFinishLaunching(_ note: Notification) {
        Log.write("Agent Room \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? "") starting")
        buildMainMenu()
        retireOldServer()

        let pageURL = Bundle.main.url(forResource: "index", withExtension: "html")!
        server = Server(page: (try? Data(contentsOf: pageURL)) ?? Data("Agent Room page missing".utf8))
        watcher = AppWatcher { [weak self] ev in self?.server.publish(ev) }
        server.appStatus = { [weak self] in self?.watcher.status() ?? [:] }
        server.onChange = { [weak self] sessions in self?.updateCount(sessions) }
        server.start()
        watcher.start()

        setUpStatusItem()
        firstRunSetup()
        showWindow()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWindow(); return true
    }

    /// The first time the app runs: connect Claude Code, start at login, refresh the extension copy.
    private func firstRunSetup() {
        guard !defaults.bool(forKey: "didFirstRunSetup") else { refreshExtensionCopy(); return }
        defaults.set(true, forKey: "didFirstRunSetup")
        do { try Hooks.install(); Log.write("Claude Code hooks installed") }
        catch { Log.write("Hook install failed: \(error.localizedDescription)") }
        setLaunchAtLogin(true)
        refreshExtensionCopy()
    }

    /// Stops the background Node server from the earlier script-based install; the app replaces it.
    private func retireOldServer() {
        let plist = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/com.agentroom.server.plist")
        if FileManager.default.fileExists(atPath: plist.path) {
            run("/bin/launchctl", ["bootout", "gui/\(getuid())/com.agentroom.server"])
            try? FileManager.default.removeItem(at: plist)
            Log.write("Removed the old Agent Room login item")
        }
        // A copy started by hand in Terminal would hold the port.
        if let out = run("/usr/sbin/lsof", ["-nP", "-iTCP:\(Server.port)", "-sTCP:LISTEN", "-t"]) {
            for pid in out.split(separator: "\n").compactMap({ Int32($0) }) where pid != getpid() {
                if let cmd = run("/bin/ps", ["-p", "\(pid)", "-o", "command="]), cmd.contains("server.js") {
                    kill(pid, SIGTERM)
                    Log.write("Stopped old Agent Room server (pid \(pid))")
                }
            }
        }
    }

    @discardableResult
    private func run(_ path: String, _ args: [String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - Window

    private func showWindow() {
        if window == nil {
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            webView = WKWebView(frame: .zero, configuration: config)
            webView.navigationDelegate = self
            webView.setValue(false, forKey: "drawsBackground")

            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
            window.title = "Agent Room"
            window.titlebarAppearsTransparent = true
            window.backgroundColor = NSColor(red: 0x1b / 255, green: 0x18 / 255, blue: 0x30 / 255, alpha: 1)
            window.minSize = NSSize(width: 720, height: 520)
            window.contentView = webView
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.setFrameAutosaveName("AgentRoomMain")
            if !window.setFrameUsingName("AgentRoomMain") { window.center() }
            loadRoom()
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func loadRoom() { webView.load(URLRequest(url: roomURL)) }

    // The server may need a moment on first launch; keep retrying until the room loads.
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.loadRoom() }
    }

    // Links to other sites open in the default browser.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let url = action.request.url, url.host != "127.0.0.1", url.scheme?.hasPrefix("http") == true,
           action.navigationType == .linkActivated {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    // MARK: - Menu bar

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            let img = NSImage(systemSymbolName: "person.2.fill", accessibilityDescription: "Agent Room")
            img?.isTemplate = true
            button.image = img
            button.imagePosition = .imageLeading
        }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    private func updateCount(_ sessions: [[String: Any]]) {
        let active: Set<String> = ["prompt", "tool", "toolDone", "busy", "notify", "compact", "subStop"]
        working = sessions.filter { active.contains($0["kind"] as? String ?? "") }.count
        statusItem?.button?.title = working > 0 ? " \(working)" : ""
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let header = NSMenuItem(title: working == 0 ? "No agents working" : "\(working) agent\(working == 1 ? "" : "s") working",
                                action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())
        menu.addItem(item("Open Agent Room", #selector(openRoom), "o"))
        menu.addItem(.separator())
        let hooks = item("Track Claude Code", #selector(toggleHooks))
        hooks.state = Hooks.isInstalled() ? .on : .off
        menu.addItem(hooks)
        let login = item("Open at Login", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(item("Set Up Browser Extension…", #selector(setUpExtension)))
        menu.addItem(item("Show Log", #selector(showLog)))
        menu.addItem(.separator())
        menu.addItem(item("Quit Agent Room", #selector(quit), "q"))
    }

    private func item(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        return i
    }

    @objc private func openRoom() { showWindow() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func showLog() { NSWorkspace.shared.open(Log.url) }

    @objc private func toggleHooks() {
        do {
            if Hooks.isInstalled() { try Hooks.uninstall() } else { try Hooks.install() }
        } catch {
            alert("Couldn't change Claude Code tracking", error.localizedDescription)
        }
    }

    @objc private func toggleLogin() { setLaunchAtLogin(SMAppService.mainApp.status != .enabled) }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            Log.write("Login item change failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Browser extension

    private var extensionFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("AgentRoom/browser-extension")
    }

    /// Keeps a copy of the bundled extension in ~/AgentRoom/browser-extension, where Chrome loads it from.
    /// Only replaces it when the bundled version is newer, so a loaded extension is never pulled out from under Chrome.
    private func refreshExtensionCopy() {
        guard let src = Bundle.main.url(forResource: "extension", withExtension: nil) else { return }
        let fm = FileManager.default
        func version(_ dir: URL) -> [Int]? {
            guard let d = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")),
                  let m = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let v = m["version"] as? String else { return nil }
            return v.split(separator: ".").map { Int($0) ?? 0 }
        }
        if let have = version(extensionFolder), let bundled = version(src), !bundled.lexicographicallyPrecedes(have), bundled != have {
            // bundled is newer: fall through and replace
        } else if version(extensionFolder) != nil {
            return
        }
        try? fm.createDirectory(at: extensionFolder.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.removeItem(at: extensionFolder)
        try? fm.copyItem(at: src, to: extensionFolder)
    }

    @objc private func setUpExtension() {
        refreshExtensionCopy()
        NSWorkspace.shared.activateFileViewerSelecting([extensionFolder])
        let a = NSAlert()
        a.messageText = "Add ChatGPT and Claude in Chrome"
        a.informativeText = """
        This optional extension lets the room see ChatGPT and Claude when you use them in Chrome (or Arc, Brave, Edge).

        1. In Chrome, open chrome://extensions
        2. Turn on Developer mode (top right)
        3. Click Load unpacked and choose the "browser-extension" folder shown in Finder
        4. Refresh any open ChatGPT or Claude tabs

        Already added it before? Just click the reload arrow on "Agent Room bridge".
        """
        a.addButton(withTitle: "Copy chrome://extensions")
        a.addButton(withTitle: "Done")
        NSApp.activate(ignoringOtherApps: true)
        if a.runModal() == .alertFirstButtonReturn {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("chrome://extensions", forType: .string)
        }
    }

    private func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }

    // MARK: - App menu

    private func buildMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Agent Room", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Agent Room", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Agent Room", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit

        let viewItem = NSMenuItem(); main.addItem(viewItem)
        let view = NSMenu(title: "View")
        let reload = NSMenuItem(title: "Reload Room", action: #selector(reloadRoom), keyEquivalent: "r")
        reload.target = self
        view.addItem(reload)
        viewItem.submenu = view

        let winItem = NSMenuItem(); main.addItem(winItem)
        let win = NSMenu(title: "Window")
        win.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        win.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        winItem.submenu = win
        NSApp.mainMenu = main
        NSApp.windowsMenu = win
    }

    @objc private func reloadRoom() { webView?.reload() }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
