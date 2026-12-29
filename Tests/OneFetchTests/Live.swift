import Foundation
import Testing
@testable import OneFetch

// 明确要求联网测试才访问发布源。下载安装包到默认位置，所有安装与替换只在临时目录中进行。
@Suite(.enabled(if: ProcessInfo.processInfo.environment["ONEFETCH_LIVE"] == "1"))
struct Live {
    @Test(arguments: [Product.cc, Product.clash])
    func releasePage(_ product: Product) async throws {
        let package = try await Catalog.fromPage(product)
        #expect(package.size > 1_000_000)
        #expect(package.url.pathExtension == "dmg")
        print(product.rawValue, "verified fallback", package.version.number)
    }

    @Test @MainActor
    func batch() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: "OneFetch-Test-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let locations = Locations(roots: [root], downloads: Locations.standard.downloads)
        let manager = Manager(locations: locations)
        manager.refresh(scheduled: true)
        await manager.waitUntilFinished()
        try #require(manager.targets == Product.allCases)
        #expect(!manager.reminder)

        // 当前有旧版时用应用包副本检验替换，不复制任何配置与账号数据。
        var outdated: [Product] = []
        for row in manager.rows {
            let release = try #require(row.check.release)
            guard let original = try? Locations.standard.installed(row.id),
                  release.version.newer(than: original.version, for: row.id) else { continue }
            try fm.copyItem(at: original.url, to: root.appending(path: row.id.bundleName))
            outdated.append(row.id)
            print("Updating copy", row.id.rawValue, original.version.number, "→", release.version.number)
        }
        if !outdated.isEmpty {
            manager.refresh(scheduled: true)
            await manager.waitUntilFinished()
            try #require(manager.reminder)
            try #require(manager.targets == outdated)
            manager.refresh()
            await manager.waitUntilFinished()
        }

        try #require(manager.targets == Product.allCases)
        manager.run(manager.targets, install: true)
        await manager.waitUntilFinished()
        for row in manager.rows {
            try #require(row.phase == .done, Comment(rawValue: row.detail))
            let installed = try #require(try locations.installed(row.id))
            #expect(installed.url.deletingLastPathComponent().path == root.path)
            #expect(installed.version.number == row.check.release?.version.number)
            #expect(row.file != nil)
            print(row.id.rawValue, installed.version.number, "verified & installed in temporary folder")
        }
        #expect(manager.targets.isEmpty)
        #expect(manager.updates.isEmpty)
        #expect(try fm.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix(".OneFetch-") }.isEmpty)
    }
}
