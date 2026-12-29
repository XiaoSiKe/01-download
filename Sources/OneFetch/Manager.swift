import AppKit
import Observation

enum Phase: Equatable {
    case idle, checking, locating, downloading(Int64), verifying, retry, saved, preparing, installing, done, stopped
    case failure(String)
    var working: Bool {
        switch self {
        case .checking, .locating, .downloading, .verifying, .retry, .preparing, .installing: true
        default: false
        }
    }
}

struct RowState: Identifiable {
    let id: Product
    var check: CheckResult
    var phase: Phase = .idle
    var file: URL?
    init(_ product: Product, locations: Locations) {
        id = product
        check = CheckResult(product, locations: locations)
    }

    var issue: String? {
        if case let .failure(text) = phase { return text }
        if phase.working || phase == .saved { return nil }
        return check.localIssue ?? check.networkIssue
    }
    var ready: Bool {
        guard issue == nil else { return false }
        switch phase {
        case .done, .saved: return true
        case .idle: return check.release != nil && !check.canInstall
        default: return false
        }
    }

    var version: String {
        let local = check.installed?.version.number
        let remote = check.release?.version.number
        if let local, let remote, check.hasUpdate { return "\(local) → \(remote)" }
        return local ?? remote ?? "—"
    }

    var detail: String {
        if let issue { return issue }
        let local = check.installed?.version.number
        let remote = check.release?.version.number
        switch phase {
        case .locating: return "检查本地安装包"
        case .verifying: return "正在校验安装包"
        case .checking: return "正在检查版本"
        case .downloading(let bytes):
            let received = Double(bytes) / 1_000_000
            let size = Double(check.release?.size ?? 0) / 1_000_000
            return String(format: "%.1f / %.1f MB", received, size)
        case .preparing: return "正在验证应用签名与版本"
        case .installing: return "等待应用正常退出并完成安装"
        case .saved: return file?.lastPathComponent ?? "安装包已就绪"
        case .retry: return "连接中断，即将重试"
        default: break
        }
        guard let local else { return remote.map { "可安装 \($0)" } ?? "尚未安装" }
        if let remote, check.hasUpdate { return "\(local)  →  \(remote)" }
        return "本机 \(local)"
    }
}

@Observable
final class Manager {
    private(set) var rows: [RowState]
    let locations: Locations

    init(locations: Locations = .standard) {
        self.locations = locations
        rows = Product.allCases.map { RowState($0, locations: locations) }
    }

    private(set) var busy = false
    private(set) var changingApps = false
    private(set) var checking = false
    private(set) var lastCheck: Date?
    private(set) var note: String?
    private(set) var schedule = Schedule.load()
    private(set) var savingTime = false
    private(set) var reminder = false
    var errorMessage: String?
    var editingTime = false
    var pickedTime = Date.now
    @ObservationIgnored private var current: Task<Void, Never>?
    @ObservationIgnored private var token: UUID?

    var updates: [Product] { rows.filter(\.check.hasUpdate).map(\.id) }
    var targets: [Product] { reminder ? updates : rows.filter(\.check.canInstall).map(\.id) }
    var updateTitle: String {
        let count = targets.count
        if count == 0 { return "一键更新" }
        if updates.isEmpty { return "一键安装 \(count) 款" }
        if updates.count < count { return "安装与更新 \(count) 款" }
        return "一键更新 \(count) 款"
    }
    var issueCount: Int { rows.filter { $0.issue != nil }.count }
    var downloading: Bool {
        rows.contains { row in
            if case .downloading = row.phase { return true }
            return false
        }
    }
    var preparing: Bool { rows.contains { $0.phase == .preparing } }

    var title: String {
        if checking || lastCheck == nil { return "正在检查更新" }
        if changingApps { return "正在安装" }
        if preparing { return "正在核对应用" }
        if downloading { return "正在下载" }
        if busy { return "正在检查安装包" }
        if let note { return note }
        if !updates.isEmpty { return "\(updates.count) 款应用可更新" }
        if issueCount > 0 { return "\(issueCount) 款需要检查" }
        if !targets.isEmpty { return "\(targets.count) 款应用可安装" }
        return "全部已是最新"
    }

    var summary: String {
        if checking || lastCheck == nil { return "正在获取官方正式版信息" }
        if changingApps { return "正在等待应用退出并替换，请保持窗口开启" }
        if preparing { return "正在核对开发者签名和版本" }
        if downloading { return "完成后自动校验安装包" }
        if busy { return "同版本安装包通过校验后可直接复用" }
        if issueCount > 0 { return "点击对应应用查看原因和重试选项" }
        if rows.contains(where: { $0.phase == .saved }) {
            if updates.contains(.clash) { return "安装包已保存，更新时网络可能短暂中断" }
            if !updates.isEmpty { return "安装包已保存，更新前请先保存工作" }
            return "已保存到「下载 / 零一下载」"
        }
        if updates.contains(.clash) { return "更新会重启应用，网络可能短暂中断" }
        if !updates.isEmpty { return "更新会重启相关应用，请先保存工作" }
        guard let lastCheck else { return "" }
        let time = lastCheck.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute().locale(Locale(identifier: "zh_CN")))
        let day = Calendar.current.isDateInToday(lastCheck) ? "" : lastCheck.formatted(.dateTime.month(.twoDigits).day(.twoDigits)) + " "
        return "\(rows.count) 款应用  ·  \(day)\(time) 已检查"
    }

    func setSchedule(_ value: Schedule) {
        guard !savingTime else { return }
        savingTime = true
        Task {
            defer { savingTime = false }
            do {
                try await value.register()
                schedule = value
            } catch {
                if UserDefaults.standard.data(forKey: Schedule.key) == nil { schedule.enabled = false }
                errorMessage = readable(error)
            }
        }
    }

    func showFiles() {
        do {
            let folder = locations.downloads
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(folder)
        } catch { errorMessage = readable(error) }
    }

    @discardableResult
    func refresh(scheduled: Bool = false, completion: @escaping (Bool) -> Void = { _ in }) -> Bool {
        guard !busy else { return false }
        busy = true
        note = nil
        reminder = false
        current = Task {
            await inspect()
            reminder = scheduled && !updates.isEmpty
            busy = false
            current = nil
            completion(reminder)
        }
        return true
    }

    private func inspect() async {
        checking = true
        for i in rows.indices { rows[i].phase = .checking }
        await withTaskGroup(of: CheckResult.self) { group in
            for product in Product.allCases {
                group.addTask { [locations] in await Catalog.lookup(product, locations: locations) }
            }
            for await result in group {
                guard let i = index(result.product) else { continue }
                if rows[i].check.release?.url != result.release?.url { rows[i].file = nil }
                rows[i].check = result
                rows[i].phase = .idle
            }
        }
        lastCheck = .now
        checking = false
    }

    private func index(_ product: Product) -> Int? { rows.firstIndex { $0.id == product } }

    func run(_ products: [Product], install: Bool) {
        guard !busy, !products.isEmpty else { return }
        busy = true
        reminder = false
        note = nil
        current = Task {
            defer {
                for i in rows.indices where rows[i].phase.working { rows[i].phase = .stopped }
                token = nil
                busy = false
                changingApps = false
                current = nil
            }
            if (lastCheck?.timeIntervalSinceNow ?? -.infinity) < -300 ||
                rows.contains(where: { products.contains($0.id) && $0.check.networkIssue != nil }) {
                await inspect()
            }
            guard !Task.isCancelled else { note = "已停止"; return }
            for i in rows.indices {
                rows[i].phase = .idle
                rows[i].check.refreshLocal(locations)
            }
            let selected = rows.filter { products.contains($0.id) && (!install || $0.check.canInstall) }
            let releases = selected.compactMap(\.check.release)
            let expected = rows.filter { products.contains($0.id) && (!install || $0.check.canInstall || $0.issue != nil) }.count
            if releases.isEmpty {
                note = rows.contains { products.contains($0.id) && $0.issue != nil } ? "暂时无法完成" : "无需更新"
                return
            }
            let files = await fetch(releases)
            guard !Task.isCancelled else { note = "已停止下载"; return }
            if install {
                await installPackages(releases, files: files, expected: expected)
            } else {
                note = files.count == expected ? "已备好 \(files.count) 个安装包" : "已下载 \(files.count) / \(expected) 款"
                if !files.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(Array(files.values)) }
            }
        }
    }

    private func fetch(_ releases: [Release]) async -> [Product: URL] {
        let jobID = UUID()
        token = jobID
        var files: [Product: URL] = [:]
        await withTaskGroup(of: (Product, Result<URL, any Error>).self) { group in
            for release in releases {
                let id = release.product
                if let i = index(id) { rows[i].phase = .locating }
                group.addTask { [weak self, locations] in
                    do {
                        let file = try await Packages.obtain(release, in: locations.downloads) { [weak self] event in
                            Task { @MainActor in self?.receive(event, product: id, job: jobID) }
                        }
                        return (id, .success(file))
                    } catch { return (id, .failure(error)) }
                }
            }
            for await (id, result) in group {
                guard let i = index(id) else { continue }
                switch result {
                case .success(let url):
                    rows[i].file = url
                    files[id] = url
                    rows[i].phase = .saved
                case .failure(let error):
                    rows[i].phase = Task.isCancelled ? .stopped : .failure(readable(error))
                }
            }
        }
        token = nil
        return files
    }

    private func receive(_ event: TransferEvent, product: Product, job: UUID) {
        guard token == job, let i = index(product), rows[i].phase.working else { return }
        switch event {
        case .downloading(let bytes): rows[i].phase = .downloading(bytes)
        case .verifying: rows[i].phase = .verifying
        case .retry: rows[i].phase = .retry
        }
    }

    private func installPackages(_ releases: [Release], files: [Product: URL], expected: Int) async {
        let upgrading = Set(updates)
        var finished = 0
        // 网络应用放最后，所有下载先完成，避免影响同一批下载。
        for id in [Product.cc, .chat, .clash] {
            guard let release = releases.first(where: { $0.product == id }), let file = files[id], let i = index(id) else { continue }
            if Task.isCancelled { break }
            do {
                rows[i].phase = .preparing
                let item = try await Prepared.prepare(file, for: release, locations: locations)
                if Task.isCancelled { item.discardBeforeInstall(); break }
                changingApps = true
                rows[i].phase = .installing
                try await Installer.apply(item)
                rows[i].phase = .done
                finished += 1
            } catch {
                rows[i].phase = Task.isCancelled ? .stopped : .failure(readable(error))
            }
            changingApps = false
            rows[i].check.refreshLocal(locations)
        }
        if Task.isCancelled {
            note = "已停止，完成 \(finished) 款"
        } else if finished != expected {
            note = "完成 \(finished) / \(expected) 款"
        } else if finished == 1, let product = releases.first?.product {
            note = product.rawValue + (upgrading.contains(product) ? " 已更新" : " 已安装")
        } else {
            note = "已完成 \(finished) 款应用"
        }
    }

    func waitUntilFinished() async { await current?.value }

    func cancel() {
        guard !changingApps else { return }
        current?.cancel()
    }
}
