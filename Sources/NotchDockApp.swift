import AppKit
import SwiftUI
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private var status: NSStatusItem!
    private var entrance: MenuBarEntrance!
    private let popover = NSPopover()
    private let state = DrawerState()
    private var screen: NSScreen?
    private var frontPID: pid_t?
    private var trustTimer: Timer?
    private var fallback: NSPanel?
    private var outsideMouseMonitor: Any?
    private var localEventMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        status = NSStatusBar.system.statusItem(withLength: 18)
        status.autosaveName = "NotchDock"
        status.isVisible = true
        if let button = status.button {
            button.image = DrawerGlyph.image
            button.imageScaling = .scaleProportionallyDown
            button.toolTip = "NotchDock · 展开菜单栏图标"
            button.setAccessibilityLabel("NotchDock，展开菜单栏图标")
            button.target = self
            button.action = #selector(toggle(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        entrance = MenuBarEntrance(nativeItem: status, target: self, action: #selector(toggle(_:))) { [weak self] view in
            self?.dismiss()
            self?.options(from: view)
        }
        entrance.start()
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        popover.contentViewController = NSHostingController(rootView: drawer())
    }

    private func drawer() -> DrawerView {
        DrawerView(state: state, open: { [weak self] in self?.press($0, click: $1) },
                   authorize: { [weak self] in self?.authorize() }, refresh: { [weak self] in self?.reload() })
    }

    @objc private func toggle(_ sender: NSView) {
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            dismiss()
            options(from: sender)
        } else if popover.isShown || fallback?.isVisible == true {
            dismiss()
        } else {
            present(anchor: sender)
        }
    }

    private func present(anchor: NSView? = nil) {
        guard let target = anchor?.window?.screen ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main,
              let button = anchor ?? entrance.button(on: target) ?? status.button
        else { return }
        screen = target
        frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        state.showAll = false
        reload()
        // Finder can reopen the drawer even when macOS has pushed our own button off screen.
        let frame = button.window?.convertToScreen(button.convert(button.bounds, to: nil)) ?? .zero
        let layout = MenuBarLayout(screen: target)
        let globalFrame = CGRect(x: layout.display.minX + frame.minX - target.frame.minX,
                                 y: layout.display.minY + target.frame.maxY - frame.maxY,
                                 width: frame.width, height: frame.height)
        if button.window?.isVisible == true && !layout.isObscured(globalFrame, onScreen: true, menuEnd: nil) {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        } else {
            let host = NSHostingController(rootView: drawer())
            let panel = NSPanel(contentViewController: host)
            panel.title = "NotchDock"
            panel.styleMask = [.titled, .closable]
            panel.isReleasedWhenClosed = false
            panel.delegate = self
            panel.level = .floating
            panel.center()
            fallback = panel
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        }
        if popover.isShown || fallback?.isVisible == true {
            watchForOutsideClicks(anchor: button)
            watchTrust()
        }
    }

    private func watchForOutsideClicks(anchor: NSView) {
        removeClickMonitors()
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        // Global monitors observe clicks delivered to other apps. Local monitors
        // see our own windows. Neither should consume the user's outside click.
        outsideMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self, weak anchor] event in
            if self?.isAnchorClick(event, anchor: anchor) != true { self?.dismiss() }
        }
        localEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [clicks, .keyDown]) { [weak self, weak anchor] event in
            guard let self else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 {
                    self.dismiss()
                    return nil
                }
                return event
            }
            let drawerWindow = self.popover.isShown ? self.popover.contentViewController?.view.window : self.fallback
            if let window = event.window, window === drawerWindow { return event }
            // The entrance toggles on mouse-up. Closing it on mouse-down would reopen it.
            if !self.isAnchorClick(event, anchor: anchor) { self.dismiss() }
            return event
        }
    }

    private func isAnchorClick(_ event: NSEvent, anchor: NSView?) -> Bool {
        guard let anchor, let window = anchor.window, window.isVisible else { return false }
        let location = event.window?.convertPoint(toScreen: event.locationInWindow) ?? event.locationInWindow
        return window.convertToScreen(anchor.convert(anchor.bounds, to: nil)).contains(location)
    }

    private func removeClickMonitors() {
        if let outsideMouseMonitor { NSEvent.removeMonitor(outsideMouseMonitor) }
        if let localEventMonitor { NSEvent.removeMonitor(localEventMonitor) }
        outsideMouseMonitor = nil
        localEventMonitor = nil
    }

    private func watchTrust() {
        trustTimer?.invalidate()
        guard !state.trusted else { return }
        trustTimer = Timer.scheduledTimer(timeInterval: 1, target: self, selector: #selector(checkTrust), userInfo: nil, repeats: true)
    }

    @objc private func checkTrust() {
        guard popover.isShown || fallback?.isVisible == true else {
            trustTimer?.invalidate()
            return
        }
        if AXIsProcessTrusted() {
            trustTimer?.invalidate()
            reload()
        }
    }

    private func reload() {
        guard let screen else { return }
        let window = status.button?.window?.windowNumber ?? 0
        state.refresh(screen: screen, ownWindow: CGWindowID(max(0, window)), frontPID: frontPID)
    }

    private func authorize() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        openSettings("Privacy_Accessibility")
    }

    private func openSettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane) {
            NSWorkspace.shared.open(url)
        }
    }

    private func dismiss() {
        popover.performClose(nil)
        fallback?.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === fallback else { return }
        fallback = nil
        endPresentation()
    }

    func popoverDidClose(_ notification: Notification) {
        endPresentation()
    }

    private func endPresentation() {
        removeClickMonitors()
        trustTimer?.invalidate()
        trustTimer = nil
        state.invalidate()
    }

    private func press(_ item: MenuExtra, click: MenuExtraClick) {
        dismiss()
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = item.press(click)
            if !ok {
                DispatchQueue.main.async {
                    if click == .secondary && AXIsProcessTrusted() {
                        self.notice("无法打开“" + item.name + "”的右键菜单", "请刷新后重试。部分菜单栏项目只提供左键操作。")
                    } else {
                        self.notice("未能打开“" + item.name + "”", "请确认辅助功能权限仍已开启，并刷新菜单栏图标后重试。")
                    }
                }
            }
        }
    }

    private func notice(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private func options(from button: NSView) {
        let menu = NSMenu()
        let original = menu.addItem(withTitle: "显示原始菜单栏图标", action: #selector(togglePictures), keyEquivalent: "")
        original.target = self
        original.state = UserDefaults.standard.bool(forKey: "OriginalIcons") ? .on : .off
        let login = menu.addItem(withTitle: "登录时打开", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出 NotchDock", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        if let native = status.button, button === native {
            status.menu = menu
            native.performClick(nil)
            status.menu = nil
        } else {
            menu.popUp(positioning: nil, at: .init(x: 0, y: button.isFlipped ? button.bounds.maxY : 0), in: button)
        }
    }

    @objc private func togglePictures() {
        let enable = !UserDefaults.standard.bool(forKey: "OriginalIcons")
        UserDefaults.standard.set(enable, forKey: "OriginalIcons")
        if enable, !CGPreflightScreenCaptureAccess(), !CGRequestScreenCaptureAccess() {
            openSettings("Privacy_ScreenCapture")
        }
    }

    @objc private func toggleLogin() {
        do {
            switch SMAppService.mainApp.status {
            case .enabled: try SMAppService.mainApp.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default: try SMAppService.mainApp.register()
            }
        } catch {
            notice("无法更改登录项", "请先把 NotchDock 拖入「应用程序」再打开。\n" + error.localizedDescription)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if status != nil, !popover.isShown, fallback?.isVisible != true { present() }
        return false
    }
}

@main
enum NotchDockApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
