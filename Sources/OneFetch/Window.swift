import SwiftUI

private typealias LocalState<Value> = SwiftUI.State<Value>
private let muted = Color(white: 0.685)
private let edge = Color.white.opacity(0.105)

struct DownloadWindow: View {
    @Bindable var model: Manager
    var collapse: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            header
            summary
            VStack(spacing: 0) {
                ForEach(model.rows) { row in
                    SoftwareRow(row: row, model: model)
                    if row.id != .chat {
                        Rectangle().fill(edge).frame(height: 0.5).padding(.horizontal, 14)
                    }
                }
            }
            .background(Color.white.opacity(0.036), in: .rect(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.085)))
            ScheduleControl(model: model)
            actions
        }
        .padding(.horizontal, 19)
        .padding(.top, 13)
        .padding(.bottom, 19)
        .frame(width: 400)
        .foregroundStyle(Color.white)
        .background(LinearGradient(colors: [Color(white: 0.106), Color(white: 0.066), Color(white: 0.054)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
        .clipShape(.rect(cornerRadius: 23, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 23, style: .continuous).strokeBorder(.white.opacity(0.21)))
        .tint(.white)
        .environment(\.colorScheme, .dark)
        .alert("零一一键下载", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("知道了") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var header: some View {
        HStack(spacing: 3) {
            Image(nsImage: NSImage(named: "Mark") ?? NSImage())
                .resizable().interpolation(.high).frame(width: 23, height: 23)
                .padding(.leading, 1).padding(.trailing, 5).accessibilityHidden(true)
            Text("零一一键下载").font(.system(size: 14.5, weight: .semibold)).tracking(0.6)
            Spacer()
            if !model.targets.isEmpty && !model.busy {
                icon("arrow.clockwise", "检查更新") { model.refresh() }.keyboardShortcut("r")
            }
            icon("folder", "打开下载目录", help: model.locations.downloads.path, action: model.showFiles)
                .keyboardShortcut("o")
            Rectangle().fill(Color.white.opacity(0.14)).frame(width: 1, height: 12).padding(.horizontal, 5)
            icon("minus", "收起为悬浮图标", action: collapse)
            icon("xmark", "退出零一一键下载") { NSApp.terminate(nil) }
        }
        .padding(.trailing, -5)
        .frame(height: 32)
    }

    private func icon(_ symbol: String, _ title: String, help: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13.5, weight: .medium)).frame(width: 28, height: 28)
        }
        .buttonStyle(KeyStyle(flat: true))
        .help(help ?? title).accessibilityLabel(title)
    }

    private var summary: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 7) {
                Text(model.title)
                    .font(.system(size: 25, weight: .semibold)).tracking(0.15)
                    .lineLimit(1).minimumScaleFactor(0.77)
                Text(model.summary)
                    .font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(muted)
                    .lineLimit(1).minimumScaleFactor(0.87)
                    .help(model.summary)
            }
            Spacer(minLength: 1)
            StatusRing(model: model).padding(.trailing, 5)
        }
        .padding(.horizontal, 2)
        .frame(height: 87)
    }

    private var actions: some View {
        HStack(spacing: 10) {
            if model.busy {
                if model.checking {
                    key("一键下载 3 款", "arrow.down.to.line", primary: false) {}
                        .disabled(true)
                    key("正在检查", "ellipsis", primary: false) {}.disabled(true)
                } else {
                    key("下载目录", "folder", primary: false, action: model.showFiles)
                    key(model.changingApps ? "正在安装" : "停止", model.changingApps ? "ellipsis" : "stop.fill",
                        primary: false, action: model.cancel).disabled(model.changingApps)
                }
            } else {
                key("一键下载 3 款", "arrow.down.to.line", primary: model.targets.isEmpty) {
                    model.run(Product.allCases, install: false)
                }
                .help("只保存三个正式版安装包。同版本文件通过校验后会直接复用。")
                if model.targets.isEmpty {
                    key("检查更新", "arrow.clockwise", primary: false) { model.refresh() }
                        .keyboardShortcut("r")
                } else {
                    key(model.updateTitle, "arrow.triangle.2.circlepath", primary: true) {
                        model.run(model.targets, install: true)
                    }
                    .help(model.targets.map(\.rawValue).joined(separator: "、") + "。更新时会重启运行中的应用。")
                }
            }
        }.frame(height: 41)
    }

    private func key(_ text: String, _ symbol: String, primary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                Text(text).font(.system(size: 13.5, weight: .semibold))
            }.frame(maxWidth: .infinity).frame(height: 41)
        }.buttonStyle(KeyStyle(primary: primary))
    }
}

private struct KeyStyle: ButtonStyle {
    var primary = false
    var flat = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduce
    @LocalState private var hover = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: flat ? 8 : 11, style: .continuous)
        return configuration.label
            .foregroundStyle(primary ? .black : Color.white.opacity(flat && !hover ? 0.82 : 1))
            .background(shape.fill(primary ? Color(white: hover ? 0.875 : 0.966)
                                   : .white.opacity(hover && enabled ? 0.12 : (flat ? 0 : 0.06))))
            .overlay(shape.strokeBorder(!primary && !flat ? edge : .clear))
            .contentShape(shape)
            .opacity(enabled ? (configuration.isPressed ? 0.67 : 1) : 0.5)
            .scaleEffect(configuration.isPressed && !reduce ? 0.978 : 1)
            .animation(reduce ? nil : .easeOut(duration: 0.11), value: configuration.isPressed)
            .onHover { hover = $0 }
    }
}

/// 从正上方按列表顺序排列，三段分别反映三款应用的实际状态。
private struct StatusRing: View {
    let model: Manager
    @Environment(\.accessibilityReduceMotion) private var reduce

    private func amount(_ row: RowState) -> Double {
        if row.ready { return 1 }
        if case .downloading(let bytes) = row.phase, let size = row.check.release?.size {
            return min(1, max(0, Double(bytes) / Double(size)))
        }
        return 0
    }

    private var icon: String {
        if model.busy { return model.checking ? "ellipsis" : (model.downloading ? "arrow.down" : "checkmark.shield") }
        if model.issueCount > 0 { return "exclamationmark" }
        if model.rows.contains(where: { $0.phase == .stopped }) { return "stop.fill" }
        if model.rows.contains(where: { $0.phase == .saved }) { return "folder" }
        return model.targets.isEmpty ? "checkmark" : "arrow.up"
    }

    var body: some View {
        ZStack {
            ForEach(Array(model.rows.enumerated()), id: \.element.id) { index, row in
                let rotation = Angle.degrees(Double(index) * 120 - 90 + 6)
                Circle().trim(from: 0, to: 0.3)
                    .stroke(.white.opacity(0.17), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                    .rotationEffect(rotation)
                Circle().trim(from: 0, to: amount(row) * 0.3)
                    .stroke(.white.opacity(0.96), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                    .rotationEffect(rotation)
                    .animation(reduce ? nil : .easeOut(duration: 0.22), value: amount(row))
            }
            Image(systemName: icon).font(.system(size: 19, weight: .semibold))
        }
        .frame(width: 43, height: 43)
        .accessibilityHidden(true)
    }
}

private struct ScheduleControl: View {
    @Bindable var model: Manager
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "clock").font(.system(size: 13, weight: .medium))
            Text("定时检查").font(.system(size: 12.5, weight: .medium))
            Spacer()
            if model.schedule.enabled {
                Button {
                    model.pickedTime = model.schedule.time
                    model.editingTime = true
                } label: {
                    HStack(spacing: 5) {
                        Text(String(format: "每天 %02d:%02d", model.schedule.hour, model.schedule.minute))
                            .monospacedDigit()
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    }.font(.system(size: 12, weight: .medium)).padding(.horizontal, 5).frame(height: 27)
                }
                .buttonStyle(KeyStyle(flat: true)).disabled(model.savingTime)
                .help("更改检查时间")
                .popover(isPresented: $model.editingTime, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 14) {
                        DatePicker("每天检查", selection: $model.pickedTime, displayedComponents: [.hourAndMinute])
                            .datePickerStyle(.field)
                            .environment(\.locale, Locale(identifier: "zh_CN"))
                        Text("发现新版时提醒，点击更新后才会安装。")
                            .font(.system(size: 12)).foregroundStyle(muted)
                        HStack(spacing: 8) {
                            Button { model.editingTime = false } label: {
                                Text("取消").frame(maxWidth: .infinity).frame(height: 32)
                            }.buttonStyle(KeyStyle()).keyboardShortcut(.cancelAction)
                            Button {
                                var value = model.schedule
                                value.time = model.pickedTime
                                model.setSchedule(value)
                                model.editingTime = false
                            } label: {
                                Text("保存").frame(maxWidth: .infinity).frame(height: 32)
                            }.buttonStyle(KeyStyle(primary: true)).keyboardShortcut(.defaultAction)
                        }
                    }
                    .padding(18).frame(width: 260).background(Color(white: 0.085))
                    .foregroundStyle(.white).grayscale(1).environment(\.colorScheme, .dark)
                }
            } else {
                Text("已关闭").font(.system(size: 12))
            }
            Toggle("每天检查更新", isOn: Binding(get: { model.schedule.enabled }, set: { enabled in
                var value = model.schedule
                value.enabled = enabled
                model.setSchedule(value)
            }))
            .labelsHidden()
            .toggleStyle(SwitchStyle())
            .disabled(model.savingTime)
            .help("关闭窗口后仍会按时检查，有新版时弹窗提醒")
            .animation(reduce ? nil : .easeOut(duration: 0.15), value: model.schedule.enabled)
        }.foregroundStyle(muted).padding(.horizontal, 3).frame(height: 51)
    }
}

private struct SwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            Capsule().fill(configuration.isOn ? Color(white: 0.95) : Color(white: 0.3))
                .frame(width: 31, height: 18)
                .overlay {
                    Circle().fill(configuration.isOn ? .black : Color(white: 0.94))
                        .frame(width: 14, height: 14).offset(x: configuration.isOn ? 6.5 : -6.5)
                }
                .frame(width: 33, height: 28)
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
        .accessibilityLabel("每天检查更新")
        .accessibilityValue(configuration.isOn ? "已开启" : "已关闭")
    }
}

private struct SoftwareRow: View {
    let row: RowState
    let model: Manager
    @LocalState private var hover = false

    @LocalState private var showActions = false

    var body: some View {
        Button { showActions = true } label: {
            HStack(spacing: 10) {
                if let installed = row.check.installed {
                    Image(nsImage: ProductIcon.image(for: installed))
                        .resizable().interpolation(.high).frame(width: 33, height: 33)
                        .grayscale(1).contrast(1.04).accessibilityHidden(true)
                } else {
                    Image(systemName: fallbackSymbol).font(.system(size: 17, weight: .medium))
                        .frame(width: 33, height: 33).foregroundStyle(muted)
                }
                Text(row.id.rawValue).font(.system(size: 14, weight: .medium)).fixedSize()
                Spacer(minLength: 0)
                trailing
                Image(systemName: hover ? "ellipsis" : symbol)
                    .font(.system(size: 13, weight: .semibold)).frame(width: 17)
                    .foregroundStyle(row.issue != nil || row.check.canInstall || hover ? Color.white : Color(white: 0.86))
            }
            .padding(.horizontal, 10)
            .frame(height: 44)
            .background(.white.opacity(hover ? 0.052 : 0), in: .rect(cornerRadius: 10))
            .contentShape(Rectangle())
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showActions, arrowEdge: .trailing) { actions }
        .padding(.horizontal, 4).frame(height: 50)
        .onHover { hover = $0 }
        .help(row.detail + " · 点击查看更多操作")
        .accessibilityLabel("\(row.id.rawValue)，\(row.detail)，\(status)，更多操作")
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 3) {
            VStack(alignment: .leading, spacing: 4) {
                Text(row.id.rawValue).font(.system(size: 14, weight: .semibold))
                Text(row.detail).font(.system(size: 12)).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }.padding(.horizontal, 9).padding(.vertical, 7)
            Divider().padding(.vertical, 3)
            if row.issue != nil {
                action("重新检查", "arrow.clockwise") { model.refresh() }.disabled(model.busy)
            }
            action("下载安装包", "arrow.down.to.line", info: packageSize) {
                model.run([row.id], install: false)
            }.disabled(model.busy)
            if row.check.canInstall {
                action(row.check.hasUpdate ? "更新此应用" : "安装此应用", "arrow.up.circle") {
                    model.run([row.id], install: true)
                }.disabled(model.busy)
            }
            if let file = row.file, FileManager.default.fileExists(atPath: file.path) {
                action("在访达中显示安装包", "folder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            }
            action("打开官方发布页", "arrow.up.right.square") { NSWorkspace.shared.open(row.id.home) }
        }
        .padding(9).frame(width: 228)
        .background(Color(white: 0.085)).foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    private func action(_ title: String, _ icon: String, info: String? = nil, perform: @escaping () -> Void) -> some View {
        Button {
            showActions = false
            perform()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon).frame(width: 15)
                Text(title)
                Spacer(minLength: 0)
                if let info { Text(info).foregroundStyle(muted).font(.system(size: 11)).monospacedDigit() }
            }
            .font(.system(size: 12.5, weight: .medium)).frame(height: 31).padding(.horizontal, 9)
        }.buttonStyle(KeyStyle(flat: true))
    }

    private var packageSize: String? {
        row.check.release.map { String(format: "%.1f MB", Double($0.size) / 1_000_000) }
    }

    @ViewBuilder
    private var trailing: some View {
        if case let .downloading(bytes) = row.phase, let size = row.check.release?.size {
            VStack(alignment: .trailing, spacing: 4) {
                Text(row.detail).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(muted)
                    .lineLimit(1).minimumScaleFactor(0.8).frame(width: 145, alignment: .trailing)
                GeometryReader { geo in
                    Capsule().fill(.white.opacity(0.16))
                    Capsule().fill(.white).frame(width: geo.size.width * min(1, CGFloat(bytes) / CGFloat(size)))
                }.frame(width: 133, height: 2)
            }
        } else {
            let detailed = row.phase.working || row.issue != nil || row.phase == .stopped || row.phase == .saved
            Text(detailed ? status : row.version)
                .font(.system(size: detailed ? 12 : 12.5, weight: .medium, design: detailed ? .default : .monospaced))
                .lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(row.issue != nil || row.check.canInstall ? .white : muted)
        }
    }

    private var fallbackSymbol: String {
        switch row.id {
        case .cc: "switch.2"
        case .chat: "bubble.left.and.bubble.right"
        case .clash: "globe"
        }
    }

    private var symbol: String {
        if row.issue != nil { return "exclamationmark.circle" }
        if row.phase.working { return "ellipsis" }
        if row.phase == .stopped { return "pause.circle" }
        if row.phase == .saved { return "tray.and.arrow.down" }
        if row.check.hasUpdate { return "arrow.up.circle.fill" }
        if row.check.installed == nil { return "arrow.down.circle" }
        return "checkmark"
    }

    private var status: String {
        if row.issue != nil { return "查看原因" }
        switch row.phase {
        case .idle: return row.check.hasUpdate ? "可更新" : row.check.installed == nil ? "未安装" : "已是最新"
        case .checking: return "检查中"
        case .locating: return "检查本地文件"
        case .verifying: return "校验安装包"
        case .preparing: return "核对签名"
        case .installing: return "安装中"
        case .retry: return "重新连接"
        case .done: return "已完成"
        case .stopped: return "已停止"
        case .saved: return "已下载"
        case .failure: return "需处理"
        case .downloading: return "下载中"
        }
    }
}

private enum ProductIcon {
    private static var cache = [URL: (Version, NSImage)]()
    static func image(for app: Installed) -> NSImage {
        if let (version, image) = cache[app.url], version == app.version { return image }
        let icon = monochrome(NSWorkspace.shared.icon(forFile: app.url.path))
        cache[app.url] = (app.version, icon)
        return icon
    }

    // 每个版本只渲染一次，避免进度刷新时反复向系统取图标。
    private static func monochrome(_ source: NSImage) -> NSImage {
        let size = NSSize(width: 96, height: 96)
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 96, pixelsHigh: 96,
            bitsPerSample: 8, samplesPerPixel: 2, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceWhite, bytesPerRow: 0, bitsPerPixel: 0),
            let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return source }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        source.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        let icon = NSImage(size: size)
        icon.addRepresentation(bitmap)
        return icon
    }
}
