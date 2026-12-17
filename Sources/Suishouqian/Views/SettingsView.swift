import SwiftUI
import AppKit

/// 设置页（v3.6，对标 AppPorts 的分组卡片）：顶部页签 + 「灰底上浮起的一组组圆角卡」。
/// 侧栏设置页与 ⌘, 独立窗口共用本视图。
/// 开关统一走 UserDefaults（App.swift 里注册默认值），
/// 业务侧每轮 tick/发送前读取，改完即时生效、无需重启。
struct SettingsView: View {
    @EnvironmentObject var appState: AppState

    @AppStorage("spaceGuardEnabled") private var spaceGuard = true
    @AppStorage("newAppReminderEnabled") private var newAppReminder = true
    @AppStorage("ejectGuardEnabled") private var ejectGuard = true
    @AppStorage("notificationsEnabled") private var notifications = true
    @AppStorage("backupRetentionDays") private var backupDays = 7
    @AppStorage("bigFileExtendedScanEnabled") private var bigFileExtended = false
    /// 菜单栏常驻（v3.1 实验开关，默认关）
    @AppStorage("menuBarExtraEnabled") private var menuBarExtra = false
    /// 启动器样式（v3.5.0）：true=Portal 无箭头启动器（默认），false=经典符号链接
    @AppStorage(PortalStub.enabledDefaultsKey) private var portalStyle = true
    /// 备份盘选择（"" = 与应用同盘，默认；否则为卷 UUID）
    @State private var backupVolume: String =
        BackupLocations.alternateVolumeUUID ?? ""
    /// 升级顶掉自动重迁（opt-in，默认关）
    @AppStorage(AutoRemigrateService.enabledKey) private var autoRemigrate = false
    @State private var daemonOn = LaunchAgentManager.isInstalled
    @State private var tab: Tab = SettingsView.initialTab
    /// 权限状态缓存（进设置页时检测一次，避免每次 body 重算都打文件系统）
    @State private var fdaGranted: Bool?

    /// 无人值守截图通道（与 SSQ_PANEL 同款）：SSQ_SETTINGS_TAB=0..5 直接落到指定页签，
    /// 方便自动化验收 Pro 页；正常启动恒为「权限」。
    private static var initialTab: Tab {
        switch ProcessInfo.processInfo.environment["SSQ_SETTINGS_TAB"] {
        case "1": return .general
        case "2": return .backup
        case "3": return .watch
        case "4": return .pro
        case "5": return .about
        default: return .permissions
        }
    }

    enum Tab: Hashable { case permissions, general, backup, watch, pro, about }

    /// 检查更新用（懒启动：点按钮才拉 Sparkle，无启动开销；两实例各自持有无妨）
    @State private var updateManager = UpdateManager()
    /// 支持开发者（Pro 页签与关于页的状态行共用）
    @StateObject private var licenseManager = LicenseManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsTabBar(
                tabs: [(.permissions, l10n("权限")), (.general, l10n("通用")), (.backup, l10n("备份")),
                       (.watch, l10n("外置盘守护")), (.pro, l10n("Pro")), (.about, l10n("关于"))],
                selection: $tab)

            ScrollView {
                VStack(alignment: .leading, spacing: SettingsStyle.groupSpacing) {
                    switch tab {
                    case .permissions: permissionsRows
                    case .general: generalRows
                    case .backup: backupRows
                    case .watch: watchRows
                    case .pro: ProUpgradeContent()
                    case .about: aboutRows
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 6)
                .padding(.bottom, 24)
            }
        }
        .padding(.horizontal, 12)
        .onAppear { licenseManager.refreshEntitlement() }
        // ⚠️ 不做 onAppear 自动探测（v2.3.3 红线）：读 TCC 保护目录在未授予时会弹
        // 授权框，打开设置就弹=弹窗轰炸重演。默认「未知」，用户点「刷新状态」
        // 才真正探测一次——那一刻弹框是用户预期的、可点掉的
    }

    // MARK: - 行组件（v3.6 分组卡：13pt 标题 + 灰说明 + 右侧控件，行间发丝分隔）

    private func switchRow(_ title: String, _ subtitle: String,
                           isOn: Binding<Bool>, disabled: Bool = false,
                           onChange: ((Bool) -> Void)? = nil) -> some View {
        row(title, subtitle) {
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(MockTheme.accent)  // 开关与全应用唯一强调色一致（蓝）
                .disabled(disabled)
                .onChange(of: isOn.wrappedValue) { _, new in onChange?(new) }
        }
    }

    private func row<Control: View>(_ title: String, _ subtitle: String,
                                    @ViewBuilder control: () -> Control) -> some View {
        SettingsRow(title, subtitle, control: control)
    }

    private var rowDivider: some View {
        HairlineDivider()
    }

    // MARK: - 权限检测

    /// 完全磁盘访问权限：尝试读取 TCC 保护目录。
    /// 任一可读即视为已授予；都不存在时返回 nil（未知，不误报）。
    private static func checkFullDiskAccess() -> Bool? {
        let fm = FileManager.default
        let home = NSHomeDirectory()
        let candidates = ["Library/Safari", "Library/Mail", "Library/Messages"]
        var anyExists = false
        for rel in candidates {
            let path = (home as NSString).appendingPathComponent(rel)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { continue }
            anyExists = true
            // 能列出目录内容 = 有 FDA（无 FDA 时 contentsOfDirectory 抛错）
            if (try? fm.contentsOfDirectory(atPath: path)) != nil { return true }
        }
        return anyExists ? false : nil
    }

    private func refreshPermissionStatus() {
        fdaGranted = Self.checkFullDiskAccess()
    }

    /// 权限行：标题 + 状态点 + 副标题 + 右侧「去授权」按钮
    private func permissionRow(_ title: String, _ subtitle: String,
                               status: PermissionStatus,
                               settingsURL: String) -> some View {
        row(title, subtitle) {
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Circle()
                        .fill(status.dotColor)
                        .frame(width: 8, height: 8)
                    Text(status.label)
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
                Button(l10n("去授权")) {
                    if let url = URL(string: settingsURL) {
                        NSWorkspace.shared.open(url)
                    }
                }
                .controlSize(.small)
            }
        }
    }

    enum PermissionStatus {
        case granted, denied, unknown
        var dotColor: Color {
            switch self {
            case .granted: return .green
            case .denied: return .orange
            case .unknown: return .gray
            }
        }
        var label: String {
            switch self {
            case .granted: return l10n("已授予")
            case .denied: return l10n("未授予")
            case .unknown: return l10n("未知")
            }
        }
    }

    // MARK: - 权限

    @ViewBuilder
    private var permissionsRows: some View {
        // 准备情况：迁移/卸载的前提，一次配好后面不折腾。
        // 红线：不自动探测，只由右上角「刷新状态」按钮触发
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(l10n("准备情况"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(l10n("刷新状态")) { refreshPermissionStatus() }
                    .controlSize(.small)
                    .help(Text(l10n("随手迁需要以下权限才能迁移、回迁和卸载应用。配一次，后面不再打扰。")))
            }
            .padding(.horizontal, 4)
            VStack(spacing: 0) {
                permissionRow(
                    l10n("完全磁盘访问权限"),
                    l10n("用于扫描桌面/文稿/下载的大文件。未授予时「扩展扫描」不可用，卸载也可能因权限不足失败（如截图中的错误）。"),
                    status: fdaGranted.map { $0 ? .granted : .denied } ?? .unknown,
                    settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
                rowDivider
                permissionRow(
                    l10n("修改其他应用（App Management）"),
                    l10n("迁移/回迁/卸载都要改动 /Applications；不授予会反复弹「想要修改其他应用程序」。"),
                    status: .unknown,  // 系统不提供 API 查询，只能引导用户手动确认
                    settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppManagement")
                rowDivider
                row(l10n("管理员密码"),
                    l10n("迁移系统自带 root 应用（如 Xcode 命令行工具）时仍会要一次管理员密码。这是安全设计，无法也不应绕过。")) {
                    Image(systemName: "key.fill")
                        .foregroundStyle(.secondary)
                }
            }
            .surfaceCard(padding: 0)
        }
    }

    // MARK: - 通用

    @ViewBuilder
    private var generalRows: some View {
        SettingsGroup(title: l10n("提醒")) {
            switchRow(l10n("内置盘空间守卫"),
                      l10n("内置盘可用空间低于 40GB 时提醒，并附上可迁移应用清单"),
                      isOn: $spaceGuard)
            rowDivider
            switchRow(l10n("新装大应用提醒"),
                      l10n("发现新安装的 ≥500MB 应用时，提醒是否搬到外置硬盘"),
                      isOn: $newAppReminder)
            rowDivider
            switchRow(l10n("系统通知"),
                      l10n("迁移完成/失败、插拔盘、空间告警等通知的总开关"),
                      isOn: $notifications)
        }
        SettingsGroup(title: l10n("安全")) {
            switchRow(l10n("拔盘保护"),
                      l10n("弹出外置盘前自动检查：有应用正从该盘运行、或迁移正在搬该盘时拦下弹出并提醒，其余弹出不打扰"),
                      isOn: $ejectGuard) { on in
                AuditLog.append("拔盘保护开关：\(on ? "开" : "关")")
            }
            rowDivider
            switchRow(l10n("升级顶掉后自动重新迁移"),
                      l10n("应用自带更新器会把软链接换回真目录；开启后启动/插盘时自动检测并重迁（App Store 应用需手动）"),
                      isOn: $autoRemigrate) { on in
                AuditLog.append("自动重迁开关：\(on ? "开" : "关")")
            }
        }
        SettingsGroup(title: l10n("迁移")) {
            row(l10n("启动器样式"),
                l10n("迁移后在「应用程序」留下的入口：智能启动器带原图标、无小箭头，双击即启动外置盘应用；经典符号链接兼容旧习惯")) {
                Picker("", selection: $portalStyle) {
                    Text(l10n("智能启动器（推荐）")).tag(true)
                    Text(l10n("经典符号链接")).tag(false)
                }
                .pickerStyle(.menu)
                .frame(width: 180)
                .onChange(of: portalStyle) { _, new in
                    AuditLog.append("启动器样式：\(new ? "智能启动器" : "经典符号链接")")
                }
            }
            rowDivider
            switchRow(l10n("扩展扫描桌面/文稿/下载"),
                      l10n("默认只扫「资源库」零权限弹窗；开启前请先在「权限」页签授予完全磁盘访问权限"),
                      isOn: $bigFileExtended) { on in
                if on { confirmExtendedScan() }
            }
        }
    }

    /// 开启扩展扫描前的知情确认（无法静默探测授权状态，用引导代替）
    private func confirmExtendedScan() {
        let alert = NSAlert()
        alert.messageText = l10n("开启前请先授予完全磁盘访问权限")
        alert.informativeText = l10n("请在 系统设置 → 隐私与安全性 → 完全磁盘访问权限 中勾选「随手迁」，否则桌面/文稿/下载扫描不到内容，且可能反复弹授权框。")
        alert.addButton(withTitle: l10n("去授权"))
        alert.addButton(withTitle: l10n("仍要开启"))
        alert.addButton(withTitle: l10n("取消"))
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            bigFileExtended = false
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                NSWorkspace.shared.open(url)
            }
        case .alertSecondButtonReturn:
            break
        default:
            bigFileExtended = false
        }
    }

    // MARK: - 备份

    @ViewBuilder
    private var backupRows: some View {
        SettingsGroup(title: l10n("迁移备份")) {
            row(l10n("迁移前备份保留"),
                l10n("每次迁移在外置盘 .suishouqian-backup 留底，超期后下次扫描自动清理；回迁成功即回收")) {
                Picker("", selection: $backupDays) {
                    Text(l10n("7 天")).tag(7)
                    Text(l10n("14 天")).tag(14)
                    Text(l10n("30 天")).tag(30)
                    Text(l10n("90 天")).tag(90)
                }
                .pickerStyle(.menu)
                .frame(width: 110)
            }
            rowDivider
            row(l10n("备份存放位置"),
                l10n("放另一块外置盘：盘体物理损坏时应用与备份不同时丢失。只影响新备份；指定盘离线自动回退同盘")) {
                Picker("", selection: $backupVolume) {
                    Text(l10n("与应用同盘")).tag("")
                    ForEach(appState.volumeStore.onlineVolumes) { vol in
                        Text(vol.displayName).tag(vol.id)
                    }
                }
                .pickerStyle(.menu)
                .frame(width: 160)
                .onChange(of: backupVolume) { _, new in
                    BackupLocations.alternateVolumeUUID = new.isEmpty ? nil : new
                    if new.isEmpty {
                        AuditLog.append("备份存放位置：改回「与应用同盘」")
                    } else {
                        let name = appState.volumeStore.volumes
                            .first { $0.id == new }?.displayName ?? new
                        AuditLog.append("备份存放位置：指定为「\(name)」")
                    }
                }
            }
        }
        SettingsGroup(title: l10n("记录")) {
            row(l10n("审计日志"),
                l10n("迁移、回迁、卸载、修复、备份清理的全部操作记录，可回答「这个应用什么时候被动过」")) {
                Button(l10n("打开日志")) {
                    NSWorkspace.shared.activateFileViewerSelecting([AuditLog.currentLogURL])
                }
                .controlSize(.small)
            }
        }
    }

    // MARK: - 外置盘守护

    @ViewBuilder
    private var watchRows: some View {
        SettingsGroup(title: l10n("插盘")) {
            switchRow(l10n("外置硬盘接入时自动打开随手迁"),
                      appState.externalDrive == nil && !daemonOn
                        ? l10n("插入外置硬盘后才能开启")
                        : l10n("仅在「未挂载 → 已挂载」瞬间唤起一次，应用已在运行时不重复打开"),
                      isOn: $daemonOn,
                      disabled: appState.externalDrive == nil && !daemonOn) { on in
                let ok: Bool
                if on {
                    if let mount = appState.externalDrive?.mountPoint {
                        ok = LaunchAgentManager.install(watchPath: mount)
                    } else {
                        ok = false
                    }
                } else {
                    ok = LaunchAgentManager.uninstall()
                }
                if ok != on { daemonOn = ok }  // 失败回弹到真实状态
            }
            rowDivider
            row(l10n("当前外置硬盘"),
                appState.externalDrive.map { "\($0.name)（\($0.mountPoint)）" } ?? l10n("未连接")) {
                Image(systemName: appState.externalDrive == nil
                      ? "externaldrive.badge.exclamationmark" : "externaldrive.fill")
                    .foregroundStyle(appState.externalDrive == nil ? Color.secondary : .green)
            }
        }
        SettingsGroup(title: l10n("菜单栏")) {
            switchRow(l10n("在菜单栏显示随手迁（实验）"),
                      l10n("只显示各盘可用空间和打开/退出入口，不做后台轮询"),
                      isOn: $menuBarExtra)
        }
    }

    // MARK: - 支持开发者（已迁入「Pro」页签，这里保留状态入口）

    @ViewBuilder
    private var proStatusRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: licenseManager.isPro
                      ? "checkmark.seal.fill" : "heart.fill")
                    .foregroundColor(licenseManager.isPro ? MockTheme.success : MockTheme.accent)
                    .font(.system(size: 16))
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n("Pro 与许可证"))
                        .font(.system(size: 15, weight: .semibold))
                    Text(licenseManager.isPro
                         ? l10n("Pro 已激活（%@），感谢支持！", licenseManager.licensedEmail ?? "")
                         : l10n("¥29 买断：解锁版本化备份与智能迁移建议。"))
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button(l10n("管理")) { tab = .pro }
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, SettingsStyle.rowHorizontalPadding)
        .padding(.vertical, SettingsStyle.rowVerticalPadding)
    }

    // MARK: - 关于

    @State private var isExporting = false

    /// 导出诊断包（文件 IO + 卷枚举都在 OffPool）；成功后在 Finder 里选中
    private func exportDiagnostics() {
        guard !isExporting else { return }
        isExporting = true
        Task { @MainActor in
            defer { isExporting = false }
            do {
                // OffPool.run 不抛错：用 Result 把错误带回来
                let url = try await OffPool.run {
                    Result { try DiagnosticsExporter.exportToDesktop() }
                }.get()
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch {
                let alert = NSAlert()
                alert.messageText = l10n("导出失败：%@", error.localizedDescription)
                alert.addButton(withTitle: l10n("好"))
                alert.runModal()
            }
        }
    }

    private static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
            as? String ?? "?"
    }

    @ViewBuilder
    private var aboutRows: some View {
        // 头部：应用图标 + 名称 + 版本 + 一句话定位
        HStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text(l10n("随手迁"))
                    .font(.system(size: 18, weight: .bold))
                Text(l10n("版本 %@", Self.appVersion))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Text(l10n("把内置盘上的大应用安全搬到外置磁盘，释放空间"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
        .surfaceCard(padding: 0)

        SettingsGroup(title: l10n("应用")) {
            row(l10n("检查更新..."),
                l10n("通过 Sparkle 更新通道检查新版本（未配置通道时会说明原因）")) {
                Button(l10n("检查")) { updateManager.checkForUpdates() }
            }
            rowDivider
            row(l10n("关于面板"),
                l10n("系统标准的应用信息与版权面板")) {
                Button(l10n("打开")) { NSApp.orderFrontStandardAboutPanel(nil) }
            }
            rowDivider
            // v3.6：反馈问题时附上诊断包（日志/台账/系统信息，家目录路径已打码）
            row(l10n("导出诊断包"),
                l10n("把迁移日志、台账与操作记录连同系统信息打包到桌面（用户名路径已打码），反馈问题时附上")) {
                Button(l10n("导出")) { exportDiagnostics() }
                    .disabled(isExporting)
            }
            rowDivider
            // Pro 状态入口（购买/激活/管理已迁入「Pro」页签，避免同一功能两套 UI）
            proStatusRow
        }

        Text(l10n("© 2026 随手迁 · 为个人 Mac 打造的应用迁移工具"))
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 8)
    }
}
