import Foundation
import AppKit
import CryptoKit

/// Portal 无箭头启动器（v3.5.0）：迁移后在原位置留一个轻量 App bundle，
/// 而不是裸符号链接——Finder/Launchpad 显示原图标、没有小箭头；
/// 双击启动外置盘真身，拔盘后弹窗提示插盘。
///
/// 结构（与普通 App bundle 同形，只是 Contents 里没有真应用）：
///   <原路径>/<AppName>.app/Contents/Info.plist
///                          MacOS/<bash 启动脚本>
///                          Resources/<图标 .icns/.png>
///
/// 安全边界（红线）：
/// - 只在「源位置已被腾空」的前提下落 stub；半成品失败就地清理，绝不吞掉既有内容
/// - remove/rewrite 前先验证这是我们的 stub（Info.plist 标记），不是就拒绝——
///   保证任何路径下都不会误删真应用或外置盘真身
enum PortalStub {
    static let enabledDefaultsKey = "portalStubEnabled"
    static let plistMarkerKey = "SuishouqianPortal"
    static let targetKey = "SuishouqianPortalTarget"
    static let versionKey = "SuishouqianPortalVersion"
    static let bundleIDPrefix = "uk.xios.suishouqian.portal."
    private nonisolated(unsafe) static let fileManager = FileManager.default

    /// 设置开关（迁移收尾选 Portal 还是经典软链接）。默认开启；
    /// 不依赖 App 启动时的 register(defaults:)，测试进程读到的口径一致。
    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledDefaultsKey) as? Bool ?? true
    }

    // MARK: - 识别

    /// 该路径是否是随手迁创建的 Portal 启动器
    static func isPortal(atPath path: String) -> Bool {
        guard path.hasSuffix(".app"), fileManager.fileExists(atPath: path) else { return false }
        guard let plist = infoPlist(at: path) else { return false }
        let marker = plist[plistMarkerKey]
        if let flag = marker as? Bool, flag { return true }
        if let flag = marker as? Int, flag == 1 { return true }
        if let flag = marker as? String, flag == "true" || flag == "1" { return true }
        return false
    }

    /// 启动器指向的外置盘真身绝对路径；不是 stub 或没有目标键时返回 nil
    static func portalTarget(atPath path: String) -> String? {
        guard isPortal(atPath: path) else { return nil }
        return infoPlist(at: path)?[targetKey] as? String
    }

    private static func infoPlist(at path: String) -> [String: Any]? {
        let url = URL(fileURLWithPath: path).appendingPathComponent("Contents/Info.plist")
        guard let dict = NSDictionary(contentsOf: url) else { return nil }
        return dict as? [String: Any]
    }

    /// bundleID 里的稳定哈希：同一路径恒定，改名/重建后不变
    static func stableHash(of path: String) -> String {
        let digest = SHA256.hash(data: Data(path.utf8))
        return digest.map { String(format: "%02x", $0) }.joined().prefix(16).lowercased()
    }

    // MARK: - 创建

    /// 在 `stubPath` 位置创建 Portal 启动器。`stubPath` 必须已腾空（迁移链在删源/
    /// 搬原件之后调用）；落盘前先在同目录建临时 bundle，成功后整体 rename 进位，
    /// 任何一步失败都不会在 stubPath 留半成品。
    static func create(sourcePath: String, targetPath: String, appName: String) throws {
        let dir = (sourcePath as NSString).deletingLastPathComponent
        try ensureDirectory(dir)
        let tmp = "\(dir)/.suishouqian-portal-\(UUID().uuidString)"
        defer { try? fileManager.removeItem(atPath: tmp) }
        try buildBundle(at: tmp, targetPath: targetPath, appName: appName,
                        sourcePath: sourcePath)
        do {
            try fileManager.moveItem(atPath: tmp, toPath: sourcePath)
        } catch {
            throw NSError(domain: "PortalStub", code: 2, userInfo: [
                NSLocalizedDescriptionKey:
                    "无法放入启动器 \(sourcePath)：\(error.localizedDescription)"])
        }
        // LaunchServices 注册与 ad-hoc 签名都是加固项，失败不致命（stub 本身已可用）
        registerWithLaunchServices(atPath: sourcePath)
        adHocSign(atPath: sourcePath)
        AuditLog.append("Portal 启动器已创建 \(appName)：\(sourcePath) → \(targetPath)")
    }

    /// 把已有软链接原子升级为 Portal 启动器（存量迁移升级入口）。
    /// 先把 stub 建到临时名，摘掉旧链接后 rename 换入；
    /// 任何一步失败都把原软链接恢复原位——不留「链接没了、stub 也没了」的中间态。
    static func upgradeFromSymlink(linkPath: String, targetPath: String,
                                   appName: String) throws {
        guard (try? fileManager.destinationOfSymbolicLink(atPath: linkPath)) != nil else {
            throw NSError(domain: "PortalStub", code: 3, userInfo: [
                NSLocalizedDescriptionKey: "该位置不是符号链接，无法升级"])
        }
        let dir = (linkPath as NSString).deletingLastPathComponent
        try ensureDirectory(dir)
        let tmp = "\(dir)/.suishouqian-portal-\(UUID().uuidString)"
        defer { try? fileManager.removeItem(atPath: tmp) }
        try buildBundle(at: tmp, targetPath: targetPath, appName: appName,
                        sourcePath: linkPath)
        do {
            try fileManager.removeItem(atPath: linkPath)
            try fileManager.moveItem(atPath: tmp, toPath: linkPath)
        } catch {
            // 兜底：恢复原软链接，应用入口不丢
            try? fileManager.createSymbolicLink(atPath: linkPath,
                                                withDestinationPath: targetPath)
            throw NSError(domain: "PortalStub", code: 4, userInfo: [
                NSLocalizedDescriptionKey:
                    "换入启动器失败（已恢复原软链接）：\(error.localizedDescription)"])
        }
        registerWithLaunchServices(atPath: linkPath)
        adHocSign(atPath: linkPath)
        AuditLog.append("已升级为 Portal 启动器 \(appName)：\(linkPath) → \(targetPath)")
    }

    // MARK: - 移除 / 自愈改写

    /// 删除启动器。不是我们的 stub 时直接抛错——这是防误删真应用的硬闸。
    static func remove(atPath path: String) throws {
        guard isPortal(atPath: path) else {
            throw NSError(domain: "PortalStub", code: 5, userInfo: [
                NSLocalizedDescriptionKey: "该位置不是随手迁启动器，拒绝删除"])
        }
        try fileManager.removeItem(atPath: path)
    }

    /// 卷改名自愈：原地改写 Info.plist 与启动脚本里的目标路径。
    /// plist 原子替换；脚本整体重写。失败时旧内容原样保留（仍是可用/可再修复状态）。
    static func rewriteTarget(atPath path: String, newTarget: String) throws {
        guard var plist = infoPlist(at: path), isPortal(atPath: path) else {
            throw NSError(domain: "PortalStub", code: 6, userInfo: [
                NSLocalizedDescriptionKey: "该位置不是随手迁启动器，拒绝改写"])
        }
        let appName = (plist["CFBundleName"] as? String)
            ?? ((path as NSString).lastPathComponent.replacingOccurrences(of: ".app", with: ""))
        plist[targetKey] = newTarget
        let plistURL = URL(fileURLWithPath: path).appendingPathComponent("Contents/Info.plist")
        let data = try PropertyListSerialization.data(
            fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: plistURL, options: .atomic)
        try writeLauncherScript(bundlePath: path, targetPath: newTarget, appName: appName)
        adHocSign(atPath: path)
    }

    // MARK: - Bundle 构建

    private static func buildBundle(at bundlePath: String, targetPath: String,
                                    appName: String, sourcePath: String) throws {
        let contents = bundlePath + "/Contents"
        try fileManager.createDirectory(atPath: contents + "/MacOS",
                                        withIntermediateDirectories: true)
        try fileManager.createDirectory(atPath: contents + "/Resources",
                                        withIntermediateDirectories: true)

        var plist: [String: Any] = [
            "CFBundleName": appName,
            "CFBundleDisplayName": appName,
            "CFBundleIdentifier": bundleIDPrefix + stableHash(of: sourcePath),
            "CFBundleExecutable": "launch",
            "CFBundlePackageType": "APPL",
            "CFBundleInfoDictionaryVersion": "6.0",
            "CFBundleShortVersionString": "1.0",
            targetKey: targetPath,
            versionKey: 1,
            plistMarkerKey: true,
        ]
        if let iconFile = installIcon(fromTarget: targetPath, resourcesDir: contents + "/Resources") {
            plist["CFBundleIconFile"] = iconFile
        }
        let plistData = try PropertyListSerialization.data(
            fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: URL(fileURLWithPath: contents + "/Info.plist"), options: .atomic)

        try writeLauncherScript(bundlePath: bundlePath, targetPath: targetPath, appName: appName)
    }

    /// bash 启动脚本：目标在则 open；不在则 osascript 弹窗提示插盘
    private static func writeLauncherScript(bundlePath: String, targetPath: String,
                                            appName: String) throws {
        let target = escape(targetPath)
        let name = escape(appName)
        let script = """
        #!/bin/bash
        TARGET='\(target)'
        if [ -d "$TARGET" ]; then
          /usr/bin/open "$TARGET"
        else
          /usr/bin/osascript -e 'display alert "随手迁" message "「\(name)」的应用本体在外置硬盘上，请连接硬盘后再启动。" as critical'
        fi
        """
        let scriptURL = URL(fileURLWithPath: bundlePath + "/Contents/MacOS/launch")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
    }

    /// 单引号内的转义：' → '\''（bash 拼接写法）
    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "'", with: "'\\''")
    }

    /// 图标：优先拷真身的 CFBundleIconFile（.icns/.png）；
    /// 拷不到用 NSWorkspace 图标渲染 PNG；再失败允许无图标。
    /// 返回放入 Resources 的文件名（供 CFBundleIconFile），无图标返回 nil。
    private static func installIcon(fromTarget target: String,
                                    resourcesDir: String) -> String? {
        let fm = fileManager
        if let targetPlist = NSDictionary(contentsOf:
                URL(fileURLWithPath: target + "/Contents/Info.plist")),
           let raw = targetPlist["CFBundleIconFile"] as? String {
            var name = raw
            if !name.hasSuffix(".icns") && !name.hasSuffix(".png") { name += ".icns" }
            let src = target + "/Contents/Resources/" + name
            if fm.fileExists(atPath: src) {
                do {
                    try fm.copyItem(atPath: src, toPath: resourcesDir + "/" + name)
                    return name
                } catch {}
            }
        }
        // 兜底：把系统渲染的图标写成 PNG（CFBundleIconFile 允许指 png）
        let icon = NSWorkspace.shared.icon(forFile: target)
        if let tiff = icon.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            do {
                try png.write(to: URL(fileURLWithPath: resourcesDir + "/portal.png"))
                return "portal.png"
            } catch {}
        }
        return nil
    }

    private static func ensureDirectory(_ dir: String) throws {
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue else {
            throw NSError(domain: "PortalStub", code: 7, userInfo: [
                NSLocalizedDescriptionKey: "目标目录不存在：\(dir)"])
        }
    }

    /// lsregister -f 注册 LaunchServices（Launchpad/Spotlight 能认到 stub）
    private static func registerWithLaunchServices(atPath path: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath:
            "/System/Library/Frameworks/CoreServices.framework/Frameworks/"
            + "LaunchServices.framework/Support/lsregister")
        process.arguments = ["-f", path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        guard (try? process.run()) != nil else { return }
        _ = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
    }

    /// 本地创建的 bundle 无 quarantine，可不签名；ad-hoc 签一层加固，失败不致命
    private static func adHocSign(atPath path: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = ["--force", "--sign", "-", "--timestamp=none", path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        guard (try? process.run()) != nil else { return }
        _ = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
    }
}
