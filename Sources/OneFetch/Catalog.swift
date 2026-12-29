import Foundation

nonisolated enum Catalog {
    private struct GitHub: Decodable {
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
        struct Asset: Decodable {
            let name: String
            let browser_download_url: URL
            let size: Int64
            let digest: String?
        }
    }

    static func parse(_ data: Data, for product: Product) throws -> Release {
        guard !data.isEmpty && data.count < 4_000_000 else { throw Problem("发布信息大小异常") }
        guard let repo = product.repo else { return try appcast(data) }
        guard let item = try? JSONDecoder().decode(GitHub.self, from: data),
              !item.draft, !item.prerelease else { throw Problem("没有可用的正式版") }
        let number = item.tag_name.hasPrefix("v") ? String(item.tag_name.dropFirst()) : item.tag_name
        guard Version.valid(number) else { throw Problem("无法识别正式版本号") }
        let names = filenames(product, number)
        guard let asset = item.assets.first(where: { names.contains($0.name) }),
              asset.browser_download_url.absoluteString == "https://github.com/\(repo)/releases/download/\(item.tag_name)/\(asset.name)",
              (1_000_000...2_000_000_000).contains(asset.size),
              let digest = asset.digest, digest.wholeMatch(of: /sha256:[0-9a-fA-F]{64}/) != nil
        else { throw Problem("未找到对应的 Mac 安装包或校验值") }
        return Release(product: product, version: .init(number: number, build: number),
                       url: asset.browser_download_url, size: asset.size, check: .sha256(String(digest.dropFirst(7)).lowercased()))
    }

    private static func filenames(_ product: Product, _ number: String) -> [String] {
        return product == .clash
            ? ["Clash.Verge_\(number)_aarch64.dmg", "Clash.Verge_\(number)_arm64.dmg"]
            : ["CC-Switch-v\(number)-macOS.dmg", "CC-Switch-v\(number)-macOS-arm64.dmg"]
    }

    private static func appcast(_ data: Data) throws -> Release {
        guard let xml = try? XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever]),
              let channel = xml.rootElement()?.elements(forName: "channel").first
        else { throw Problem("无法读取 ChatGPT 发布信息") }
        let items: [Release] = channel.elements(forName: "item").compactMap { item in
            func value(_ name: String) -> String? {
                item.children?.first { $0.localName == name }?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            // 只认正式频道的完整 Apple 芯片安装包。排除 sparkle:deltas 下的增量补丁。
            guard value("channel") == nil, value("hardwareRequirements") == "arm64",
                  let number = value("shortVersionString"), Version.valid(number),
                  let build = value("version"), UInt64(build) != nil,
                  let entry = item.elements(forName: "enclosure").first,
                  let link = entry.attribute(forName: "url")?.stringValue,
                  link == "https://persistent.oaistatic.com/codex-app-prod/ChatGPT-darwin-arm64-\(number).zip",
                  let url = URL(string: link),
                  let length = Int64(entry.attribute(forName: "length")?.stringValue ?? ""),
                  (1_000_000...3_000_000_000).contains(length),
                  let raw = entry.attributes?.first(where: { $0.localName == "edSignature" })?.stringValue,
                  let signature = Data(base64Encoded: raw), signature.count == 64
            else { return nil }
            return Release(product: .chat, version: .init(number: number, build: build),
                           url: url, size: length, check: .ed25519(signature))
        }
        guard let latest = items.max(by: { $1.version.newer(than: $0.version, for: .chat) })
        else { throw Problem("未找到 ChatGPT 正式版完整安装包") }
        return latest
    }

    // API 触发匿名配额时，同一仓库的正式发布页仍可提供安装包及 SHA-256。
    static func asset(from html: String, for product: Product, tag: String) throws -> (URL, String) {
        guard let repo = product.repo, tag.first == "v", Version.valid(String(tag.dropFirst())) else {
            throw Problem("正式版标签不符")
        }
        for name in filenames(product, String(tag.dropFirst())) {
            let path = "/\(repo)/releases/download/\(tag)/\(name)"
            guard let marker = html.range(of: "href=\"\(path)\"") else { continue }
            let block = html[marker.upperBound...].prefix(6000)
            let end = block.range(of: "href=\"/")?.lowerBound ?? block.endIndex
            guard let hash = block[..<end].firstMatch(of: /sha256:([0-9a-f]{64})/),
                  let url = URL(string: "https://github.com" + path) else { continue }
            return (url, String(hash.1))
        }
        throw Problem("GitHub 未返回完整的安装包校验信息")
    }

    static func fromPage(_ product: Product) async throws -> Release {
        guard let repo = product.repo else { throw Problem("未找到对应的发布页") }
        func request(_ url: URL, head: Bool = false) async throws -> (Data,URLResponse) {
            var req = Network.request(url, timeout: 18)
            if head { req.httpMethod = "HEAD"; req.setValue("identity", forHTTPHeaderField: "Accept-Encoding") }
            let result = try await Network.session.data(for: req, delegate: Transfer(url))
            try Network.validate(result.1, source: url)
            return result
        }
        let (_, response) = try await request(product.home, head: true)
        guard let tag = response.url?.lastPathComponent, tag.hasPrefix("v"), Version.valid(String(tag.dropFirst())),
              let expanded = URL(string: "https://github.com/\(repo)/releases/expanded_assets/\(tag)") else {
            throw Problem("GitHub 发布页未提供正式版标签")
        }
        let (body, _) = try await request(expanded)
        let (url, digest) = try asset(from: String(decoding: body, as: UTF8.self), for: product, tag: tag)
        let (_, file) = try await request(url, head: true)
        let size = file.expectedContentLength
        guard (1_000_000...2_000_000_000).contains(size) else { throw Problem("安装包大小未知") }
        let number = String(tag.dropFirst())
        return Release(product: product, version: .init(number: number, build: number),
                       url: url, size: size, check: .sha256(digest))
    }

    @concurrent
    static func lookup(_ product: Product, locations: Locations = .standard) async -> CheckResult {
        var result = CheckResult(product, locations: locations)
        do {
            let request = Network.request(product.feed, timeout: 18)
            let (data, response) = try await Network.session.data(for: request, delegate: Transfer(product.feed))
            if product.repo != nil, let status = (response as? HTTPURLResponse)?.statusCode,
               [403, 429, 502, 503, 504].contains(status) {
                result.release = try await fromPage(product)
            } else {
                try Network.validate(response, source: product.feed)
                result.release = try parse(data, for: product)
            }
        } catch { result.networkIssue = readable(error) }
        return result
    }
}

nonisolated enum Network {
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 60 * 45
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    static func request(_ url: URL, timeout: TimeInterval) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue("OneFetch-macOS/2.0", forHTTPHeaderField: "User-Agent")
        if url.host == "api.github.com" {
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        }
        return request
    }

    static func allowed(_ url: URL?, from source: URL) -> Bool {
        guard let url, url.scheme == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443 else { return false }
        if url == source { return true }
        if source.host == "github.com", source.lastPathComponent == "latest" {
            let tag = url.lastPathComponent
            return tag.first == "v" && Version.valid(String(tag.dropFirst())) &&
                url.absoluteString == source.deletingLastPathComponent().appendingPathComponent("tag/" + tag).absoluteString
        }
        return source.host == "github.com" &&
            (url.host == "release-assets.githubusercontent.com" || url.host == "objects.githubusercontent.com")
    }

    static func validate(_ response: URLResponse, source: URL) throws {
        guard let http = response as? HTTPURLResponse else { throw Problem("服务器响应无效") }
        if [403, 429].contains(http.statusCode), source.host == "api.github.com" {
            throw Problem("GitHub 暂时限制请求，请稍后重试")
        }
        guard http.statusCode == 200 else { throw Problem("官方服务器返回 HTTP \(http.statusCode)") }
        guard allowed(http.url, from: source) else { throw Problem("下载地址异常，已停止") }
    }
}

nonisolated final class Transfer: NSObject, URLSessionDownloadDelegate {
    typealias Progress = @Sendable (Int64) -> Void
    let source: URL
    let progress: Progress?
    init(_ source: URL, progress: Progress? = nil) {
        self.source = source
        self.progress = progress
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(Network.allowed(request.url, from: source) ? request : nil)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten == totalBytesExpectedToWrite ||
            (totalBytesWritten - bytesWritten) / 524_288 != totalBytesWritten / 524_288 {
            progress?(totalBytesWritten)
        }
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}
