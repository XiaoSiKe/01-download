import AppKit
import Darwin

nonisolated enum Command {
    /// 仅执行固定系统工具，路径和参数分开传，避免 shell 展开文件名。
    static func run(_ path: String, _ arguments: [String]) -> Bool {
        let tool = Process()
        tool.executableURL = URL(filePath: path)
        tool.arguments = arguments
        tool.standardInput = FileHandle.nullDevice
        tool.standardOutput = FileHandle.nullDevice
        tool.standardError = FileHandle.nullDevice
        do {
            try tool.run()
            tool.waitUntilExit()
            return tool.terminationStatus == 0
        } catch { return false }
    }
}

nonisolated struct Prepared: Sendable {
    let release: Release
    let directory: URL
    let staged: URL
    let destination: URL
    let old: Installed?

    private static func checkPublisher(_ url: URL, product: Product) throws {
        let rule = """
        anchor apple generic and identifier "\(product.bundleID)" and certificate leaf[subject.OU] = "\(product.team)" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists
        """
        guard Command.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", "-R=" + rule, url.path]) else {
            throw Problem("应用签名或开发者不符，已停止安装")
        }
    }

    private static func copyFromDiskImage(_ image: URL, to staged: URL) throws {
        let fm = FileManager.default
        let mount = fm.temporaryDirectory.appending(path: "OneFetch-\(UUID().uuidString)")
        try fm.createDirectory(at: mount, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { _ = rmdir(mount.path) } // 仅移除空的挂载点
        let args = ["attach", "-readonly", "-nobrowse", "-noautoopen", "-mountpoint", mount.path, image.path]
        guard Command.run("/usr/bin/hdiutil", args) else { throw Problem("无法打开磁盘映像") }
        let source = mount.appending(path: staged.lastPathComponent)
        let copied = (try? source.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false &&
            Command.run("/usr/bin/ditto", [source.path, staged.path])
        guard Command.run("/usr/bin/hdiutil", ["detach", mount.path]) ||
                Command.run("/usr/bin/hdiutil", ["detach", mount.path]) else {
            throw Problem("磁盘映像仍在使用，请在访达中推出")
        }
        guard copied else { throw Problem("拷贝应用失败，请检查空间及权限") }
    }

    @concurrent
    static func prepare(_ file: URL, for release: Release, locations: Locations = .standard) async throws -> Self {
        let product = release.product
        let fm = FileManager.default
        let old = try locations.installed(product)
        if let old {
            guard release.version.newer(than: old.version, for: product) else {
                throw Problem("本机已经是当前或更高版本")
            }
            try checkPublisher(old.url, product: product)
        }
        let destination = try locations.destination(product)
        let parent = destination.deletingLastPathComponent()
        guard fm.isWritableFile(atPath: parent.path) else { throw Problem("应用目录不可写，可用已下载的安装包手动安装") }
        let directory = parent.appending(path: ".OneFetch-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let staged = directory.appending(path: product.bundleName, directoryHint: .isDirectory)
        do {
            try Task.checkCancellation()
            // 在私有目录中复核安装包，后续解包不再读取可由其他进程改动的下载路径。
            let archive = directory.appending(path: "Source." + product.fileType)
            try fm.copyItem(at: file, to: archive)
            try Packages.verify(archive, release: release)
            try Task.checkCancellation()
            if product.fileType == "dmg" {
                try copyFromDiskImage(archive, to: staged)
            } else if !Command.run("/usr/bin/ditto", ["-x", "-k", archive.path, directory.path]) {
                throw Problem("解压失败，请检查可用空间")
            }
            try Task.checkCancellation()
            let app = try Installed.read(staged, as: product)
            guard app.version.number == release.version.number,
                  product != .chat || app.version.build == release.version.build else {
                throw Problem("安装包版本与发布信息不符")
            }
            guard systemVersion.compare(app.minimumSystem, options: .numeric) != .orderedAscending else {
                throw Problem("需要 macOS \(app.minimumSystem) 或更高版本")
            }
            try checkPublisher(staged, product: product)
            try Task.checkCancellation()
            return Self(release: release, directory: directory, staged: staged, destination: destination, old: old)
        } catch {
            try? fm.removeItem(at: directory)
            throw error
        }
    }

    private static var systemVersion: String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
    }

    // 交换前可删除暂存目录。交换后若有旧应用尚未移到废纸篓，则保留目录。
    func discardBeforeInstall() { try? FileManager.default.removeItem(at: directory) }

    @concurrent
    func commit() async throws {
        let fm = FileManager.default
        var preserveOld = false
        defer { if !preserveOld { try? fm.removeItem(at: directory) } }
        if let old {
            guard let latest = try? Installed.read(destination, as: release.product),
                  latest.version == old.version else { throw Problem("操作期间本机版本已变，请重新检查") }
        }
        let flags = UInt32(old == nil ? RENAME_EXCL : RENAME_SWAP)
        guard renamex_np(staged.path, destination.path, flags) == 0 else {
            throw Problem("无法写入应用目录，安装包已保留")
        }
        if old != nil {
            preserveOld = true
            do {
                try fm.trashItem(at: staged, resultingItemURL: nil)
                preserveOld = false
            } catch {
                // 旧应用转存失败时不清除旧件。
                try? fm.removeItem(at: directory.appending(path: "Source." + release.product.fileType))
                throw Problem("已更新，旧版保留在 \(directory.path)")
            }
        }
    }
}

enum Installer {
    // 首次启动时系统可能把同一应用映射到 AppTranslocation。
    // 只对照目标应用及其 Info.plist 的文件编号。路径不同的普通副本不属于本次更新。
    static func matches(_ running: URL?, target: URL) -> Bool {
        guard let running else { return false }
        let actual = running.resolvingSymlinksInPath().standardizedFileURL
        let app = target.resolvingSymlinksInPath().standardizedFileURL
        if actual.path == app.path { return true }
        guard actual.pathComponents.contains("AppTranslocation"), actual.lastPathComponent == app.lastPathComponent else {
            return false
        }
        func number(_ url: URL) -> UInt64? {
            (try? FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? NSNumber)?.uint64Value
        }
        guard let bundle = number(app), let info = number(app.appending(path: "Contents/Info.plist")) else { return false }
        return number(actual) == bundle && number(actual.appending(path: "Contents/Info.plist")) == info
    }

    /// 批量下载完全结束后才会走到这里。尊重应用的正常退出流程，绝不强退。
    static func apply(_ item: Prepared) async throws {
        let target = item.destination.resolvingSymlinksInPath().standardizedFileURL
        let processes = NSRunningApplication.runningApplications(withBundleIdentifier: item.release.product.bundleID)
            .filter { item.old != nil && !$0.isTerminated && matches($0.bundleURL, target: target) }
        if !processes.isEmpty {
            for app in processes { _ = app.terminate() }
            for _ in 0..<80 where processes.contains(where: { !$0.isTerminated }) {
                try? await Task.sleep(for: .milliseconds(250))
            }
            if processes.contains(where: { !$0.isTerminated }) {
                item.discardBeforeInstall()
                throw Problem("请先退出 \(item.release.product.rawValue)，再点更新")
            }
        }
        do {
            try await item.commit()
        } catch {
            if !processes.isEmpty { try? await reopen(target) }
            throw error
        }
        if !processes.isEmpty {
            do { try await reopen(target) }
            catch { throw Problem("已更新，请手动重新打开应用") }
        }
    }

    private static func reopen(_ target: URL) async throws {
        let options = NSWorkspace.OpenConfiguration()
        options.activates = false
        _ = try await NSWorkspace.shared.openApplication(at: target, configuration: options)
    }
}
