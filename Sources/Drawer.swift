import SwiftUI
import ScreenCaptureKit

@MainActor
final class DrawerState: ObservableObject {
    @Published var items: [MenuExtra] = []
    @Published var pictures: [CGWindowID: NSImage] = [:]
    @Published var trusted = false
    @Published var busy = false
    @Published var showAll = false
    private var generation = 0
    private var captureTask: Task<Void, Never>?

    func refresh(screen: NSScreen, ownWindow: CGWindowID, frontPID: pid_t?) {
        invalidate()
        let version = generation
        trusted = AXIsProcessTrusted()
        items = []
        pictures = [:]
        guard trusted else { return }
        busy = true
        let layout = MenuBarLayout(screen: screen)
        let others = NSScreen.screens.filter { $0 != screen }.map { MenuBarLayout(screen: $0).display }
        DispatchQueue.global(qos: .userInitiated).async {
            let result = MenuBarReader.scan(layout: layout, otherDisplays: others, ownWindow: ownWindow, frontPID: frontPID)
            DispatchQueue.main.async {
                guard version == self.generation else { return }
                self.items = result
                self.busy = false
                if UserDefaults.standard.bool(forKey: "OriginalIcons"), CGPreflightScreenCaptureAccess() {
                    self.captureTask = Task { await self.loadPictures(result, version: version) }
                }
            }
        }
    }

    func invalidate() {
        generation += 1
        captureTask?.cancel()
        busy = false
    }

    private func loadPictures(_ items: [MenuExtra], version: Int) async {
        let wanted = Set(items.compactMap { $0.window?.id })
        guard !wanted.isEmpty,
              let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        else { return }
        for window in content.windows where wanted.contains(window.windowID) {
            guard version == generation, !Task.isCancelled else { return }
            let config = SCStreamConfiguration()
            config.width = max(1, min(480, Int(window.frame.width * 2)))
            config.height = max(1, min(96, Int(window.frame.height * 2)))
            config.showsCursor = false
            config.ignoreShadowsSingleWindow = true
            config.backgroundColor = .clear
            let filter = SCContentFilter(desktopIndependentWindow: window)
            if let cg = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config),
               generation == version, !Task.isCancelled {
                pictures[window.windowID] = NSImage(cgImage: cg, size: window.frame.size)
            }
        }
    }
}

struct DrawerView: View {
    @ObservedObject var state: DrawerState
    let open: (MenuExtra, MenuExtraClick) -> Void
    let authorize: () -> Void
    let refresh: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("NotchDock").font(.headline)
                Spacer()
                if state.trusted {
                    Picker("显示范围", selection: $state.showAll) {
                        Text("被遮挡").tag(false)
                        Text("全部").tag(true)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    Button(action: refresh) { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.borderless).disabled(state.busy).help("刷新菜单栏图标")
                        .accessibilityLabel("刷新菜单栏图标")
                }
            }
            Divider()
            if !state.trusted {
                Text("允许 NotchDock 操作菜单栏图标").font(.system(size: 14, weight: .semibold))
                Text("在「隐私与安全性 → 辅助功能」中开启 NotchDock，然后再点菜单栏按钮。")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("打开辅助功能设置", action: authorize).buttonStyle(.borderedProminent)
            } else if state.busy {
                HStack(spacing: 9) {
                    ProgressView().controlSize(.small)
                    Text("正在读取菜单栏…").foregroundStyle(.secondary)
                }.frame(minHeight: 48)
            } else {
                let shown = state.items.filter { state.showAll || $0.obscured }
                if shown.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(state.showAll ? "没有读到菜单栏图标" : "没有发现被遮挡的图标")
                        if !state.showAll {
                            Button("查看全部图标") { state.showAll = true }.buttonStyle(.link)
                        } else {
                            Text("可在应用启动后点右上方刷新。").font(.caption).foregroundStyle(.secondary)
                        }
                    }.frame(minHeight: 48)
                } else {
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 4) {
                            ForEach(shown) { item in
                                ExtraButton(item: item, picture: item.window.flatMap { state.pictures[$0.id] }) { open(item, $0) }
                            }
                        }.padding(2)
                    }
                }
            }
        }.padding(16).frame(width: 370, alignment: .leading)
    }
}

private struct ExtraButton: View {
    let item: MenuExtra
    let picture: NSImage?
    let action: (MenuExtraClick) -> Void
    @State private var hovered = false

    var body: some View {
        VStack(spacing: 6) {
            Group {
                if let image = picture ?? item.appIcon {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                } else {
                    Image(systemName: "menubar.rectangle").resizable().scaledToFit()
                }
            }.frame(width: 40, height: 25)
            Text(item.name).lineLimit(1).truncationMode(.tail).font(.system(size: 10))
        }
        .accessibilityHidden(true)
        .frame(width: 60, height: 52)
        .background(hovered ? Color.primary.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 7))
        .overlay {
            TileControl(label: item.name, help: item.name == item.appName ? item.name : item.appName + " · " + item.name,
                        activate: action)
        }
        .onHover { hovered = $0 }
    }
}

private struct TileControl: NSViewRepresentable {
    let label: String
    let help: String
    let activate: (MenuExtraClick) -> Void

    func makeNSView(context: Context) -> TileButton {
        let button = TileButton()
        button.title = ""
        button.isTransparent = true
        button.isBordered = false
        button.target = button
        button.action = #selector(TileButton.primary)
        return button
    }

    func updateNSView(_ button: TileButton, context: Context) {
        button.activate = activate
        button.toolTip = help
        button.setAccessibilityLabel("打开" + label)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: TileButton, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}

private final class TileButton: NSButton {
    var activate: ((MenuExtraClick) -> Void)?
    private var controlClick = false

    @objc func primary() { activate?(.primary) }

    override func mouseDown(with event: NSEvent) {
        controlClick = event.modifierFlags.contains(.control)
        if !controlClick { super.mouseDown(with: event) }
    }

    override func mouseUp(with event: NSEvent) {
        guard controlClick else { super.mouseUp(with: event); return }
        controlClick = false
        finishSecondary(event)
    }

    // Wait for release before dismissing the drawer so the user's mouse-up
    // cannot accidentally choose an item in the newly opened native menu.
    override func rightMouseDown(with event: NSEvent) {}
    override func rightMouseUp(with event: NSEvent) { finishSecondary(event) }

    private func finishSecondary(_ event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { activate?(.secondary) }
    }

    override func accessibilityPerformShowMenu() -> Bool {
        activate?(.secondary)
        return true
    }
}
