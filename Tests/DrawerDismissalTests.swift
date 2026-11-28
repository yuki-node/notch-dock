import AppKit

// GUI integration test. Start the installed app and run this test from a
// process allowed to post mouse events. It clicks only NotchDock and its own window.

func spin(_ seconds: TimeInterval) {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if let e = NSApp.nextEvent(matching: .any, until: deadline, inMode: .default, dequeue: true) { NSApp.sendEvent(e) }
    }
}
func expect(_ ok: Bool, _ msg: String) {
    if !ok { print("FAIL " + msg); exit(1) }
    print("PASS " + msg)
}

final class ClickTarget: NSView {
    var received = 0
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { received += 1 }
    override func rightMouseDown(with event: NSEvent) { received += 1 }
}

let testApp = NSApplication.shared
testApp.setActivationPolicy(.accessory)
testApp.finishLaunching()
let panel = NSPanel(contentRect: CGRect(x: 100,y: 250,width: 170,height: 80),
                    styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
panel.level = .floating
panel.hidesOnDeactivate = false
let target = ClickTarget()
panel.contentView = target
panel.orderFrontRegardless()
spin(0.3)

guard let bundle = NSRunningApplication.runningApplications(withBundleIdentifier: "app.notchdock.NotchDock").first else {
    print("Start NotchDock before running the drawer dismissal test.")
    exit(1)
}
let pid = bundle.processIdentifier
let previous = CGEvent(source:nil)?.location

func visibleWindows() -> [(Int, CGRect)] {
    let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly,0) as? [[String:Any]] ?? []
    return rows.compactMap { r in
        guard r[kCGWindowOwnerPID as String] as? Int32 == pid, let layer = r[kCGWindowLayer as String] as? Int,
              let rect = r[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: rect) else { return nil }
        return (layer,frame)
    }
}
func drawer() -> CGRect? { visibleWindows().first { $0.1.width >= 350 && $0.1.height >= 70 }?.1 }
func entry() -> CGRect? {
    visibleWindows().first { (25...26).contains($0.0) && (18...44).contains($0.1.width) && $0.1.height <= 45 }?.1
}
func click(_ point: CGPoint, owner: pid_t, right: Bool = false) {
    let cocoa = CGPoint(x:point.x,y:CGDisplayBounds(CGMainDisplayID()).height-point.y)
    let id = NSWindow.windowNumber(at:cocoa,belowWindowWithWindowNumber:0)
    let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly,0) as? [[String:Any]] ?? []
    guard list.contains(where: { $0[kCGWindowNumber as String] as? Int == id && $0[kCGWindowOwnerPID as String] as? Int32 == owner }) else {
        print("FAIL target not under mouse"); exit(1)
    }
    for type: CGEventType in (right ? [.rightMouseDown,.rightMouseUp] : [.leftMouseDown,.leftMouseUp]) {
        let e = CGEvent(mouseEventSource:nil,mouseType:type,mouseCursorPosition:point,mouseButton:right ? .right : .left)!
        e.flags = []
        e.setIntegerValueField(.mouseEventClickState,value:1)
        e.post(tap:.cghidEventTap)
        spin(0.07)
    }
    spin(0.35)
}
func toggle() {
    guard let f = entry() else { expect(false,"entry present"); return }
    click(CGPoint(x:f.midX,y:f.midY),owner:pid)
}
func run() {
    defer { if let previous { CGWarpMouseCursorPosition(previous) }; panel.orderOut(nil) }
    if drawer() != nil { toggle() }
    for right in [false,true,false] {
        toggle()
        guard let frame = drawer() else { expect(false,"drawer opens"); return }
        // The upper left heading is non-interactive in both the permission and item layouts.
        click(CGPoint(x:frame.minX+45,y:frame.minY+36),owner:pid)
        expect(drawer() != nil,"inside click keeps drawer open")
        let before = target.received
        let center = CGPoint(x:panel.frame.midX,y:CGDisplayBounds(CGMainDisplayID()).height-panel.frame.midY)
        click(center,owner:getpid(),right:right)
        expect(target.received == before + 1,"outside click reaches other application")
        expect(drawer() == nil,"outside click dismisses drawer")
    }
    toggle()
    expect(drawer() != nil,"entry can reopen drawer")
    toggle()
    expect(drawer() == nil,"entry closes without reopening")
}
run()
