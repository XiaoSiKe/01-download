import CryptoKit
import Foundation
import Testing
@testable import OneFetch

struct Safety {
    @Test func versions() {
        let newer = Version(number: "2.10.0", build: "2.10.0")
        let older = Version(number: "2.9.9", build: "2.9.9")
        #expect(newer.newer(than: older, for: .clash))
        #expect(!older.newer(than: newer, for: .cc))
        #expect(!newer.newer(than: newer, for: .cc))
        let a = Version(number: "26.1218.51550", build: "48034")
        let b = Version(number: "26.1218.51550", build: "48035")
        #expect(b.newer(than: a, for: .chat))
        #expect(!a.newer(than: b, for: .chat))
        #expect(!Version.valid("../3.0.0"))
        #expect(!Version.valid("1.0.0-beta.2"))
    }

    @Test func checkOfficialAsset() throws {
        let sha = String(repeating: "a", count: 64)
        func git(_ name: String, _ host: String = "github.com", beta: Bool = false) throws -> Release {
            let data = Data("""
            {"tag_name":"v2.7.1","draft":false,"prerelease":\(beta),"assets":[
            {"name":"\(name)","size":81234346,"digest":"sha256:\(sha)",
            "browser_download_url":"https://\(host)/clash-verge-rev/clash-verge-rev/releases/download/v2.7.1/\(name)"}]}
            """.utf8)
            return try Catalog.parse(data, for: .clash)
        }
        let name = "Clash.Verge_2.7.1_aarch64.dmg"
        #expect(try git(name).version.number == "2.7.1")
        #expect(throws: Problem.self) { try git(name, beta: true) }
        #expect(throws: Problem.self) { try git(name, "example.org") }
        #expect(throws: Problem.self) { try git("Clash.Verge_2.7.1_x64.dmg") }
        #expect(!Network.allowed(URL(string: "http://github.com"), from: Product.cc.feed))
    }

    @Test func fullPackageOnly() throws {
        let sig = Data(repeating: 0, count: 64).base64EncodedString()
        let feed = Data("""
        <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
        <channel><item>
        <sparkle:version>101</sparkle:version>
        <sparkle:shortVersionString>26.10.2</sparkle:shortVersionString>
        <sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>
        <sparkle:deltas><enclosure url="https://persistent.oaistatic.com/codex-app-prod/example.delta"/></sparkle:deltas>
        <enclosure url="https://persistent.oaistatic.com/codex-app-prod/ChatGPT-darwin-arm64-26.10.2.zip" length="700000000" sparkle:edSignature="\(sig)"/>
        </item></channel></rss>
        """.utf8)
        let parsed = try Catalog.parse(feed, for: .chat)
        #expect(parsed.version.build == "101")
        #expect(parsed.url.pathExtension == "zip")
        #expect(throws: Problem.self) { try Catalog.parse(Data(), for: .chat) }
    }

    @Test func dailyJob() throws {
        let item = Schedule(enabled: true, hour: 7, minute: 35)
        let app = URL(filePath: "/Users/Test User/Applications/零一一键下载.app")
        let plist = try item.plist(for: app)
        let job = try #require(try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any])
        let args = try #require(job["ProgramArguments"] as? [String])
        #expect(args.last == "--scheduled")
        #expect(args.contains(app.path))
        #expect(job["StartCalendarInterval"] as? [String: Int] == ["Hour": 7, "Minute": 35])
        #expect(job["RunAtLoad"] == nil)
    }

    @Test func preserveMismatchedFileAndReuseCopy() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let right = Data("verified".utf8)
        let wrong = Data("notvalid".utf8)
        let sha = SHA256.hash(data: right).map { String(format: "%02x", $0) }.joined()
        let release = Release(product: .cc, version: .init(number: "4.0.1", build: "4.0.1"),
                              url: Product.cc.home, size: Int64(right.count), check: .sha256(sha))
        let first = Packages.name(release, at: root)
        let second = Packages.name(release, at: root, suffix: 1)
        try wrong.write(to: first)
        try right.write(to: second)
        #expect(throws: Problem.self) { try Packages.verify(first, release: release) }
        let found = try await Packages.obtain(release, in: root) { _ in }
        #expect(found.lastPathComponent == second.lastPathComponent)
        #expect(try Data(contentsOf: first) == wrong)
        let fake = Release(product: .chat, version: .init(number: "26.1.2", build: "200"),
                           url: Product.chat.home, size: Int64(right.count), check: .ed25519(Data(repeating: 0, count: 64)))
        #expect(throws: Problem.self) { try Packages.verify(second, release: fake) }
    }

    @Test func preserveOtherApplication() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: UUID().uuidString)
        let contents = root.appending(path: "ChatGPT.app/Contents")
        try fm.createDirectory(at: contents, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let data = try PropertyListSerialization.data(fromPropertyList:
            ["CFBundleIdentifier": "com.openai.chat", "CFBundleShortVersionString": "1.0", "CFBundleVersion": "1"],
            format: .xml, options: 0)
        try data.write(to: contents.appending(path: "Info.plist"))
        let locations = Locations(roots: [root], downloads: root)
        #expect(throws: Problem.self) { try locations.destination(.chat) }
        #expect(try Data(contentsOf: contents.appending(path: "Info.plist")) == data)
    }

    @Test @MainActor func avoidsOtherRunningCopies() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? fm.removeItem(at: dir) }
        let target = dir.appending(path: "CC Switch.app")
        let other = dir.appending(path: "AppTranslocation/Test/d/CC Switch.app")
        for bundle in [target, other] {
            try fm.createDirectory(at: bundle.appending(path: "Contents"), withIntermediateDirectories: true)
            try Data().write(to: bundle.appending(path: "Contents/Info.plist"))
        }
        #expect(Installer.matches(target, target: target))
        #expect(!Installer.matches(other, target: target))
        #expect(!Installer.matches(nil, target: target))
    }

    @Test @MainActor func versionAndProgress() {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        var row = RowState(.cc, locations: Locations(roots: [root], downloads: root))
        row.check.installed = Installed(url: root.appending(path: "CC Switch.app"),
            version: Version(number: "3.20.1", build: "3.20.1"), minimumSystem: "12.0")
        let version = Version(number: "4.0.65", build: "4.0.65")
        row.check.release = Release(product: .cc, version: version, url: Product.cc.home,
                                    size: 52_801_039, check: .sha256(String(repeating: "0", count: 64)))
        #expect(row.version == "3.20.1 → 4.0.65")
        #expect(row.check.hasUpdate)
        #expect(!row.ready)
        row.phase = .locating
        #expect(!row.detail.contains("MB"))
        row.phase = .downloading(20_500_000)
        #expect(row.detail.contains("52.8 MB"))
        row.phase = .failure("连接超时")
        #expect(!row.ready)
        #expect(row.issue == "连接超时")
        row.phase = .saved
        #expect(row.ready)
        #expect(row.check.hasUpdate)
    }

    @Test func fallbackRequiresMatchingAsset() throws {
        let hash = String(repeating: "b", count: 64)
        let item = "href=\"/farion1231/cc-switch/releases/download/v4.2.1/CC-Switch-v4.2.1-macOS.dmg\""
        let (url, sha) = try Catalog.asset(from: item + " sha256:" + hash, for: .cc, tag: "v4.2.1")
        #expect(sha == hash)
        #expect(url.host == "github.com")
        #expect(throws: Problem.self) {
            try Catalog.asset(from: item + " href=\"/unrelated\" sha256:" + hash, for: .cc, tag: "v4.2.1")
        }
        #expect(Network.allowed(URL(string: "https://github.com/farion1231/cc-switch/releases/tag/v4.2.1"), from: Product.cc.home))
        #expect(!Network.allowed(URL(string: "https://github.com/other/cc-switch/releases/tag/v4.2.1"), from: Product.cc.home))
    }

    @Test @MainActor func floatingPositionSurvivesEdges() {
        let area = CGRect(x: -1680,y: 0,width: 1680,height: 950)
        for size in [Identity.smallSize, Identity.panelSize] {
            let anchor = CGPoint(x: -40, y: 850)
            let view = Placement.frame(anchor: anchor, size: size, area: area)
            #expect(view.maxX == anchor.x && view.maxY == anchor.y)
            #expect(area.contains(Placement.frame(anchor: CGPoint(x:-1675,y:8), size:size, area:area)))
        }
    }
}
