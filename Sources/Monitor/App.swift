import AppKit
import SwiftUI
import Combine
import UsageCore

@main
@MainActor
enum Start {
    static func main() {
        signal(SIGPIPE, SIG_IGN)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    var model: MonitorModel!
    private var status: NSStatusItem!
    private(set) var popover: NSPopover!
    private var update: AnyCancellable?
    private var instanceLock: FileHandle?
    private(set) var settingsWindow: NSWindow?
    private var ticker: Timer?
    private var art: MenuArt?
    private var placement: MenuPlacement?
    private var menuOwner: NSKeyValueObservation?
    private var layoutTask: Task<Void, Never>?
    private var standalone: NSWindow?
    private var menuPadding: CGFloat = 16
    private var pressure: MenuPlacement.Style = .wide
    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let local = try LocalStore()
            let path = local.root.appendingPathComponent(".monitor.lock").path
            let lockFD = Darwin.open(path, O_CLOEXEC | O_RDWR | O_NOFOLLOW | O_CREAT, 0o600)
            guard lockFD >= 0 else { throw MonitorError.storage }
            instanceLock = FileHandle(fileDescriptor: lockFD, closeOnDealloc: true)
            if flock(lockFD, LOCK_EX | LOCK_NB) != 0 {
                if let id = Bundle.main.bundleIdentifier,
                   let other = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: { $0 != .current }) {
                    other.activate()
                }
                NSApp.terminate(nil)
                return
            }
            model = try MonitorModel(store: local)
        }
        catch {
            let alert = NSAlert()
            alert.messageText = "无法打开 Codex Radar"
            alert.informativeText = error.localizedDescription + " 原有文件已保留。"
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        installMenus()
        model.showRadar = { [weak self] in self?.show(.radar) }
        model.showAccounts = { [weak self] in self?.show(.accounts) }
        model.showPreferences = { [weak self] in self?.show(.preferences) }
        model.showHistory = { [weak self] id in self?.show(.history, id: id) }
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        configureStatusPosition()
        status.button?.target = self
        status.button?.action = #selector(togglePanel)
        status.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        popover = NSPopover()
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        let panelController = NSHostingController(rootView: makePanel(height: 480))
        panelController.sizingOptions = [.intrinsicContentSize, .preferredContentSize]
        popover.contentViewController = panelController
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(wake), name: NSNotification.Name.NSSystemClockDidChange, object: nil)
        update = model.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.redraw() }
        }
        redraw()
        requestLayout()
        model.start()
    }
    private func configureStatusPosition() {
        let name = "UsageMeter"
        // Supply only a registration-domain hint, never write a position over a
        // saved Command-drag. The placement check below works if macOS ignores it.
        if let right = NSScreen.screens.compactMap({ $0.auxiliaryTopRightArea }).first {
            UserDefaults.standard.register(defaults: [
                "NSStatusItem Preferred Position " + name: min(310, floor(right.width * 0.48))
            ])
        }
        status.autosaveName = name
        let center = NotificationCenter.default
        if let window = status.button?.window {
            for event in [NSWindow.didMoveNotification, NSWindow.didChangeScreenNotification,
                          NSWindow.didResizeNotification, NSWindow.didChangeBackingPropertiesNotification] {
                center.addObserver(self, selector: #selector(slotChanged), name: event, object: window)
            }
        }
        center.addObserver(self, selector: #selector(environmentChanged),
                           name: NSApplication.didChangeScreenParametersNotification, object: nil)
        for event in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didWakeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(environmentChanged),
                                                               name: event, object: nil)
        }
        menuOwner = NSWorkspace.shared.observe(\.menuBarOwningApplication, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.environmentChanged() }
        }
    }
    @objc private func slotChanged() { requestLayout() }
    @objc private func environmentChanged() {
        pressure = .wide
        requestLayout()
    }
    private func requestLayout() {
        layoutTask?.cancel()
        layoutTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(170)) } catch { return }
            self?.redraw(settled: true)
        }
    }

    private func installMenus() {
        let main = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "设置…", action: #selector(openSettings), keyEquivalent: ",").target = self
        appMenu.addItem(withTitle: "退出 Codex Radar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = appMenu
        let edit = NSMenu(title: "编辑")
        for (title, action, key) in [("撤销", "undo:", "z"), ("剪切", "cut:", "x"), ("拷贝", "copy:", "c"),
                                      ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a")] {
            edit.addItem(withTitle: title, action: NSSelectorFromString(action), keyEquivalent: key)
        }
        main.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = edit
        let window = NSMenu(title: "窗口")
        window.addItem(withTitle: "关闭", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        main.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = window
        NSApp.mainMenu = main
    }
    @objc func openSettings() { show(.preferences) }
    func show(_ section: SectionID, id: UUID? = nil) {
        popover.performClose(nil)
        standalone?.close()
        model.section = section
        if let id { model.selectedID = id }
        if model.selectedID == nil { model.selectedID = model.profiles.first?.id }
        model.services.refresh()
        if settingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 552, height: 552),
                styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.delegate = self
            window.title = "Codex Radar"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: SettingsView(model: model))
            window.contentMinSize = NSSize(width: 516, height: 430)
            window.setContentSize(NSSize(width: 552, height: 552))
            window.center()
            window.setFrameAutosaveName("UsageMonitorPreferences")
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === standalone { standalone = nil; ticker?.invalidate(); ticker = nil }
        if let window = notification.object as? NSWindow, window === settingsWindow {
            settingsWindow = nil
        }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Finder / Spotlight must still work if macOS hides the entire status item.
        guard model != nil, popover != nil, !popover.isShown else { return true }
        if let settingsWindow, settingsWindow.isVisible {
            settingsWindow.makeKeyAndOrderFront(nil)
            return true
        }
        showOverviewWindow()
        return true
    }
    private func showOverviewWindow() {
        model.tick(wake: true)
        if standalone == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 382, height: 280),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "Codex Radar"
            window.delegate = self
            window.isReleasedWhenClosed = false
            let maxHeight = max(150, min(555, (NSScreen.main?.visibleFrame.height ?? 720) - 170))
            let host = NSHostingView(rootView: Panel(model: model, maxHeight: maxHeight) { [weak window] size in
                DispatchQueue.main.async {
                    if let window, window.contentLayoutRect.size != size { window.setContentSize(size) }
                }
            })
            window.contentView = host
            window.setContentSize(host.fittingSize)
            window.center()
            standalone = window
        }
        NSApp.activate(ignoringOtherApps: true)
        standalone?.makeKeyAndOrderFront(nil)
        startTicker()
    }
    func applicationWillTerminate(_ notification: Notification) {
        layoutTask?.cancel()
        model?.stop()
        ticker?.invalidate()
    }
    @objc func wake() {
        model.tick(wake: true)
        model.scheduleRadar()
    }
    private func makePanel(height: CGFloat) -> Panel {
        Panel(model: model, maxHeight: height) { [weak self] size in
            DispatchQueue.main.async {
                guard let popover = self?.popover, size.width > 0, size.height > 0 else { return }
                let ideal = NSSize(width: ceil(size.width), height: ceil(size.height))
                if popover.contentSize != ideal { popover.contentSize = ideal }
            }
        }
    }
    @objc func togglePanel() {
        guard let button = status.button else { return }
        if popover.isShown { popover.performClose(nil); return }
        standalone?.close()
        model.tick(wake: true)
        if let screen = button.window?.screen {
            (popover.contentViewController as? NSHostingController<Panel>)?.rootView =
                makePanel(height: max(150, min(555, screen.visibleFrame.height - 170)))
        }
        if let view = popover.contentViewController?.view {
            view.layoutSubtreeIfNeeded()
            popover.contentSize = view.fittingSize
        }
        var target = button.bounds
        target.size.width = max(1, target.width - (placement?.trailingGap ?? 0))
        popover.show(relativeTo: target, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        startTicker()
    }
    private func startTicker() {
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.model.now = .now }
        }
        ticker?.tolerance = 2
    }
    func popoverDidClose(_ notification: Notification) { ticker?.invalidate(); ticker = nil }
    func redraw(settled: Bool = false) {
        guard let button = status.button else { return }
        let label = StatusLabel(model: model)
        button.toolTip = label.tooltip
        button.setAccessibilityLabel(label.tooltip)
        let changed = label.key != art?.key
        if changed { art = MenuArt(label) }
        guard let art, let screen = button.window?.screen ?? NSScreen.main else { return }
        let frame = button.window?.frame ?? .zero
        let atTop = abs(frame.maxY - screen.frame.maxY) <= 3 && frame.intersects(screen.frame)
        if atTop, let current = button.image, settled {
            let inset = frame.width - current.size.width
            if (0...36).contains(inset) { menuPadding = inset }
        }
        if settled && !atTop && !frame.isEmpty {
            // AppKit can park the button offscreen. Stay compact for this menu owner,
            // instead of oscillating between widths after each resize notification.
            pressure = pressure == .wide ? .numbers : .icon
        }
        let mode = model.settings.menuLayout ?? .automatic
        let next = MenuPlacement.choose(preference: mode, widths: art.widths, frame: screen.frame,
                                        cutout: screen.cameraRange, anchor: atTop ? frame.maxX : nil,
                                        chrome: menuPadding, minimumStyle: pressure)
        guard changed || placement != next else { return }
        placement = next
        button.image = art.render(next)
        requestLayout()
    }
}
