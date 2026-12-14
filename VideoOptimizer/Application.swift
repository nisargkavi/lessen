import AppKit
import SwiftUI

@main
final class Application: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    private let session = Session()
    private var window: NSWindow?
    private var comparison: NSWindow?
    private var pendingQuit = false

    static func main() {
        let app = NSApplication.shared
        let delegate = Application()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = session.appearance.nativeAppearance
        session.onAppearanceChange = { NSApp.appearance = $0.nativeAppearance }
        buildMenus()
        showWindow()
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
    }

    private func showWindow() {
        if window == nil {
            let frame = NSRect(x: 0, y: 0, width: 440, height: 544)
            let sheet = NSWindow(contentRect: frame, styleMask: [
                .titled, .closable, .miniaturizable, .resizable, .fullSizeContentView
            ], backing: .buffered, defer: false)
            sheet.title = "Lessen Video"
            sheet.titleVisibility = .hidden
            sheet.titlebarAppearsTransparent = true
            sheet.titlebarSeparatorStyle = .none
            sheet.backgroundColor = .windowBackgroundColor
            sheet.isMovableByWindowBackground = true
            sheet.isReleasedWhenClosed = false
            sheet.delegate = self
            let content = NSHostingView(rootView: ContentView(session: session))
            content.sizingOptions = []
            content.safeAreaRegions = []
            sheet.contentView = content
            sheet.setContentSize(frame.size)
            sheet.contentMinSize = frame.size
            sheet.center()
            window = sheet
            session.onCompare = { [weak self] source, result in
                self?.compare(source, result)
            }
            session.onBusyChange = { [weak self] busy in
                self?.window?.standardWindowButton(.closeButton)?.isEnabled = !busy
                if !busy, self?.pendingQuit == true {
                    NSApp.reply(toApplicationShouldTerminate: true)
                }
            }
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    @objc(optimizeVideo:userData:error:)
    func optimizeVideo(_ pasteboard: NSPasteboard, userData: String?,
                       error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self],
                                          options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard session.open(urls) else {
            error.pointee = "Select one or more local videos and try again."
            return
        }
        showWindow()
    }

    private func compare(_ url: URL, _ result: Optimization) {
        comparison?.close()
        let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 884, height: 606),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable],
                             backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.title = "Compare — " + url.lastPathComponent
        panel.delegate = self
        let viewer = NSHostingView(rootView: ComparisonView(source: url, result: result))
        viewer.sizingOptions = []
        panel.contentView = viewer
        panel.contentMinSize = NSSize(width: 520, height: 340)
        panel.center()
        comparison = panel
        panel.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }
        if closing === window { comparison?.close() }
        if closing === comparison {
            comparison?.contentView = nil
            comparison = nil
        }
    }

    func application(_ sender: NSApplication, open urls: [URL]) {
        showWindow()
        session.open(urls)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWindow()
        return true
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { sender !== window || !session.busy }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard session.busy else { return .terminateNow }
        pendingQuit = true
        session.stop()
        return .terminateLater
    }

    @objc private func choose() { session.choose() }
    @objc private func stop() { session.stop() }
    @objc private func reveal() { session.reveal() }
    @objc private func showAll() { session.reveal(all: true) }
    @objc private func compareSelected() { session.compare() }
    @objc private func clear() { session.clear() }

    @objc private func setAppearance(_ item: NSMenuItem) {
        guard let name = item.representedObject as? String,
              let appearance = Session.Appearance(rawValue: name) else { return }
        session.appearance = appearance
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(setAppearance(_:)) {
            menuItem.state = (menuItem.representedObject as? String) == session.appearance.rawValue ? .on : .off
            return true
        }
        return switch menuItem.action {
        case #selector(choose): !session.stopping
        case #selector(stop): session.busy && !session.stopping
        case #selector(reveal), #selector(compareSelected): !session.busy && session.result != nil
        case #selector(showAll): !session.busy && session.successCount > 1
        case #selector(clear): !session.busy
        default: true
        }
    }

    private func buildMenus() {
        let bar = NSMenu()
        func addMenu(_ title: String) -> NSMenu {
            let item = NSMenuItem()
            let menu = NSMenu(title: title)
            item.submenu = menu
            bar.addItem(item)
            return menu
        }
        let app = addMenu("Lessen Video")
        app.addItem(withTitle: "About Lessen Video", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Lessen Video", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
            .keyEquivalentModifierMask = [.command, .option]
        app.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit Lessen Video", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = addMenu("File")
        file.addItem(withTitle: "Choose Files…", action: #selector(choose), keyEquivalent: "o").target = self
        file.addItem(withTitle: "Stop", action: #selector(stop), keyEquivalent: ".").target = self
        file.addItem(.separator())
        file.addItem(withTitle: "Show in Finder", action: #selector(reveal), keyEquivalent: "r").target = self
        file.addItem(withTitle: "Show All in Finder", action: #selector(showAll), keyEquivalent: "R").target = self
        file.addItem(withTitle: "Compare", action: #selector(compareSelected), keyEquivalent: "b").target = self
        file.addItem(withTitle: "Clear", action: #selector(clear), keyEquivalent: "k").target = self
        file.addItem(.separator())
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let edit = addMenu("Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let view = addMenu("View")
        let appearanceMenu = NSMenu(title: "Appearance")
        let appearanceItem = NSMenuItem(title: "Appearance", action: nil, keyEquivalent: "")
        appearanceItem.submenu = appearanceMenu
        view.addItem(appearanceItem)
        for appearance in Session.Appearance.allCases {
            let item = appearanceMenu.addItem(withTitle: appearance.rawValue,
                                             action: #selector(setAppearance(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = appearance.rawValue
        }
        let windows = addMenu("Window")
        windows.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windows.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        NSApp.windowsMenu = windows
        NSApp.mainMenu = bar
    }
}
