import Foundation

/// 诊断包（v3.6，对标 AppPorts 的「导出诊断包」）：
/// 把排查问题需要的几份记录 + 系统信息打成一个 zip 放到桌面。
///
/// 脱敏：文本里的家目录路径一律替换成 `~`（日志/台账里全是绝对路径）。
/// 刻意不收 launch-usage.json——那是用户自己的应用使用记录，排查用不上。
/// 纯文件 IO，体量很小；卷枚举是阻塞 IO，调用方按项目铁律放 OffPool。
enum DiagnosticsExporter {

    typealias VolumeSummary = (name: String, mountPoint: String, total: Int64, free: Int64, isExternal: Bool)

    /// 应用数据目录。测试走 export(from:to:volumes:) 注入临时目录，不碰真实记录
    static let defaultSourceDirectory: String = NSHomeDirectory() + "/Library/Application Support/随手迁"

    /// 要带上的记录文件（存在才收）
    static let includedFiles = [
        "migration.log",              // 审计日志（人类可读）
        "migration-manifest.json",    // 台账
        "operation-journal.jsonl",    // 操作记录（撤销依据）
        "health-history.json",        // 健康分历史
    ]

    // MARK: - 脱敏（纯函数，供测试）

    /// 把家目录路径打码：`/Users/<name>/…` → `~/…`；
    /// `/private/Users/<name>` 这类变体里的用户名也一并换成 `~`。
    static func redact(_ text: String, home: String = NSHomeDirectory()) -> String {
        guard !home.isEmpty, home != "/" else { return text }
        var out = text.replacingOccurrences(of: home, with: "~")
        if let name = home.split(separator: "/").last, !name.isEmpty {
            out = out.replacingOccurrences(of: "/Users/\(name)", with: "/Users/~")
        }
        return out
    }

    // MARK: - 系统信息

    /// 版本 / 系统 / 各卷容量。卷列表由调用方传入（枚举是阻塞 IO，这里不碰磁盘）。
    static func systemInfo(volumes: [VolumeSummary]) -> String {
        let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let os = ProcessInfo.processInfo.operatingSystemVersion
        var lines = [
            "随手迁 \(appVersion)",
            "macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
            "架构 \(architecture)",
            "",
            "卷：",
        ]
        for volume in volumes {
            lines.append("- \(volume.name) \(volume.mountPoint) 总容量 \(format(volume.total)) 可用 \(format(volume.free))\(volume.isExternal ? "（外置）" : "")")
        }
        return redact(lines.joined(separator: "\n")) + "\n"
    }

    private static var architecture: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "x86_64"
        #endif
    }

    private static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    // MARK: - 导出

    /// 导出到桌面，返回 zip 的地址。内部会枚举卷（阻塞 IO）：调用方放 OffPool。
    static func exportToDesktop() throws -> URL {
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        return try export(from: URL(fileURLWithPath: defaultSourceDirectory), to: desktop)
    }

    /// 把记录文件（脱敏后）与系统信息打成 zip 放到 `directory`，返回 zip 地址。
    /// 不传 `volumes` 时现场枚举（DiskMonitor.enumerateVolumes，阻塞）。
    static func export(from source: URL, to directory: URL,
                       volumes: [VolumeSummary]? = nil) throws -> URL {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory
            .appendingPathComponent("suishouqian-diagnostics-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        for name in includedFiles {
            let src = source.appendingPathComponent(name)
            guard let text = try? String(contentsOf: src, encoding: .utf8) else { continue }
            try redact(text).write(
                to: staging.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }

        let info: [VolumeSummary]
        if let volumes {
            info = volumes
        } else {
            let enumerated = DiskMonitor.enumerateVolumes()
            var list: [VolumeSummary] = []
            if let builtin = enumerated.builtin {
                list.append((builtin.name, builtin.mountPoint, builtin.totalSize, builtin.freeSize, false))
            }
            for drive in enumerated.candidates {
                list.append((drive.name, drive.mountPoint, drive.totalSize, drive.freeSize, true))
            }
            info = list
        }
        try systemInfo(volumes: info).write(
            to: staging.appendingPathComponent("system-info.txt"), atomically: true, encoding: .utf8)

        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd-HHmmss"
        let dest = directory.appendingPathComponent("随手迁诊断包-\(fmt.string(from: Date())).zip")
        try? fm.removeItem(at: dest)

        // 系统自带的目录打包：coordinate(.forUploading) 给出的就是一个 zip
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(
            readingItemAt: staging, options: .forUploading, error: &coordinationError
        ) { zipped in
            do {
                try fm.copyItem(at: zipped, to: dest)
            } catch {
                copyError = error
            }
        }
        if let coordinationError { throw coordinationError }
        if let copyError { throw copyError }
        return dest
    }
}
