import Foundation

nonisolated struct Schedule: Equatable, Codable, Sendable {
    var enabled = true
    var hour = 10
    var minute = 0

    var time: Date {
        get { Calendar.current.date(from: DateComponents(hour: hour, minute: minute)) ?? .now }
        set {
            hour = Calendar.current.component(.hour, from: newValue)
            minute = Calendar.current.component(.minute, from: newValue)
        }
    }

    static let key = "dailyCheck"
    static let label = "local.01player.Downloader.daily"
    static let fire = Notification.Name(label + ".check")

    static func load() -> Self {
        if let data = UserDefaults.standard.data(forKey: key),
           let value = try? JSONDecoder().decode(Self.self, from: data),
           (0..<24).contains(value.hour), (0..<60).contains(value.minute) { return value }
        return Self()
    }

    func plist(for app: URL) throws -> Data {
        let job: [String: Any] = [
            "Label": Self.label, "LimitLoadToSessionType": "Aqua",
            "ProgramArguments": ["/usr/bin/open", "-g", "-n", app.path, "--args", "--scheduled"],
            "StartCalendarInterval": ["Hour": hour, "Minute": minute]
        ]
        return try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0)
    }

    @concurrent
    func register() async throws {
        let fm = FileManager.default
        let folder = fm.homeDirectoryForCurrentUser.appending(path: "Library/LaunchAgents")
        let file = folder.appending(path: Self.label + ".plist")
        let domain = "gui/\(getuid())"
        let service = domain + "/" + Self.label
        let data = try plist(for: Bundle.main.bundleURL)
        func launch(_ args: String...) -> Bool { Command.run("/bin/launchctl", args) }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        guard (try? fm.destinationOfSymbolicLink(atPath: file.path)) == nil else { throw Problem("定时任务路径被占用") }
        let old = fm.fileExists(atPath: file.path) ? try Data(contentsOf: file) : nil
        if let old {
            let dict = try PropertyListSerialization.propertyList(from: old, format: nil) as? [String: Any]
            guard dict?["Label"] as? String == Self.label, let args = dict?["ProgramArguments"] as? [String],
                  args.first == "/usr/bin/open", args.last == "--scheduled"
            else { throw Problem("已有其他定时任务使用此文件") }
        }
        let running = launch("print", service)
        let target = enabled ? data : nil
        if old != target || running != enabled {
            guard !running || (old != nil && launch("bootout", service)) else {
                throw Problem("无法修改已有任务，请检查后台项目权限")
            }
            do {
                if enabled {
                    try data.write(to: file, options: .atomic)
                    guard launch("bootstrap", domain, file.path), launch("print", service) else {
                        throw Problem("定时检查未启用，请检查系统设置中的后台项目")
                    }
                } else if old != nil {
                    try fm.removeItem(at: file)
                }
            } catch {
                if launch("print", service) { _ = launch("bootout", service) }
                if let old {
                    try? old.write(to: file, options: .atomic)
                    if running { _ = launch("bootstrap", domain, file.path) }
                } else { try? fm.removeItem(at: file) }
                throw error
            }
        }
        UserDefaults.standard.set(try JSONEncoder().encode(self), forKey: Self.key)
    }
}
