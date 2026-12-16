import AppKit

/// 应用行的全部操作（v3.6 从旧 AppRowView 的行内按钮抽出）。
/// 行尾「…」菜单、右键菜单、面板底部操作条三处共用同一份实现；
/// 每个函数的行为与 v3.5 的行内按钮逐字一致（确认框、预检、任务通道、通知）。
@MainActor
enum AppActions {

    // MARK: - 迁出

    /// 迁移：统一先进全局计划评审（确认后由迁移页执行）。
    /// App Store 的更新后果在评审页内展示，入口不再重复确认。
    static func requestMigration(_ appState: AppState, apps: [AppItem]) {
        guard !apps.isEmpty else { return }
        appState.migrationPlanRequest = MigrationPlanRequest(apps: apps)
    }

    /// 纯搬迁：搬到外置盘但不在「应用程序」留链接（理由见按钮说明）。
    /// 与普通迁移共用同一计划评审和显式确认。
    static func requestPureMove(_ appState: AppState, apps: [AppItem]) {
        guard !apps.isEmpty else { return }
        appState.migrationPlanRequest = MigrationPlanRequest(apps: apps, createsLink: false)
    }

    // MARK: - 迁回

    /// 已迁移应用回迁：摘掉链接、原件搬回「应用程序」
    static func restore(_ appState: AppState, app: AppItem) {
        // 行菜单/操作条在任务进行中已禁用；这里再兜一道：菜单开着时任务起来了也不会并发
        guard !appState.isMigrationActive, let drive = appState.externalDrive else { return }
        Task { @MainActor in
            let task = MigrationTask(app: app, operation: .restore)
            let taskID = task.id
            appState.migrationTask = task

            let result = await appState.migrator.restore(
                app: app, from: drive.mountPoint,
                phaseProgress: { update in
                    Task { @MainActor in
                        appState.reportMigrationProgress(update, taskID: taskID)
                    }
                },
                progress: { @Sendable pct, desc in
                    Task { @MainActor in
                        appState.reportMigrationProgress(pct, desc, taskID: taskID)
                    }
            })

            if result.success {
                if var task = appState.migrationTask {
                    task.status = .completed
                    appState.migrationTask = task
                }
                appState.migrationTask = nil
                appState.notificationManager.notifyMigrationComplete(
                    appName: app.name, spaceSaved: result.spaceSaved)
                await appState.scanApps()
            } else if var t = appState.migrationTask {
                t.status = .failed(result.error ?? l10n("未知错误"))
                appState.migrationTask = t
                appState.notificationManager.notifyMigrationFailed(
                    appName: app.name, error: result.error ?? l10n("未知错误"))
            }
        }
    }

    /// 外置盘原住民：复制回内置盘、校验、删外置副本
    static func moveBack(_ appState: AppState, app: AppItem) {
        guard !appState.isMigrationActive, let drive = appState.externalDrive else { return }
        Task { @MainActor in
            let task = MigrationTask(app: app, operation: .restore)
            let taskID = task.id
            appState.migrationTask = task

            let result = await appState.migrator.moveBackToInternal(
                app: app, drivePath: drive.mountPoint,
                phaseProgress: { update in
                    Task { @MainActor in
                        appState.reportMigrationProgress(update, taskID: taskID)
                    }
                },
                progress: { @Sendable pct, desc in
                    Task { @MainActor in
                        appState.reportMigrationProgress(pct, desc, taskID: taskID)
                    }
            })

            if result.success {
                if var task = appState.migrationTask {
                    task.status = .completed
                    appState.migrationTask = task
                }
                appState.migrationTask = nil
                appState.notificationManager.notifyMigrationComplete(
                    appName: app.name, spaceSaved: result.spaceSaved)
                await appState.scanApps()
            } else if var t = appState.migrationTask {
                t.status = .failed(result.error ?? l10n("未知错误"))
                appState.migrationTask = t
                appState.notificationManager.notifyMigrationFailed(
                    appName: app.name, error: result.error ?? l10n("未知错误"))
            }
        }
    }

    /// 批量迁回本机：已迁移（留了链接/启动器）的走回迁，外置盘原住民走搬回。
    /// 与 v3.5「回迁选中」同一串行安全链——服务端同时只接受一个迁移任务。
    static func returnToInternal(_ appState: AppState, apps: [AppItem]) {
        guard !appState.isMigrationActive, let drive = appState.externalDrive else { return }
        let targets = apps.filter { $0.status == .migrated || $0.status == .externalOnly }
        guard !targets.isEmpty else { return }

        Task { @MainActor in
            for app in targets {
                let task = MigrationTask(app: app, operation: .restore)
                let taskID = task.id
                appState.migrationTask = task
                let progress: @Sendable (Double, String) -> Void = { pct, file in
                    Task { @MainActor in
                        // 节流上报：直接写 migrationTask 会让 200+ 列表行每秒重算 body
                        appState.reportMigrationProgress(pct, file, taskID: taskID)
                    }
                }
                let phaseProgress: @Sendable (AppMigrator.MigrationProgressUpdate) -> Void = { update in
                    Task { @MainActor in
                        appState.reportMigrationProgress(update, taskID: taskID)
                    }
                }
                let result = app.status == .externalOnly
                    ? await appState.migrator.moveBackToInternal(
                        app: app, drivePath: drive.mountPoint,
                        phaseProgress: phaseProgress, progress: progress)
                    : await appState.migrator.restore(
                        app: app, from: drive.mountPoint,
                        phaseProgress: phaseProgress, progress: progress)
                if var current = appState.migrationTask {
                    current.status = result.success
                        ? .completed : .failed(result.error ?? l10n("未知错误"))
                    appState.migrationTask = current
                }
                // 批量里某一项失败不该静默：全局胶囊会立刻被下一项顶掉
                if !result.success {
                    appState.notificationManager.notifyMigrationFailed(
                        appName: app.name, error: result.error ?? l10n("未知错误"))
                }
            }
            appState.migrationTask = nil
            await appState.scanApps()
        }
    }

    // MARK: - 盘间迁移（v3.1）

    /// 当前应用可搬往的目标盘（在线外置卷，排除所在卷）
    static func relocateTargets(for app: AppItem, volumes: [ManagedVolume]) -> [ManagedVolume] {
        let current = RelocateTargets.currentMount(for: app, volumes: volumes)
        return RelocateTargets.candidates(currentMount: current, volumes: volumes)
    }

    /// 单个应用搬到另一块外置盘（行菜单「搬到 ›」）
    static func relocate(_ appState: AppState, app: AppItem, to volume: ManagedVolume) {
        relocate(appState, apps: [app], to: volume)
    }

    /// 盘间迁移执行链：走 migrationTask 通道（全局任务胶囊可见），journal 由
    /// AppMigrator.relocate 内部记录（含 fromUUID/toUUID，撤销可反向搬回）。
    /// 多选时逐个执行——前一个收尾后才起下一个（并发触发会互相覆盖 migrationTask、留半完成副本）。
    static func relocate(_ appState: AppState, apps: [AppItem], to volume: ManagedVolume) {
        guard !appState.isMigrationActive, !apps.isEmpty else { return }
        Task { @MainActor in
            var lastFailed = false
            for app in apps {
                // 应用此刻不在任何在线外置卷上（比如刚被拔盘）就跳过，不占任务通道
                guard let fromMount = RelocateTargets.currentMount(
                    for: app, volumes: appState.volumeStore.volumes) else { continue }
                let task = MigrationTask(app: app, operation: .relocate)
                let taskID = task.id
                appState.migrationTask = task

                let result = await appState.migrator.relocate(
                    app: app, fromVolume: fromMount, toVolume: volume.info.mountPoint,
                    phaseProgress: { update in
                        Task { @MainActor in
                            appState.reportMigrationProgress(update, taskID: taskID)
                        }
                    },
                    progress: { @Sendable pct, desc in
                        Task { @MainActor in
                            appState.reportMigrationProgress(pct, desc, taskID: taskID)
                        }
                })

                lastFailed = !result.success
                if var current = appState.migrationTask {
                    current.status = result.success
                        ? .completed : .failed(result.error ?? l10n("未知错误"))
                    appState.migrationTask = current
                }
                if result.success {
                    // 单个搬完报一声完成；批量只报失败（与「迁回内置盘」批量一致）
                    if apps.count == 1 {
                        appState.notificationManager.notifyMigrationComplete(
                            appName: app.name, spaceSaved: result.spaceSaved)
                    }
                } else {
                    // 批量里某一项失败不该静默：全局胶囊会立刻被下一项顶掉
                    appState.notificationManager.notifyMigrationFailed(
                        appName: app.name, error: result.error ?? l10n("未知错误"))
                }
            }
            // 最后一项失败时把失败任务留在胶囊里给用户看原因（与单个迁回失败一致）
            if !lastFailed {
                appState.migrationTask = nil
            }
            await appState.scanApps()
        }
    }

    // MARK: - 更新助手

    /// 该应用若有未完成的更新会话则调出向导（「稍后」关掉后的唯一回入口）
    static func resumeUpdate(_ appState: AppState, app: AppItem) {
        guard let session = pendingUpdateSession(appState, app: app) else { return }
        appState.activeUpdateSession = session
        appState.activeUpdateMechanism = app.updateMechanism
    }

    static func pendingUpdateSession(_ appState: AppState, app: AppItem) -> UpdateSession? {
        appState.updateSessions.first {
            ($0.bundleID != nil && $0.bundleID == app.bundleID) || $0.appPath == app.path
        }
    }

    /// 更新助手第一步：把 App 搬回 /Applications，创建 session，进入"待更新"状态。
    /// migrated 用 restore（删链接、搬回内置盘），externalOnly 用 moveBackToInternal。
    static func beginUpdate(_ appState: AppState, app: AppItem) {
        // 该应用已有未完成的更新会话：不再重复开流程，直接调出向导
        if let existing = pendingUpdateSession(appState, app: app) {
            appState.activeUpdateSession = existing
            appState.activeUpdateMechanism = app.updateMechanism
            return
        }
        guard !appState.isMigrationActive else { return }

        // 运行预检（真实本体路径）：第一腿搬回内置盘前应用必须已退出，
        // 否则迁移引擎会静默拒绝——用户只见"点了没反应"（实测反馈）
        guard UpdateQuitPrompt.ensureNotRunning(appPath: app.symlinkTarget ?? app.path) else {
            return
        }

        let alert = NSAlert()
        alert.messageText = l10n("用更新助手更新「%@」？", app.name)
        alert.informativeText = l10n("随手迁会先把 App 搬回「应用程序」（内置盘）。\n\n然后你去更新它（自带更新器 / 官网下载新版），更新完点「搬回去」，随手迁再把它搬回外置盘原来的位置。")
        alert.addButton(withTitle: l10n("开始"))
        alert.addButton(withTitle: l10n("取消"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        Task { @MainActor in
            guard let drive = appState.externalDrive else { return }
            let wasMigrated = (app.status == .migrated)
            let originalExternalPath = wasMigrated
                ? (app.symlinkTarget ?? app.path)
                : app.path
            let appFileName = (app.path as NSString).lastPathComponent

            appState.migrationTask = MigrationTask(app: app, operation: .restore)
            let onProgress: @Sendable (Double, String) -> Void = { @Sendable pct, desc in
                Task { @MainActor in
                    appState.reportMigrationProgress(pct, desc)
                }
            }

            let result: AppMigrator.MigrationResult
            if wasMigrated {
                result = await appState.migrator.restore(
                    app: app, from: drive.mountPoint, progress: onProgress)
            } else {
                result = await appState.migrator.moveBackToInternal(
                    app: app, drivePath: drive.mountPoint, progress: onProgress)
            }

            if result.success {
                appState.migrationTask = nil
                let session = UpdateSession(
                    bundleID: app.bundleID,
                    appName: app.name,
                    appPath: "/Applications/\(appFileName)",
                    originalExternalPath: originalExternalPath,
                    wasMigrated: wasMigrated)
                await appState.beginUpdateSession(session, mechanism: app.updateMechanism)
                await appState.scanApps()
            } else if var t = appState.migrationTask {
                t.status = .failed(result.error ?? l10n("未知错误"))
                appState.migrationTask = t
                // 失败必须弹出来：这是向导流程的第一步，静默失败=用户"点了没反应"
                let fail = NSAlert()
                fail.messageText = l10n("更新助手未能把「%@」搬回内置盘", app.name)
                fail.informativeText = result.error ?? l10n("未知错误")
                fail.runModal()
            }
        }
    }

    // MARK: - 卸载 / 启动器

    /// 卸载一条龙（v2.13.0）：运行检测 → 应用/备份入废纸篓 → 残留排查（用户确认后清）
    static func uninstall(_ appState: AppState, app: AppItem) {
        // 运行中的应用不能卸（会留下半删状态与失控的数据写入）
        if let running = AppMigrator.runningAppName(matching: app.path) {
            let alert = NSAlert()
            alert.messageText = l10n("「%@」正在运行", running)
            alert.informativeText = l10n("请先退出应用再卸载。")
            alert.runModal()
            return
        }

        let alert = NSAlert()
        alert.messageText = l10n("确认卸载「%@」？", app.name)
        alert.informativeText = l10n("\n        应用本体与迁移备份将移入废纸篓（可恢复），台账同步清理。\n        卸载完成后还会帮你排查它在「资源库」里留下的数据，由你确认后再清。\n        ")
        alert.addButton(withTitle: l10n("卸载"))
        alert.addButton(withTitle: l10n("取消"))
        alert.alertStyle = .warning
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let drivePath = appState.externalDrive?.mountPoint
        let checker = HealthChecker()
        Task { @MainActor in
            let result = await appState.migrator.uninstall(app: app, drivePath: drivePath)
            guard result.success else {
                let fail = NSAlert()
                fail.messageText = l10n("卸载未能完成")
                fail.informativeText = result.error ?? l10n("未知错误")
                fail.runModal()
                return
            }

            // 残留排查含 du（阻塞子进程）：OffPool；报给用户、用户点头才清
            let leftovers = await OffPool.run {
                checker.residues(forUninstalledApp: app.name, bundleID: app.bundleID)
            }
            if !leftovers.isEmpty {
                let total = leftovers.reduce(Int64(0)) { $0 + $1.sizeBytes }
                let names = leftovers.prefix(5)
                    .map { "\($0.name)（\($0.sizeFormatted)）" }
                    .joined(separator: "、")
                let ask = NSAlert()
                ask.messageText = l10n("发现 %lld 项残留数据，共 %@", leftovers.count, ByteCountFormatter.string(fromByteCount: total, countStyle: .file))
                ask.informativeText = l10n("%@\n\n是「%@」留在资源库里的数据，一并移入废纸篓吗？", names, app.name)
                ask.addButton(withTitle: l10n("一并清理"))
                ask.addButton(withTitle: l10n("保留"))
                ask.alertStyle = .warning
                if ask.runModal() == .alertFirstButtonReturn {
                    for item in leftovers {
                        _ = await checker.recycleResidue(item)
                    }
                }
            }

            appState.notificationManager.notifyUninstalled(appName: app.name)
            await appState.scanApps()
        }
    }

    /// 存量升级：把经典软链接原子换成无箭头 Portal 启动器。
    /// 先建 stub 到临时名，rename 换入；失败保留原软链接（升级方内部保证）
    static func upgradeToPortal(_ appState: AppState, app: AppItem) {
        guard let target = app.symlinkTarget else { return }
        do {
            try PortalStub.upgradeFromSymlink(
                linkPath: app.path, targetPath: target, appName: app.bundleName)
            Task { await appState.scanApps() }
        } catch {
            AuditLog.append("升级启动器失败 \(app.bundleName)：\(error.localizedDescription)")
            // 用户亲手点的菜单项：只写日志等于「点了没反应」，失败要当面说
            let alert = NSAlert()
            alert.messageText = l10n("升级启动器失败")
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: l10n("好"))
            alert.runModal()
            Task { await appState.scanApps() }
        }
    }

    // MARK: - 小工具

    static func showInFinder(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    static func copyPath(_ path: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(path, forType: .string)
    }
}
