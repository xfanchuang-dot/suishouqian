import XCTest
@testable import 随手迁

/// v3.6 对标 AppPorts 的界面改造里可以脱离界面验证的部分：
/// 双栏归属、列排序、时间线失败原因、诊断包脱敏与打包、工具目录的安全边界。
final class AppPortsParityTests: XCTestCase {

    private func app(_ name: String, size: Int64 = 100,
                     status: AppItem.AppStatus = .normal,
                     symlink: Bool = false, target: String? = nil) -> AppItem {
        var item = AppItem(
            name: name, bundleName: "\(name).app",
            path: target ?? "/Applications/\(name).app",
            version: nil, size: size, isSymlink: symlink, symlinkTarget: target)
        item.status = status
        return item
    }

    private var homeName: String {
        URL(fileURLWithPath: NSHomeDirectory()).lastPathComponent
    }

    // MARK: - 应用页双栏归属

    func testPaneFollowsWhereTheBodyLives() {
        XCTAssertEqual(app("Local").pane, .local)
        XCTAssertEqual(app("Safari", status: .systemApp).pane, .local)
        // 已迁移：/Applications 里只是链接，真身在外置盘 → 归「外置盘应用」栏
        let migrated = app("Linked", status: .migrated, symlink: true,
                           target: "/Volumes/Ext/Applications/Linked.app")
        XCTAssertEqual(migrated.pane, .external)
        let native = app("Native", status: .externalOnly,
                         target: "/Volumes/Ext/Applications/Native.app")
        XCTAssertEqual(native.pane, .external)
        XCTAssertEqual(app("Sync", status: .needsSync).pane, .external)
    }

    func testTransientStatesFollowTheRealBody() {
        // 迁移/回迁进行中：真身已在外置盘的归外置盘栏，否则留在本机栏
        let movingOut = app("A", status: .migrating, symlink: true,
                            target: "/Volumes/Ext/Applications/A.app")
        XCTAssertEqual(movingOut.pane, .external)
        XCTAssertEqual(app("B", status: .restoring).pane, .local)
    }

    // MARK: - 列排序

    func testSortDefaultsToLargestFirstAndTogglesOnSameColumn() {
        let apps = [app("Small", size: 10), app("Big", size: 900), app("Mid", size: 50)]
        var sort = AppListSort()
        XCTAssertEqual(sort.sorted(apps).map(\.name), ["Big", "Mid", "Small"])
        sort.select(.size)   // 同一列再点一次 → 升序
        XCTAssertTrue(sort.ascending)
        XCTAssertEqual(sort.sorted(apps).map(\.name), ["Small", "Mid", "Big"])
    }

    func testSortByNameStartsAscendingAndBreaksTiesByName() {
        let apps = [app("zeta", size: 5), app("Alpha", size: 5), app("beta", size: 5)]
        var sort = AppListSort()
        sort.select(.name)
        XCTAssertEqual(sort.option, .name)
        XCTAssertTrue(sort.ascending)
        XCTAssertEqual(sort.sorted(apps).map(\.name), ["Alpha", "beta", "zeta"])
        // 体积相同时按名称稳定排序：重扫后行序不抖
        XCTAssertEqual(AppListSort().sorted(apps).map(\.name), ["Alpha", "beta", "zeta"])
    }

    // MARK: - 时间线

    func testFailureReasonStripsTheJournalPrefix() {
        func entry(_ result: String) -> JournalEntry {
            JournalEntry(id: UUID(), at: Date(), op: .migrate, appName: "X", params: [:],
                         result: result, snapshotID: nil, backupPath: nil, undoneBy: nil)
        }
        XCTAssertNil(JournalPresentation.failureReason(entry("ok")))
        XCTAssertEqual(JournalPresentation.failureReason(entry("failed: 回迁复制失败")), "回迁复制失败")
        XCTAssertEqual(JournalPresentation.failureReason(entry("failed:目标路径无法访问")), "目标路径无法访问")
        XCTAssertEqual(JournalPresentation.failureReason(entry("别的写法")), "别的写法")
    }

    func testJournalPresentationCoversEveryOperation() {
        // 每种操作都有图标/文案：新增 case 时这里先红，避免时间线出现空行
        let ops: [JournalOperation] = [.migrate, .restore, .moveBack, .uninstall,
                                       .remigrate, .relocate, .undo, .backupRestore]
        for op in ops {
            XCTAssertFalse(JournalPresentation.icon(op).isEmpty)
            XCTAssertFalse(JournalPresentation.title(op).isEmpty)
        }
    }

    // MARK: - 诊断包

    func testDiagnosticsRedactHomePaths() {
        let out = DiagnosticsExporter.redact(
            "/Users/tester/Library/Application Support/随手迁/a.log /private/Users/tester/x /Volumes/Ext/y",
            home: "/Users/tester")
        XCTAssertFalse(out.contains("tester"))
        XCTAssertTrue(out.contains("~/Library/Application Support/随手迁/a.log"))
        XCTAssertTrue(out.contains("/Volumes/Ext/y"))
        // 空家目录不改写任何内容
        XCTAssertEqual(DiagnosticsExporter.redact("/Users/a", home: ""), "/Users/a")
    }

    func testDiagnosticsExportZipsRedactedRecordsAndSystemInfo() throws {
        let fm = FileManager.default
        let src = fm.temporaryDirectory.appendingPathComponent("diag-src-\(UUID().uuidString)", isDirectory: true)
        let out = fm.temporaryDirectory.appendingPathComponent("diag-out-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: src, withIntermediateDirectories: true)
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: src)
            try? fm.removeItem(at: out)
        }
        let home = NSHomeDirectory()
        try "迁移成功 \(home)/Applications/X.app".write(
            to: src.appendingPathComponent("migration.log"), atomically: true, encoding: .utf8)
        // 使用记录不该进诊断包
        try "{\"apps\":[]}".write(
            to: src.appendingPathComponent("launch-usage.json"), atomically: true, encoding: .utf8)

        let volumes: [DiagnosticsExporter.VolumeSummary] = [
            ("Samsung", "/Volumes/Samsung", 200, 100, true),
        ]
        let zip = try DiagnosticsExporter.export(from: src, to: out, volumes: volumes)
        XCTAssertTrue(fm.fileExists(atPath: zip.path))
        XCTAssertEqual(zip.pathExtension, "zip")

        let info = try unzip(zip, "system-info.txt")
        XCTAssertFalse(info.contains(homeName), "系统信息里的用户名要打码")
        XCTAssertTrue(info.contains("Samsung"))
        XCTAssertTrue(info.contains("/Volumes/Samsung"))

        let log = try unzip(zip, "migration.log")
        XCTAssertFalse(log.contains(homeName), "日志里的家目录要打码")
        XCTAssertTrue(log.contains("~/Applications/X.app"))
        XCTAssertTrue(log.contains("迁移成功"), "原文其余内容保持不变")

        XCTAssertThrowsError(try unzip(zip, "launch-usage.json"))
    }

    /// 读 zip 里的单个条目。管道纪律：先把输出读到 EOF 再等进程退出。
    private func unzip(_ zip: URL, _ entry: String) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-p", zip.path, "*\(entry)"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw NSError(domain: "unzip", code: Int(process.terminationStatus))
        }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - 工具目录

    func testToolFolderEntriesStayInsideHomeDotFolders() {
        let tools = DataMigrator.catalog.filter { $0.group == .tool }
        XCTAssertGreaterThanOrEqual(tools.count, 8)
        for tool in tools {
            XCTAssertTrue(tool.homeRelativePath.hasPrefix("~/"), "只收家目录下的位置：\(tool.id)")
            XCTAssertFalse(tool.homeRelativePath.contains("/Applications"), "\(tool.id) 不碰应用程序目录")
            // 清单安全测试的红线不放宽：~/Library 下的缓存一条都不收
            XCTAssertFalse(tool.homeRelativePath.contains("Library/"), "\(tool.id) 触碰 ~/Library")
            XCTAssertFalse(tool.relocation.isNativeGuide, "工具目录走链接迁移：\(tool.id)")
            XCTAssertFalse(tool.title.isEmpty)
            XCTAssertFalse(tool.note?.isEmpty ?? true, "\(tool.id) 要有一句说明")
        }
        // 既有应用数据条目仍在默认分组；外置盘目录名（Data-<id>）不撞车
        XCTAssertEqual(DataMigrator.catalog.first { $0.id == "huggingface-cache" }?.group, .app)
        XCTAssertEqual(DataMigrator.catalog.first { $0.id == "ios-backup" }?.group, .app)
        let names = DataMigrator.catalog.map { DataMigrator.manifestName(for: $0.id) }
        XCTAssertEqual(names.count, Set(names).count)
    }
}
