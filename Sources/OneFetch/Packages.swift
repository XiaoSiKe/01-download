import Foundation
import CryptoKit

nonisolated enum TransferEvent: Sendable {
    case downloading(Int64)
    case verifying
    case retry
}

nonisolated enum Packages {
    typealias Report = @Sendable (TransferEvent) -> Void

    static func name(_ item: Release, at folder: URL, suffix: Int = 0) -> URL {
        let base = item.baseName + (suffix == 0 ? "" : " (\(suffix))")
        return folder.appending(path: base + "." + item.product.fileType, directoryHint: .notDirectory)
    }

    static func verify(_ file: URL, release: Release) throws {
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, values.fileSize == Int(release.size)
        else { throw Problem("安装包大小不符，请重试") }
        let verified: Bool
        switch release.check {
        case .sha256(let expected):
            var hash = SHA256()
            let stream = try FileHandle(forReadingFrom: file)
            defer { try? stream.close() }
            while let chunk = try stream.read(upToCount: 1_048_576), !chunk.isEmpty {
                try Task.checkCancellation()
                hash.update(data: chunk)
            }
            verified = hash.finalize().map { String(format: "%02x", $0) }.joined() == expected
        case .ed25519(let signature):
            // OpenAI 正式版 ChatGPT.app 的 SUPublicEDKey，仅校验公开的 Sparkle 更新签名。
            let raw = Data(base64Encoded: "mNfr1v9t63BfgDtlw4C8lRvSY6uMggIXABDOCi3tS6k=")!
            let key = try Curve25519.Signing.PublicKey(rawRepresentation: raw)
            let data = try Data(contentsOf: file, options: [.mappedIfSafe])
            verified = key.isValidSignature(signature, for: data)
        }
        guard verified else { throw Problem("官方校验未通过，已停止使用该文件") }
    }

    @concurrent
    static func obtain(_ item: Release, in folder: URL, report: @escaping Report) async throws -> URL {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let existing = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix(item.baseName) && $0.pathExtension == item.product.fileType }
        for file in existing {
            try Task.checkCancellation()
            let stem = file.deletingPathExtension().lastPathComponent
            guard stem == item.baseName || String(stem.dropFirst(item.baseName.count)).wholeMatch(of: /[ ]\([0-9]+\)/) != nil else { continue }
            report(.verifying)
            if (try? verify(file, release: item)) != nil { return file }
        }
        let request = Network.request(item.url, timeout: 60)
        for attempt in 0...1 {
            do {
                try Task.checkCancellation()
                report(.downloading(0))
                let delegate = Transfer(item.url) { report(.downloading($0)) }
                let (temp, response) = try await Network.session.download(for: request, delegate: delegate)
                defer { try? files.removeItem(at: temp) }
                try Network.validate(response, source: item.url)
                try Task.checkCancellation()
                report(.verifying)
                try verify(temp, release: item)
                try Task.checkCancellation()
                // 不覆盖同名旧件。URLSession 的临时文件只在校验成功后移入“下载”。
                var suffix = 0
                while files.fileExists(atPath: name(item, at: folder, suffix: suffix).path) {
                    suffix += 1
                }
                let target = name(item, at: folder, suffix: suffix)
                try files.moveItem(at: temp, to: target)
                return target
            } catch let err as URLError where attempt == 0 && [.networkConnectionLost, .timedOut, .cannotConnectToHost].contains(err.code) {
                report(.retry)
                try await Task.sleep(for: .seconds(2))
            }
        }
        throw Problem("下载未完成，请稍后重试")
    }
}
