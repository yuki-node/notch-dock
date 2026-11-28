import AppKit
import SwiftUI

// Run in a macOS GUI session. Sends events only to this test window.
@main
@MainActor
struct DrawerClickTests {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let state = DrawerState()
        state.trusted = true
        state.items = [MenuExtra(name: "Fixture", appName: "Fixture", appIcon: nil, element: nil,
                                 window: nil, frame: nil, obscured: true)]
        var clicks: [MenuExtraClick] = []
        let drawer = DrawerView(state: state, open: { _, click in clicks.append(click) },
                                authorize: {}, refresh: {})
        let host = NSHostingController(rootView: drawer)
        let window = NSWindow(contentViewController: host)
        window.center()
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        func tile(in view: NSView) -> NSButton? {
            if let b = view as? NSButton, b.accessibilityLabel() == "打开Fixture" { return b }
            return view.subviews.lazy.compactMap { tile(in: $0) }.first
        }
        guard let button = tile(in: host.view) else { fatalError("Missing fixture button") }
        let point = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        func send(_ type: NSEvent.EventType, flags: NSEvent.ModifierFlags = []) {
            let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags,
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil,
                                           eventNumber: 1, clickCount: 1, pressure: 1)!
            window.sendEvent(event)
        }
        send(.rightMouseDown)
        precondition(clicks.isEmpty)
        send(.rightMouseUp)
        precondition(clicks == [.secondary])
        send(.leftMouseDown, flags: .control)
        send(.leftMouseUp, flags: .control)
        precondition(clicks == [.secondary, .secondary])
        button.performClick(nil)
        precondition(clicks == [.secondary, .secondary, .primary])
        print("Drawer tile received right click, Control-click, and primary activation")
    }
}
