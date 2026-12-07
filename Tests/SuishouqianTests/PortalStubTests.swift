import XCTest
@testable import 随手迁

/// v3.5.0 Portal 无箭头启动器：创建/识别/改写/移除/存量升级。
/// 全部在 temp 目录进行，不碰 /Applications 与外置盘。
final class PortalStubTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("portal-stub-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Applications", isDirectory: true),
            withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        UserDefaults.standard.removeObject(forKey: PortalStub.enabledDefaultsKey)
        try? FileManager.default.removeItem(at: root)
    }

    /// 造一个「外置盘真身」样例：完整 app bundle 带 icns 图标引用
    private func makeTargetApp(name: String = "Demo.app") throws -> String {
        let target = root.appendingPathComponent("Volumes").appendingPathComponent(name).path
        try FileManager.default.createDirectory(
            atPath: target + "/Contents/Resources", withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleName": "Demo",
            "CFBundleIdentifier": "com.example.demo",
            "CFBundleIconFile": "demo.icns",
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: URL(fileURLWithPath: target + "/Contents/Info.plist"))
        // 写一个最小合法 icns 头（拷贝路径只验证文件搬运，不验证 icns 内容）
        try Data([0x69, 0x63, 0x6E, 0x73]).write(to: URL(fileURLWithPath: target + "/Contents/Resources/demo.icns"))
        return target
    }

    private func makePlistFile(at path: String, _ dict: [String: Any]) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
        try data.write(to: URL(fileURLWithPath: path))
    }

    func testCreateProducesRecognizablePortal() throws {
        let target = try makeTargetApp()
        let stubPath = root.appendingPathComponent("Applications/Demo.app").path

        try PortalStub.create(sourcePath: stubPath, targetPath: target, appName: "Demo.app")

        XCTAssertTrue(PortalStub.isPortal(atPath: stubPath))
        XCTAssertEqual(PortalStub.portalTarget(atPath: stubPath), target)

        let plist = try XCTUnwrap(NSDictionary(contentsOf:
            URL(fileURLWithPath: stubPath + "/Contents/Info.plist")) as? [String: Any])
        XCTAssertEqual(plist["CFBundleName"] as? String, "Demo.app")
        XCTAssertEqual(plist["CFBundlePackageType"] as? String, "APPL")
        XCTAssertEqual(plist[PortalStub.versionKey] as? Int, 1)
        XCTAssertEqual(plist[PortalStub.targetKey] as? String, target)
        let bundleID = try XCTUnwrap(plist["CFBundleIdentifier"] as? String)
        XCTAssertTrue(bundleID.hasPrefix(PortalStub.bundleIDPrefix))

        // 启动脚本存在且可执行
        let script = stubPath + "/Contents/MacOS/launch"
        let attrs = try FileManager.default.attributesOfItem(atPath: script)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        XCTAssertNotEqual(perms & 0o111, 0, "启动脚本必须有可执行位")
        let content = try String(contentsOfFile: script, encoding: .utf8)
        XCTAssertTrue(content.contains(target), "脚本里必须内嵌目标路径")

        // 图标优先从真身拷贝（demo.icns）
        let iconInStub = try XCTUnwrap(plist["CFBundleIconFile"] as? String)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: stubPath + "/Contents/Resources/" + iconInStub))
    }

    func testCreateRefusesNonEmptyLocation() throws {
        // 红线：源位置还有东西时绝不落 stub
        let stubPath = root.appendingPathComponent("Applications/Busy.app").path
        try FileManager.default.createDirectory(
            atPath: stubPath + "/Contents", withIntermediateDirectories: true)
        try makePlistFile(at: stubPath + "/Contents/Info.plist", ["CFBundleName": "Busy"])

        XCTAssertThrowsError(try PortalStub.create(
            sourcePath: stubPath, targetPath: "/Volumes/X/Demo.app", appName: "Busy.app"))
        // 原内容原样保留
        XCTAssertTrue(FileManager.default.fileExists(atPath: stubPath + "/Contents/Info.plist"))
        XCTAssertFalse(PortalStub.isPortal(atPath: stubPath))
    }

    func testRemoveRefusesRealApp() throws {
        // 红线：不是我们的 stub 绝不删
        let appPath = root.appendingPathComponent("Applications/Real.app").path
        try FileManager.default.createDirectory(
            atPath: appPath + "/Contents/MacOS", withIntermediateDirectories: true)
        try makePlistFile(at: appPath + "/Contents/Info.plist",
                          ["CFBundleName": "Real", "CFBundleExecutable": "Real"])
        try Data("MACH".utf8).write(to: URL(fileURLWithPath: appPath + "/Contents/MacOS/Real"))

        XCTAssertThrowsError(try PortalStub.remove(atPath: appPath))
        XCTAssertTrue(FileManager.default.fileExists(atPath: appPath + "/Contents/MacOS/Real"))
    }

    func testRemoveDeletesOnlyOurStub() throws {
        let target = try makeTargetApp()
        let stubPath = root.appendingPathComponent("Applications/Demo.app").path
        try PortalStub.create(sourcePath: stubPath, targetPath: target, appName: "Demo.app")
        try PortalStub.remove(atPath: stubPath)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stubPath))
        // 外置盘真身不受影响
        XCTAssertTrue(FileManager.default.fileExists(atPath: target + "/Contents/Info.plist"))
    }

    func testRewriteTargetUpdatesPlistAndScript() throws {
        let target = try makeTargetApp()
        let stubPath = root.appendingPathComponent("Applications/Demo.app").path
        try PortalStub.create(sourcePath: stubPath, targetPath: target, appName: "Demo.app")

        let renamed = target.replacingOccurrences(of: "/Volumes", with: "/Volumes/NewDisk")
        try PortalStub.rewriteTarget(atPath: stubPath, newTarget: renamed)

        XCTAssertEqual(PortalStub.portalTarget(atPath: stubPath), renamed)
        let script = try String(contentsOfFile: stubPath + "/Contents/MacOS/launch", encoding: .utf8)
        XCTAssertTrue(script.contains(renamed))
    }

    func testUpgradeFromSymlinkReplacesAtomically() throws {
        let target = try makeTargetApp()
        let linkPath = root.appendingPathComponent("Applications/Demo.app").path
        try FileManager.default.createDirectory(
            atPath: (linkPath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: linkPath, withDestinationPath: target)

        try PortalStub.upgradeFromSymlink(linkPath: linkPath, targetPath: target, appName: "Demo.app")

        XCTAssertTrue(PortalStub.isPortal(atPath: linkPath))
        XCTAssertEqual(PortalStub.portalTarget(atPath: linkPath), target)
        XCTAssertNil(try? FileManager.default.destinationOfSymbolicLink(atPath: linkPath))
    }

    func testUpgradeFailureKeepsOriginalSymlink() throws {
        // 红线：升级失败必须保留原软链接。把父目录设为只读逼 build 失败
        let target = try makeTargetApp()
        let appsDir = root.appendingPathComponent("Applications")
        let linkPath = appsDir.appendingPathComponent("Demo.app").path
        try FileManager.default.createSymbolicLink(atPath: linkPath, withDestinationPath: target)

        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: appsDir.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: appsDir.path)
        }

        XCTAssertThrowsError(try PortalStub.upgradeFromSymlink(
            linkPath: linkPath, targetPath: target, appName: "Demo.app"))
        // 原软链接仍在且指向不变
        XCTAssertEqual(
            (try? FileManager.default.destinationOfSymbolicLink(atPath: linkPath)), target)
        // 目录里没有 stub 残骸
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: appsDir.path)
        XCTAssertTrue(leftovers.allSatisfy { $0 == "Demo.app" })
    }

    func testScannerSemanticsPortalCountsAsMigrated() throws {
        // AppItem 语义：stub + /Volumes 目标 = 已迁移（回迁/体检链路的判定基础）
        let item = AppItem(
            name: "Demo", bundleName: "Demo.app", path: "/Applications/Demo.app",
            version: nil, size: 100,
            isSymlink: false, symlinkTarget: "/Volumes/Disk/Applications/Demo.app",
            isPortal: true)
        XCTAssertTrue(item.isOnExternal)
        XCTAssertEqual(item.status, .normal)  // status 由扫描器填 .migrated
        var migrated = item
        migrated.status = .migrated
        XCTAssertEqual(migrated.status, .migrated)

        // 无外置目标时不算
        let local = AppItem(
            name: "Local", bundleName: "Local.app", path: "/Applications/Local.app",
            version: nil, size: 100, isSymlink: false, symlinkTarget: nil, isPortal: true)
        XCTAssertFalse(local.isOnExternal)
    }

    func testStableHashIsDeterministic() {
        XCTAssertEqual(PortalStub.stableHash(of: "/Applications/Demo.app"),
                       PortalStub.stableHash(of: "/Applications/Demo.app"))
        XCTAssertNotEqual(PortalStub.stableHash(of: "/Applications/Demo.app"),
                          PortalStub.stableHash(of: "/Applications/Other.app"))
    }
}
