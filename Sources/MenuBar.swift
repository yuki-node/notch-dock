import AppKit
import ApplicationServices

// AX and WindowServer both use a top-left origin, including on secondary displays.
struct MenuBarLayout {
    let display: CGRect
    let notch: CGRect?
    let menuHeight: CGFloat

    let rightEdge: CGFloat

    init(display: CGRect, notch: CGRect?, menuHeight: CGFloat, rightEdge: CGFloat? = nil) {
        self.display = display
        self.notch = notch
        self.menuHeight = menuHeight
        self.rightEdge = rightEdge ?? display.maxX
    }

    init(screen: NSScreen) {
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! NSNumber
        self.init(display: CGDisplayBounds(number.uint32Value), screenFrame: screen.frame,
                  visibleFrame: screen.visibleFrame, leftArea: screen.auxiliaryTopLeftArea,
                  rightArea: screen.auxiliaryTopRightArea, topInset: screen.safeAreaInsets.top,
                  statusBarHeight: NSStatusBar.system.thickness)
    }

    init(display: CGRect, screenFrame: CGRect, visibleFrame: CGRect, leftArea: CGRect?,
         rightArea: CGRect?, topInset: CGFloat, statusBarHeight: CGFloat) {
        let reservedHeight = screenFrame.maxY - visibleFrame.maxY
        let height = max(reservedHeight, topInset, statusBarHeight)
        guard topInset > 0, let leftArea, let rightArea, rightArea.minX > leftArea.maxX else {
            self.init(display: display, notch: nil, menuHeight: height)
            return
        }
        // AppKit reports the auxiliary rectangles in global logical points.
        let offset = display.minX - screenFrame.minX
        let camera = CGRect(x: leftArea.maxX + offset, y: display.minY,
                            width: rightArea.minX - leftArea.maxX, height: topInset)
        self.init(display: display, notch: camera, menuHeight: height,
                  rightEdge: min(display.maxX, rightArea.maxX + offset))
    }

    func isInMenuBand(_ frame: CGRect) -> Bool {
        // Windows and AX buttons may have different heights. Their centers must
        // lie inside this display's measured menu strip.
        !frame.isEmpty && frame.minY >= display.minY - 1 &&
        frame.midY >= display.minY && frame.midY <= display.minY + menuHeight
    }

    func appKitFrame(for frame: CGRect, on screenFrame: CGRect) -> CGRect {
        CGRect(x: screenFrame.minX + frame.minX - display.minX,
               y: screenFrame.maxY - (frame.maxY - display.minY),
               width: frame.width, height: frame.height)
    }

    func isObscured(_ frame: CGRect?, onScreen: Bool?, menuEnd: CGFloat?) -> Bool {
        guard let frame, !frame.isEmpty, onScreen != false else { return true }
        if !display.contains(frame) || notch?.intersects(frame) == true { return true }
        return menuEnd.map { frame.minX < $0 && isInMenuBand(frame) } ?? false
    }
}

private func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
    return value
}

private func children(_ element: AXUIElement) -> [AXUIElement] {
    attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
}

private func elementFrame(_ element: AXUIElement) -> CGRect? {
    guard let position = attribute(element, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
          let size = attribute(element, kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
    var point = CGPoint.zero
    var dimensions = CGSize.zero
    guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
          AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { return nil }
    return CGRect(origin: point, size: dimensions)
}

struct StatusWindow {
    let id: CGWindowID
    let pid: pid_t
    let frame: CGRect
    let onScreen: Bool
    let title: String?

    static func list(layout: MenuBarLayout, ownWindow: CGWindowID) -> [Self] {
        let rows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []
        // Bind the window-level filter to our real NSStatusItem on this version of macOS.
        let own = rows.first { ($0[kCGWindowNumber as String] as? UInt32) == ownWindow }
        let level = own?[kCGWindowLayer as String] as? Int ?? Int(CGWindowLevelForKey(.statusWindow))
        return rows.compactMap { row in
            guard row[kCGWindowLayer as String] as? Int == level,
                  let id = row[kCGWindowNumber as String] as? UInt32,
                  let pid = row[kCGWindowOwnerPID as String] as? Int32,
                  pid != ProcessInfo.processInfo.processIdentifier,
                  let rect = row[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: rect),
                  layout.isInMenuBand(frame), frame.width >= 2, frame.width < layout.display.width / 2
            else { return nil }
            return Self(id: id, pid: pid, frame: frame, onScreen: row[kCGWindowIsOnscreen as String] as? Bool ?? false,
                        title: row[kCGWindowName as String] as? String)
        }
    }
}

enum MenuExtraClick {
    case primary
    case secondary
}

// The snapshot crosses queues by value. AppKit only draws its image on the main thread.
struct MenuExtra: Identifiable, @unchecked Sendable {
    let id = UUID()
    let name: String
    let appName: String
    let appIcon: NSImage?
    let element: AXUIElement?
    let window: StatusWindow?
    let frame: CGRect?
    let obscured: Bool

    func press(_ click: MenuExtraClick = .primary) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        if click == .secondary {
            if postMouseClick(.secondary) { return true }
            guard let element else { return false }
            let result = AXUIElementPerformAction(element, kAXShowMenuAction as CFString)
            return result == .success || result == .cannotComplete
        }
        if let element {
            let result = AXUIElementPerformAction(element, kAXPressAction as CFString)
            // Some applications track an open menu synchronously. Never issue a second click on timeout.
            if result == .success || result == .cannotComplete { return true }
            if result == .actionUnsupported || result == .notImplemented {
                let show = AXUIElementPerformAction(element, kAXShowMenuAction as CFString)
                if show == .success || show == .cannotComplete { return true }
            }
        }
        return postMouseClick(.primary)
    }

    private func postMouseClick(_ click: MenuExtraClick) -> Bool {
        // Custom status views may expose a WindowServer window but no AX action.
        // Revalidate its owner and geometry before addressing the click to that window.
        guard let window, let rows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]],
              let row = rows.first(where: { $0[kCGWindowNumber as String] as? UInt32 == window.id }),
              row[kCGWindowOwnerPID as String] as? Int32 == window.pid,
              let rect = row[kCGWindowBounds as String] as? NSDictionary,
              let live = CGRect(dictionaryRepresentation: rect), !live.isEmpty else { return false }
        let source = CGEventSource(stateID: .privateState)
        let point = CGPoint(x: live.midX, y: live.midY)
        let mouse: CGMouseButton = click == .secondary ? .right : .left
        let downType: CGEventType = click == .secondary ? .rightMouseDown : .leftMouseDown
        let upType: CGEventType = click == .secondary ? .rightMouseUp : .leftMouseUp
        guard let down = CGEvent(mouseEventSource: source, mouseType: downType, mouseCursorPosition: point, mouseButton: mouse),
              let up = CGEvent(mouseEventSource: source, mouseType: upType, mouseCursorPosition: point, mouseButton: mouse)
        else { return false }
        for event in [down, up] {
            event.flags = []
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window.id))
            event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window.id))
            if let numberField = CGEventField(rawValue: 51) {
                event.setIntegerValueField(numberField, value: Int64(window.id))
            }
            event.postToPid(window.pid)
        }
        return true
    }
}

enum MenuBarReader {
    // Called on a worker queue so a busy application never blocks the drawer.
    static func scan(layout: MenuBarLayout, otherDisplays: [CGRect], ownWindow: CGWindowID, frontPID: pid_t?) -> [MenuExtra] {
        let windows = StatusWindow.list(layout: layout, ownWindow: ownWindow)
        var menuEnd: CGFloat?
        if let pid = frontPID {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.18)
            if let menu = attribute(app, kAXMenuBarAttribute), CFGetTypeID(menu) == AXUIElementGetTypeID() {
                menuEnd = children(menu as! AXUIElement).compactMap(elementFrame)
                    .filter { layout.isInMenuBand($0) && layout.display.intersects($0) }.map(\.maxX).max()
            }
        }

        let running = NSWorkspace.shared.runningApplications
        let apps = running.filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        let queue = OperationQueue()
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = 6
        let collected = Results()
        let boundary = menuEnd
        for app in apps {
            let owned = windows.filter { $0.pid == app.processIdentifier }
            queue.addOperation {
                let items = read(app: app, windows: owned, layout: layout, otherDisplays: otherDisplays, menuEnd: boundary)
                collected.append(items)
            }
        }
        queue.waitUntilAllOperationsAreFinished()
        return collected.items.sorted {
            let lhs = $0.frame?.minX ?? -.infinity
            let rhs = $1.frame?.minX ?? -.infinity
            return lhs == rhs ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : lhs < rhs
        }
    }

    private final class Results: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var items: [MenuExtra] = []
        func append(_ batch: [MenuExtra]) {
            lock.lock()
            defer { lock.unlock() }
            items.append(contentsOf: batch)
        }
    }

    private static func read(app: NSRunningApplication, windows: [StatusWindow], layout: MenuBarLayout,
                             otherDisplays: [CGRect], menuEnd: CGFloat?) -> [MenuExtra] {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.22)
        var remaining = windows.filter { window in
            !otherDisplays.contains { $0.contains(CGPoint(x: window.frame.midX, y: window.frame.midY)) }
        }
        let appName = app.localizedName ?? app.bundleIdentifier ?? "菜单栏项目"
        var items: [MenuExtra] = []
        if let bar = attribute(root, kAXExtrasMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID() {
            let elements = children(bar as! AXUIElement)
            for element in elements {
                let frame = elementFrame(element)
                if let frame, otherDisplays.contains(where: { $0.contains(CGPoint(x: frame.midX, y: frame.midY)) }) { continue }
                // A process can own multiple extras. Never match by PID alone.
                let index = remaining.firstIndex { w in
                    guard let f = frame else { return false }
                    return abs(f.midX - w.frame.midX) <= 2 && abs(f.midY - w.frame.midY) <= 3
                }
                let window = index.map { remaining.remove(at: $0) }
                let label = [kAXDescriptionAttribute, kAXTitleAttribute, kAXHelpAttribute, kAXIdentifierAttribute]
                    .lazy.compactMap { attribute(element, $0) as? String }.first { !$0.isEmpty }
                let bounds = window?.frame ?? frame
                items.append(MenuExtra(name: label ?? window?.title ?? appName, appName: appName, appIcon: app.icon,
                                       element: element, window: window, frame: bounds,
                                       obscured: layout.isObscured(bounds, onScreen: window?.onScreen, menuEnd: menuEnd)))
            }
        }
        for window in remaining {
            items.append(MenuExtra(name: window.title.flatMap { $0.isEmpty ? nil : $0 } ?? appName, appName: appName,
                                   appIcon: app.icon, element: nil, window: window, frame: window.frame,
                                   obscured: layout.isObscured(window.frame, onScreen: window.onScreen, menuEnd: menuEnd)))
        }
        return items
    }
}
