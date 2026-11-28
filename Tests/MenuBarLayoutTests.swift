import CoreGraphics

private extension MenuBarLayout {
    // Geometry fixtures represent visible system items unless a test supplies explicit owners.
    func entrancePlacement(occupied: [CGRect], native: [CGRect]) -> EntrancePlacement {
        entrancePlacement(slots: occupied.map { MenuBarSlot(frame: $0, owner: .system) }
            + native.map { MenuBarSlot(frame: $0, owner: .native) })
    }

    func spareEntrance(occupied: [CGRect], native: [CGRect]) -> CGRect? {
        if case let .overlay(frame) = entrancePlacement(occupied: occupied, native: native) { return frame }
        return nil
    }
}

@main
struct MenuBarLayoutTests {
    static func main() {
        let builtIn = MenuBarLayout(
            display: CGRect(x: 0, y: 0, width: 1512, height: 982),
            notch: CGRect(x: 666, y: 0, width: 180, height: 38),
            menuHeight: 38)
        func item(_ x: CGFloat, y: CGFloat = 0) -> CGRect {
            CGRect(x: x, y: y, width: 24, height: 24)
        }
        func hidden(_ x: CGFloat) -> Bool {
            builtIn.isObscured(item(x), onScreen: true, menuEnd: 350)
        }
        precondition(hidden(700))
        precondition(hidden(652)) // Only part of the item is behind the notch.
        precondition(!hidden(846))
        precondition(!hidden(600)) // A genuinely visible item left of the camera.
        precondition(hidden(120)) // The foreground app menu covers the extra.
        precondition(hidden(-10000))
        precondition(builtIn.isObscured(item(900), onScreen: false, menuEnd: nil))
        precondition(builtIn.isObscured(nil, onScreen: nil, menuEnd: nil))
        let external = MenuBarLayout(
            display: CGRect(x: -1920, y: -128, width: 1920, height: 1080),
            notch: nil, menuHeight: 24)
        precondition(external.isInMenuBand(item(-90, y: -128)))
        precondition(!external.isInMenuBand(item(-90, y: 0)))
        precondition(!external.isObscured(item(-90, y: -128), onScreen: true, menuEnd: -1600))
        let nextIcon = CGRect(x: 900, y: 0, width: 38, height: 37)
        let spare = builtIn.spareEntrance(occupied: [nextIcon], native: [])
        precondition(spare?.minX == 867 && spare?.midY == nextIcon.midY)
        precondition(builtIn.spareEntrance(occupied: [nextIcon], native: [nextIcon]) == nil)
        precondition(builtIn.spareEntrance(occupied: [], native: []) == nil) // hidden menu bar
        let measured = MenuBarLayout(display: builtIn.display, notch: CGRect(x: 663, y: 0, width: 185, height: 32), menuHeight: 38)
        precondition(measured.spareEntrance(occupied: [nextIcon], native: [])?.maxX == nextIcon.minX - 7)
        let closer = nextIcon.offsetBy(dx: -5, dy: 0)
        precondition(measured.spareEntrance(occupied: [closer], native: [])?.maxX == closer.minX - 7)
        let full = CGRect(x: 846, y: 0, width: 666, height: 37)
        precondition(builtIn.entrancePlacement(occupied: [full], native: []) == .reserveNativeSlot)
        // Repeated external menus can fill the last gap. Recover into the native row,
        // then leave its newly visible window alone on every subsequent scan.
        for _ in 0..<8 {
            precondition(measured.entrancePlacement(occupied: [full], native: []) == .reserveNativeSlot)
            precondition(measured.entrancePlacement(occupied: [full, nextIcon], native: [nextIcon]) == .nativeVisible)
            precondition(measured.entrancePlacement(occupied: [], native: []) == .noOverlay)
        }
        let first = CGRect(x: 846, y: 0, width: 32, height: 37)
        let last = CGRect(x: 910, y: 0, width: 600, height: 37)
        precondition(builtIn.spareEntrance(occupied: [last, first], native: [])?.maxX == last.minX - 7)
        precondition(external.spareEntrance(occupied: [nextIcon], native: []) == nil)
        let retina = MenuBarLayout(display: builtIn.display, notch: builtIn.notch, menuHeight: 32)
        // A 32 pt camera safe area produces 37 pt status windows on this MacBook.
        precondition(retina.isInMenuBand(CGRect(x: 900, y: 0, width: 38, height: 37)))
        // A narrow but usable first gap keeps the entrance in the bar.
        let tight = CGRect(x: 875, y: 0, width: 637, height: 37)
        precondition(builtIn.spareEntrance(occupied: [tight], native: [])?.maxX == tight.minX)

        // A status-level third-party panel can stay on screen throughout fullscreen playback.
        let persistent = MenuBarSlot(frame: nextIcon, owner: .other)
        let clock = MenuBarSlot(frame: item(1460), owner: .system)
        let otherScreenClock = MenuBarSlot(frame: item(-90, y: -128), owner: .system)
        let hidden = [persistent, otherScreenClock]
        precondition(builtIn.entrancePlacement(slots: hidden) == .noOverlay)
        guard case .overlay = builtIn.entrancePlacement(slots: hidden + [clock]) else {
            preconditionFailure("Revealing the menu bar should restore the entrance")
        }
        precondition(builtIn.entrancePlacement(slots: hidden) == .noOverlay)
        precondition(builtIn.entrancePlacement(slots: [MenuBarSlot(frame: full, owner: .other)]) == .noOverlay)

        let count = checkDisplayConfigurations()
        print("Menu-bar geometry passed, including \(count) simulated display configurations")
    }

    static func checkDisplayConfigurations() -> Int {
        // Logical point dimensions, not a model lookup table. Include asymmetric
        // cutouts, different scaled modes, and a large menu-bar setting.
        let modes: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (1280, 832, 148, 27, 32), (1440, 900, 162, 30, 36),
            (1512, 982, 185, 32, 37), (1728, 1117, 202, 36, 43),
            (1800, 1169, 216, 38, 52), (2056, 1329, 242, 43, 54)
        ]
        // The reference display is 1080 pt tall. AppKit and Quartz have opposite y axes.
        let origins = [CGPoint.zero, CGPoint(x: -2056, y: -160), CGPoint(x: 120, y: -1329),
                       CGPoint(x: 1920, y: 80), CGPoint(x: -400, y: 1080)]
        for (width, height, notchWidth, inset, barHeight) in modes {
            for origin in origins {
                let display = CGRect(origin: origin, size: CGSize(width: width, height: height))
                let screen = CGRect(x: origin.x, y: 1080 - display.maxY, width: width, height: height)
                let cutStart = floor(width * 0.44)
                let cutEnd = cutStart + notchWidth
                let left = CGRect(x: screen.minX, y: screen.maxY - inset, width: cutStart, height: inset)
                let right = CGRect(x: screen.minX + cutEnd, y: left.minY, width: width - cutEnd - 3, height: inset)
                let visible = CGRect(x: screen.minX, y: screen.minY, width: width, height: height - barHeight)
                let layout = MenuBarLayout(display: display, screenFrame: screen, visibleFrame: visible,
                                           leftArea: left, rightArea: right, topInset: inset, statusBarHeight: 24)
                precondition(layout.notch?.maxX == origin.x + cutEnd && layout.menuHeight == barHeight)
                precondition(layout.rightEdge == display.maxX - 3)
                let occupied = CGRect(x: right.minX + 62, y: display.minY, width: 32, height: barHeight)
                precondition(layout.isInMenuBand(occupied))
                guard let button = layout.spareEntrance(occupied: [occupied], native: []) else {
                    preconditionFailure("Missing entrance on simulated notched display")
                }
                precondition(button.minX == origin.x + cutEnd + 21 && display.contains(button))
                precondition(!button.intersects(occupied) && button.midY == occupied.midY)
                let native = layout.appKitFrame(for: button, on: screen)
                precondition(screen.contains(native) && native.minX == right.minX + 21)
                precondition(screen.maxY - native.maxY == button.minY - origin.y)
                let noCamera = MenuBarLayout(display: display, screenFrame: screen, visibleFrame: visible,
                                             leftArea: nil, rightArea: nil, topInset: 0, statusBarHeight: 24)
                precondition(noCamera.spareEntrance(occupied: [occupied], native: []) == nil)
            }
        }
        return modes.count * origins.count
    }
}
