import Foundation

nonisolated struct Problem: LocalizedError, Sendable {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

nonisolated enum Product: String, CaseIterable, Identifiable, Sendable {
    case clash = "Clash Verge", cc = "CC Switch", chat = "ChatGPT"
    var id: Self { self }
    var bundleID: String {
        switch self {
        case .clash: "io.github.clash-verge-rev.clash-verge-rev"
        case .cc: "com.ccswitch.desktop"
        case .chat: "com.openai.codex"
        }
    }
    var team: String {
        switch self {
        case .clash: "JPH3Z7PPBB"
        case .cc: "R8UR22V2F9"
        case .chat: "2DC432GLL2"
        }
    }
    var repo: String? {
        switch self {
        case .clash: "clash-verge-rev/clash-verge-rev"
        case .cc: "farion1231/cc-switch"
        case .chat: nil
        }
    }
    var home: URL {
        URL(string: repo.map { "https://github.com/\($0)/releases/latest" } ?? "https://chatgpt.com/download/")!
    }
    var feed: URL {
        URL(string: repo.map { "https://api.github.com/repos/\($0)/releases/latest" }
            ?? "https://persistent.oaistatic.com/codex-app-prod/appcast.xml")!
    }
    var bundleName: String { rawValue + ".app" }
    var fileType: String { self == .chat ? "zip" : "dmg" }
}

nonisolated struct Version: Equatable, Sendable {
    let number: String
    let build: String

    static func valid(_ number: String) -> Bool {
        number.wholeMatch(of: /[0-9]{1,10}(\.[0-9]{1,10}){1,3}/) != nil
    }

    func newer(than other: Self, for product: Product) -> Bool {
        // Sparkle 的 build 是递增序号，不能把 26.1218.102019 当作小数。
        if product == .chat, let a = UInt64(build), let b = UInt64(other.build) {
            return a > b
        }
        return number.compare(other.number, options: .numeric) == .orderedDescending
    }
}

nonisolated struct Release: Sendable {
    let product: Product
    let version: Version
    let url: URL
    let size: Int64
    enum Check: Sendable {
        case sha256(String)
        case ed25519(Data)
    }
    let check: Check
    var baseName: String { "\(product.rawValue) \(version.number)" }
}

nonisolated struct Installed: Sendable {
    let url: URL
    let version: Version
    let minimumSystem: String
    static func read(_ url: URL, as product: Product) throws -> Self {
        let plist = url.appending(path: "Contents/Info.plist")
        guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
              let data = try? Data(contentsOf: plist),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == product.bundleID,
              let number = info["CFBundleShortVersionString"] as? String, Version.valid(number),
              let build = info["CFBundleVersion"] as? String,
              product != .chat || UInt64(build) != nil
        else { throw Problem("同名应用的身份或版本不符，已保留原件") }
        return Self(url: url, version: Version(number: number, build: build),
                    minimumSystem: info["LSMinimumSystemVersion"] as? String ?? "0")
    }
}

nonisolated struct Locations: Sendable {
    let roots: [URL]
    let downloads: URL

    static let standard = Locations(
        roots: [URL(filePath: "/Applications", directoryHint: .isDirectory),
                FileManager.default.homeDirectoryForCurrentUser.appending(path: "Applications")],
        downloads: FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
            .appending(path: "零一下载", directoryHint: .isDirectory)
    )

    func installed(_ product: Product) throws -> Installed? {
        let found = roots.map { $0.appending(path: product.bundleName, directoryHint: .isDirectory) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        guard found.count < 2 else { throw Problem("找到两份同名应用，请先确认要保留的版本") }
        return try found.first.map { try Installed.read($0, as: product) }
    }

    func destination(_ product: Product) throws -> URL {
        if let app = try installed(product) { return app.url }
        let base = roots.first { FileManager.default.isWritableFile(atPath: $0.path) } ?? roots[roots.count - 1]
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appending(path: product.bundleName, directoryHint: .isDirectory)
    }
}

nonisolated struct CheckResult: Sendable {
    let product: Product
    var installed: Installed?
    var release: Release?
    var localIssue: String?
    var networkIssue: String?

    init(_ product: Product, locations: Locations = .standard) {
        self.product = product
        refreshLocal(locations)
    }

    mutating func refreshLocal(_ locations: Locations = .standard) {
        do {
            installed = try locations.installed(product)
            localIssue = nil
        } catch {
            installed = nil
            localIssue = error.localizedDescription
        }
    }

    var canInstall: Bool {
        guard let release, localIssue == nil else { return false }
        guard let installed else { return true }
        return release.version.newer(than: installed.version, for: product)
    }
    var hasUpdate: Bool { installed != nil && canInstall }
}

nonisolated func readable(_ error: any Error) -> String {
    if let problem = error as? Problem { return problem.message }
    if let err = error as? URLError {
        return switch err.code {
        case .cancelled: "已停止"
        case .timedOut: "连接超时，请重试"
        case .notConnectedToInternet: "网络未连接"
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed: "连接不到官方服务器"
        default: "网络请求失败（\(err.code.rawValue)）"
        }
    }
    if error is CancellationError { return "已停止" }
    let code = (error as NSError).code
    if (error as NSError).domain == NSCocoaErrorDomain {
        if code == NSFileWriteOutOfSpaceError { return "磁盘空间不足" }
        if code == NSFileWriteNoPermissionError || code == NSFileReadNoPermissionError { return "没有文件访问权限，请检查系统设置" }
    }
    return error.localizedDescription
}
