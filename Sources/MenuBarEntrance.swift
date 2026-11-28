import AppKit

enum DrawerGlyph {
    static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setStroke()
            let body = NSBezierPath(roundedRect: NSRect(x: 1.5, y: 3, width: 15, height: 12),
                                    xRadius: 2.5, yRadius: 2.5)
            body.lineWidth = 1.7
            body.stroke()
            let handle = NSBezierPath()
            handle.move(to: NSPoint(x: 6, y: 15))
            handle.line(to: NSPoint(x: 7, y: 12.3))
            handle.line(to: NSPoint(x: 11, y: 12.3))
            handle.line(to: NSPoint(x: 12, y: 15))
            handle.lineJoinStyle = .round
            handle.lineWidth = 1.6
            handle.stroke()
            let pull = NSBezierPath()
            pull.move(to: NSPoint(x: 7, y: 7))
            pull.line(to: NSPoint(x: 11, y: 7))
            pull.lineCapStyle = .round
            pull.lineWidth = 1.7
            pull.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }()
}

struct MenuBarSlot {
    enum Owner { case native, system, other }
    let frame: CGRect
    let owner: Owner
}

enum EntrancePlacement: Equatable {
    case nativeVisible
    case noOverlay
    case overlay(CGRect)
    case reserveNativeSlot
}

extension MenuBarLayout {
    // Returns an AppKit-independent, top-left-origin button frame.
    func entrancePlacement(slots: [MenuBarSlot]) -> EntrancePlacement {
        let local = slots.filter { isInMenuBand($0.frame) && display.intersects($0.frame) }
        guard let notch, !local.isEmpty else { return .noOverlay }
        if local.contains(where: { $0.owner == .native && !isObscured($0.frame, onScreen: true, menuEnd: nil) }) {
            return .nativeVisible
        }
        // Other apps can keep status-level panels above fullscreen video even after the
        // menu bar retracts. Wait for a system status item on this display before drawing.
        guard local.contains(where: { $0.owner == .system }) else { return .noOverlay }
        let occupied = local.map(\.frame)
        let width: CGFloat = 24
        let height: CGFloat = 22
        // A point-based inset keeps the visual gap consistent across backing scales.
        let preferredX = min(notch.maxX + 10, rightEdge - width)
        guard preferredX >= notch.maxX else { return .reserveNativeSlot }
        // Match the centerline of the surrounding status items, including
        // half-point positions on Retina displays.
        let centers = occupied.map(\.midY).sorted()
        let y = max(display.minY, centers[centers.count / 2] - height / 2)
        var start = notch.maxX
        func button(inGapEndingAt end: CGFloat, beforeItem: Bool) -> CGRect? {
            guard end - start >= width else { return nil }
            let base = min(max(start, preferredX), end - width)
            // Match neighboring glyph spacing while keeping the entrance near the notch.
            let extraSpace = max(0, end - base - width - 7)
            let x = base + (beforeItem ? min(11, extraSpace) : 0)
            return CGRect(x: x, y: y, width: width, height: height)
        }
        for item in occupied.sorted(by: { $0.minX < $1.minX }) where item.maxX > start {
            if let slot = button(inGapEndingAt: min(item.minX, rightEdge), beforeItem: item.minX <= rightEdge) {
                return .overlay(slot)
            }
            start = max(start, item.maxX)
        }
        if let slot = button(inGapEndingAt: rightEdge, beforeItem: false) { return .overlay(slot) }
        return .reserveNativeSlot
    }
}

private final class EntranceButton: NSButton {
    var showOptions: ((NSView) -> Void)?
    override func rightMouseDown(with event: NSEvent) { showOptions?(self) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class EntrancePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

// The system can remove an NSStatusItem's window from the visible list while its
// NSStatusItem.isVisible remains true. Observe the actual menu-bar windows instead.
@MainActor
final class MenuBarEntrance {
    private var panels: [CGDirectDisplayID: NSPanel] = [:]
    private var timer: Timer?
    private var recoveryPosition: CGFloat?
    private var lastRecovery = -TimeInterval.infinity
    private let nativeItem: NSStatusItem
    private weak var target: NSObject?
    private let action: Selector
    private let options: (NSView) -> Void

    init(nativeItem: NSStatusItem, target: NSObject, action: Selector, options: @escaping (NSView) -> Void) {
        self.nativeItem = nativeItem
        self.target = target
        self.action = action
        self.options = options
    }

    func start() {
        update()
        NotificationCenter.default.addObserver(self, selector: #selector(screenConfigurationChanged(_:)),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let timer = Timer(timeInterval: 0.25, target: self, selector: #selector(update), userInfo: nil, repeats: true)
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @objc private func screenConfigurationChanged(_ notification: Notification) {
        update()
    }

    func button(on screen: NSScreen) -> NSView? {
        guard let id = screen.deviceDescription[.init("NSScreenNumber")] as? NSNumber,
              let panel = panels[id.uint32Value], panel.isVisible else { return nil }
        return panel.contentView
    }

    @objc private func update() {
        let screens = NSScreen.screens.filter { $0.auxiliaryTopRightArea != nil }
        guard !screens.isEmpty else {
            for panel in panels.values { panel.orderOut(nil) }
            return
        }
        // No screen pixels are requested. Window level, owner, and bounds are public metadata.
        let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let level = Int(CGWindowLevelForKey(.statusWindow))
        let pid = ProcessInfo.processInfo.processIdentifier
        let systemOwners = Set(["com.apple.controlcenter", "com.apple.systemuiserver"].flatMap {
            NSRunningApplication.runningApplications(withBundleIdentifier: $0).map(\.processIdentifier)
        })
        let slots: [MenuBarSlot] = rows.compactMap { row in
            guard row[kCGWindowLayer as String] as? Int == level,
                  (row[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let owner = row[kCGWindowOwnerPID as String] as? Int32,
                  let rect = row[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: rect) else { return nil }
            let kind: MenuBarSlot.Owner = owner == pid ? .native : (systemOwners.contains(owner) ? .system : .other)
            return MenuBarSlot(frame: frame, owner: kind)
        }
        var showing = Set<CGDirectDisplayID>()
        for screen in screens {
            let layout = MenuBarLayout(screen: screen)
            switch layout.entrancePlacement(slots: slots) {
            case .nativeVisible:
                recoveryPosition = nil
                continue
            case .noOverlay:
                continue
            case .reserveNativeSlot:
                reserveNativeSlot(in: layout)
                continue
            case .overlay(let frame):
                guard let number = screen.deviceDescription[.init("NSScreenNumber")] as? NSNumber else { continue }
                let id = number.uint32Value
                showing.insert(id)
                let panel = panels[id] ?? makePanel()
                panels[id] = panel
                let appearance = nativeItem.button?.effectiveAppearance
                if panel.appearance !== appearance { panel.appearance = appearance }
                let rect = layout.appKitFrame(for: frame, on: screen.frame)
                if panel.frame != rect { panel.setFrame(rect, display: true) }
                if !panel.isVisible { panel.orderFrontRegardless() }
            }
        }
        for (id, panel) in panels where !showing.contains(id) && panel.isVisible { panel.orderOut(nil) }
    }

    private func reserveNativeSlot(in layout: MenuBarLayout) {
        guard let notch = layout.notch, let name = nativeItem.autosaveName else { return }
        let now = ProcessInfo.processInfo.systemUptime
        // Allow AppKit and WindowServer to complete a relayout before measuring again.
        // If even the rightmost slot was unavailable, pace subsequent retries
        // to avoid churning the menu bar while the system is changing Spaces.
        let delay: TimeInterval = recoveryPosition == 0 ? 30 : 2
        guard now - lastRecovery >= delay else { return }
        let nearNotch = max(0, layout.display.maxX - notch.maxX - 2.5 * layout.menuHeight)
        let position = recoveryPosition.map { $0 <= 64 ? 0 : floor($0 / 2) } ?? nearNotch
        lastRecovery = now
        recoveryPosition = position
        // AppKit restores the preferred distance from the right edge when the
        // item is registered again. Change only our own item's saved position.
        nativeItem.isVisible = false
        UserDefaults.standard.set(Double(position), forKey: "NSStatusItem Preferred Position " + name)
        nativeItem.isVisible = true
    }

    private func makePanel() -> NSPanel {
        let panel = EntrancePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                  backing: .buffered, defer: false)
        panel.level = .init(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        // A fully clear pixel can pass mouse hits through a borderless window.
        // Use one alpha step so the space inside the outline is clickable too.
        panel.backgroundColor = NSColor.black.withAlphaComponent(1.0 / 255)
        panel.hasShadow = false
        panel.isMovable = false
        let button = EntranceButton(image: DrawerGlyph.image, target: target, action: action)
        button.imageScaling = .scaleNone
        button.isBordered = false
        button.contentTintColor = .labelColor
        button.toolTip = "NotchDock · 展开菜单栏图标"
        button.setAccessibilityLabel("NotchDock，展开菜单栏图标")
        button.showOptions = options
        panel.contentView = button
        return panel
    }
}
