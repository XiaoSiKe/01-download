import AppKit
import SwiftUI

enum Identity {
    static let name = "零一一键下载"
    static let smallSize = CGSize(width: 56, height: 56)
    static let panelSize = CGSize(width: 400, height: 394)
    static let positionKey = "floatingAnchor"
}

nonisolated enum Placement {
    static func frame(anchor: CGPoint, size: CGSize, area: CGRect) -> CGRect {
        let safe = area.insetBy(dx: 4, dy: 4)
        return CGRect(x: max(safe.minX, min(anchor.x - size.width, safe.maxX - size.width)),
                      y: max(safe.minY, min(anchor.y - size.height, safe.maxY - size.height)),
                      width: size.width, height: size.height)
    }
}

struct FloatingMark: View {
    let model: Manager
    let expand: () -> Void
    var body: some View {
        Button(action: expand) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.13), Color(white: 0.038)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .strokeBorder(.white.opacity(0.30)))
                    .overlay {
                        Image(nsImage: NSImage(named:"Mark") ?? NSImage())
                            .resizable().interpolation(.high).frame(width: 32, height: 32)
                    }
                    .frame(width: 51, height: 51)
                    .padding(.top, 4).padding(.trailing, 4)
                if !model.updates.isEmpty {
                    Text("\(model.updates.count)")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(.black).frame(width: 20, height: 20)
                        .background(.white, in: Circle()).overlay(Circle().strokeBorder(.black,lineWidth: 1.4))
                } else if model.busy && !model.checking {
                    Image(systemName: "arrow.down.circle.fill").font(.system(size: 17))
                        .foregroundStyle(.white, .black).background(.black, in: Circle())
                } else if model.issueCount > 0 && !model.busy {
                    Image(systemName: "exclamationmark.circle").font(.system(size: 17))
                        .foregroundStyle(.white).background(.black, in: Circle())
                }
            }.frame(width: Identity.smallSize.width,height: Identity.smallSize.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Identity.name + "，" + model.title + "，点击展开")
        .help(model.title + " · 单击展开，拖动移位，右键打开菜单")
    }
}

final class FloatPanel: NSPanel {
    var compact = true
    var toggle: () -> Void = {}
    var menuAction: () -> Void = {}
    var save: () -> Void = {}
    private var origin: NSPoint?
    private var mouse = NSPoint.zero
    private var moved = false
    override var canBecomeKey: Bool { true }
    override func sendEvent(_ event: NSEvent) {
        let point = event.locationInWindow
        switch event.type {
        case .rightMouseDown: menuAction(); return
        case .leftMouseDown where compact || (point.y > frame.height-46 && point.x < frame.width-151):
            origin = frame.origin
            mouse = convertPoint(toScreen: point)
            moved = false
        case .leftMouseDragged where origin != nil:
            let now = convertPoint(toScreen: point)
            let dx = now.x - mouse.x, dy = now.y - mouse.y
            if let origin, moved || hypot(dx,dy) > 3 {
                moved = true
                setFrameOrigin(.init(x: origin.x+dx, y: origin.y+dy))
            }
        case .leftMouseUp where origin != nil:
            let end = convertPoint(toScreen: point)
            let distance = hypot(end.x - mouse.x, end.y - mouse.y)
            if !moved, distance > 3, let origin {
                moved = true
                setFrameOrigin(.init(x: origin.x + end.x - mouse.x, y: origin.y + end.y - mouse.y))
            }
            origin = nil
            if moved { save() } else if compact { toggle() }
        case .keyDown where event.keyCode == 53 && !compact && attachedSheet == nil:
            toggle()
        default: super.sendEvent(event)
        }
    }
}

@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = Manager()
    private let window = FloatPanel(contentRect: .init(origin: .zero,size: Identity.smallSize),
        styleMask: [.borderless,.nonactivatingPanel], backing: .buffered, defer: false)
    private var anchor = NSPoint.zero
    private var status: NSStatusItem?
    private var background = CommandLine.arguments.contains("--scheduled")
    private var pending = false

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if background {
            guard model.schedule.enabled else { NSApp.terminate(nil); return }
            if let id = Bundle.main.bundleIdentifier,
               NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: {
                   $0.processIdentifier != getpid() && !$0.isTerminated
               }) {
                DistributedNotificationCenter.default().postNotificationName(Schedule.fire, object: nil,
                                                                              userInfo: nil, deliverImmediately: true)
                NSApp.terminate(nil)
                return
            }
        }
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(dailyCheck),
            name: Schedule.fire, object: nil, suspensionBehavior: .deliverImmediately)
        window.title = Identity.name
        window.isOpaque = false
        window.backgroundColor = .clear
        window.appearance = NSAppearance(named: .darkAqua)
        window.hasShadow = true
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.toggle = { [weak self] in self?.toggle() }
        window.save = { [weak self] in self?.savePosition() }
        window.menuAction = { [weak self] in self?.popup() }
        defaultPosition()
        if let value = UserDefaults.standard.string(forKey: Identity.positionKey) {
            anchor = NSPointFromString(value)
        }
        if background {
            dailyCheck()
        } else {
            display(true)
            model.refresh()
            model.setSchedule(model.schedule)
        }
    }

    private func defaultPosition() {
        if let screen = NSScreen.main {
            let area = screen.visibleFrame
            // 与零一网络的默认位置错开。
            anchor = NSPoint(x: area.maxX-28, y: area.midY+108)
        }
    }
    private func position() {
        var screen = NSScreen.screens.first { $0.frame.contains(.init(x: anchor.x-8,y: anchor.y-8)) }
        if screen == nil { defaultPosition(); screen = NSScreen.main }
        guard let screen else { return }
        let size = window.compact ? Identity.smallSize : Identity.panelSize
        window.setFrame(Placement.frame(anchor: anchor, size: size, area: screen.visibleFrame),display:true)
    }
    private func savePosition() {
        anchor = .init(x:window.frame.maxX, y:window.frame.maxY)
        position()
        anchor = .init(x:window.frame.maxX, y:window.frame.maxY)
        UserDefaults.standard.set(NSStringFromPoint(anchor),forKey: Identity.positionKey)
    }
    private func installStatusItem() {
        guard status == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let image = NSImage(named: "Mark")?.copy() as? NSImage {
            image.size = NSSize(width: 17,height: 17)
            image.isTemplate = true
            item.button?.image = image
        }
        item.button?.toolTip = Identity.name
        item.button?.target = self
        item.button?.action = #selector(statusClick)
        item.button?.sendAction(on: [.leftMouseUp,.rightMouseUp])
        status = item
    }
    @objc private func statusClick() {
        if NSApp.currentEvent?.type == .rightMouseUp { popup() } else { toggle() }
    }
    private func display(_ small: Bool) {
        background = false
        installStatusItem()
        window.compact = small
        let content: AnyView
        if small {
            content = AnyView(FloatingMark(model:model) { [weak self] in self?.display(false) })
        } else {
            content = AnyView(DownloadWindow(model:model) { [weak self] in self?.display(true) })
        }
        let host = NSHostingView(rootView: content)
        host.safeAreaRegions = []
        host.sizingOptions = []
        window.contentView = host
        position()
        window.invalidateShadow()
        window.orderFrontRegardless()
        if !small && !model.busy && (model.lastCheck?.timeIntervalSinceNow ?? -.infinity) < -300 {
            model.refresh()
        }
    }
    @objc private func toggle() { display(window.isVisible && !window.compact) }
    @objc private func popup() {
        let menu = NSMenu()
        func add(_ name: String, _ action: Selector) {
            let entry = menu.addItem(withTitle:name,action:action,keyEquivalent:"")
            entry.target = self
        }
        let info = menu.addItem(withTitle:model.title,action:nil,keyEquivalent:"")
        info.isEnabled = false
        menu.addItem(.separator())
        add(window.compact ? "展开面板" : "收起为悬浮图标",#selector(toggle))
        add("检查更新",#selector(refresh))
        add("打开下载目录",#selector(files))
        add("重置位置",#selector(reset))
        menu.addItem(.separator())
        add("退出零一一键下载",#selector(quit))
        menu.popUp(positioning:nil,at:NSEvent.mouseLocation,in:nil)
    }
    @objc private func refresh() { model.refresh() }
    @objc private func files() { model.showFiles() }
    @objc private func reset() { defaultPosition(); position(); savePosition() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func dailyCheck() {
        guard model.schedule.enabled, !pending else { return }
        if model.busy {
            pending = true
            Task {
                await model.waitUntilFinished()
                pending = false
                dailyCheck()
            }
            return
        }
        model.refresh(scheduled:true) { [weak self] found in
            guard let self, self.background else { return }
            if found { self.display(true) } else { NSApp.terminate(nil) }
        }
    }
    func applicationDidChangeScreenParameters(_ notification: Notification) {
        if window.isVisible { position() }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        display(false)
        return false
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if model.savingTime || (model.busy && !model.checking) {
            if window.compact { display(false) }
            model.errorMessage = model.changingApps ? "正在安装，请等待完成。" :
                (model.savingTime ? "正在保存提醒设置，请稍候。" : "正在处理安装包，可先点「停止」再退出。")
            return .terminateCancel
        }
        return .terminateNow
    }
}
