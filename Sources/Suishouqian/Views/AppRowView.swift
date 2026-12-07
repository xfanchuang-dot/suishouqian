import SwiftUI

struct AppRowView: View {
    let app: AppItem
    @EnvironmentObject var appState: AppState
    
    var body: some View {
        HStack(spacing: 10) {
            IconContainer(icon: app.icon)

            VStack(alignment: .leading, spacing: 2) {
                Text(app.name)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)

                HStack(spacing: 4) {
                    Text(app.sizeFormatted)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)
                        .monospacedDigit()

                    if let version = app.version {
                        Text("·")
                        Text("v\(version)")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }
            }
            // 悬停即知这个应用的更新方式，以及搬走后更新会怎样（不占界面、不主动打扰）
            .help(l10n("更新方式：%@\n\n%@", app.updateMechanism.label, app.updateMechanism.guidance))

            Spacer()

            statusBadge

            // App Store 应用搬走后被更新顶掉的风险最高，给一个安静但看得见的标记
            if app.updateMechanism == .appStore {
                Image(systemName: "apple.logo")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .help(app.updateMechanism.guidance)
            }

            if app.status == .normal && appState.externalDrive != nil {
                // 更新助手进行中（App 已搬回内置盘等待更新/搬回）：给出恢复入口，
                // 否则"稍后"关掉向导后本次运行内就再也找不到它了
                if let pendingSession = appState.updateSessions.first(where: {
                    ($0.bundleID != nil && $0.bundleID == app.bundleID) || $0.appPath == app.path
                }) {
                    Button(l10n("继续更新")) {
                        appState.activeUpdateSession = pendingSession
                        appState.activeUpdateMechanism = app.updateMechanism
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .font(.system(size: 11))
                    .disabled(appState.isMigrationActive)
                    .help(l10n("更新助手进行中：「%@」已在内置盘等待更新，更新完成后在这里点搬回去。", app.name))
                }

                Button(l10n("迁移")) {
                    migrateApp()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .font(.system(size: 11))
                // 迁移/回迁/卸载都是会动文件的互斥操作，任务进行中必须禁用，
                // 否则并发触发会互相覆盖 migrationTask 状态、留下半完成副本
                .disabled(appState.isMigrationActive)
                .help(l10n("\n                迁移：把应用搬到外置盘，并在「应用程序」里留一个链接。\n\n                应用仍会出现在「应用程序」文件夹里，双击、卸载（拖到废纸篓）都和以前一样；\n                启动时链接会被解析到外置盘；自带更新器就地更新（若某次更新后应用不见了，\n                去体检页「从更新缓存恢复」）。\n                "))

                // 纯搬迁与「迁移」并列显示，不做成隐藏菜单——它是对
                // "更新会把迁移顶掉"的机制性解法，必须在动手那一刻就看得见
                Button(l10n("纯搬迁")) {
                    moveToExternal()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .font(.system(size: 11))
                .disabled(appState.isMigrationActive)
                .help(l10n("\n                纯搬迁：把应用搬到外置盘，但不在「应用程序」文件夹留链接。\n\n                好处是从机制上消除\"更新把链接顶掉、迁移被悄悄撤销\"这个问题——\n                应用就住在它自己的位置，自带更新器会就地更新。\n\n                代价：应用不再出现在「应用程序」里，改用 Spotlight / Dock 启动。\n\n                适合：看不出更新方式的应用，或曾经被更新顶掉过迁移的应用。\n                "))

                Button(l10n("卸载")) {
                    uninstallApp()
                }
                .buttonStyle(.plain)
                .foregroundColor(.red)
                .font(.system(size: 11))
                .disabled(appState.isMigrationActive)
                .help(l10n("应用移入废纸篓（可恢复），并顺带排查它在资源库留下的数据"))
            } else if app.status == .externalOnly {
                Button(l10n("搬回内置盘")) {
                    moveBack()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .font(.system(size: 11))
                .disabled(appState.isMigrationActive)

                // 更新助手入口：App Store 应用实测不受更新影响，不显示
                if app.updateMechanism != .appStore {
                    Button(l10n("更新")) {
                        beginUpdate()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .font(.system(size: 11))
                    .disabled(appState.isMigrationActive)
                    .help(l10n("更新助手：把 App 搬回内置盘，你更新完再一键搬回去。\n适合在外置盘上无法自动更新的应用。"))
                }

                relocateMenu

                Button(l10n("卸载")) {
                    uninstallApp()
                }
                .buttonStyle(.plain)
                .foregroundColor(.red)
                .font(.system(size: 11))
                .disabled(appState.isMigrationActive)
            } else if app.status == .migrated {
                HStack(spacing: 4) {
                    Button(l10n("回迁")) {
                        restoreApp()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .font(.system(size: 11))
                    .disabled(appState.isMigrationActive)

                    // 更新助手入口：App Store 应用实测不受更新影响，不显示
                    if app.updateMechanism != .appStore {
                        Button(l10n("更新")) {
                            beginUpdate()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .font(.system(size: 11))
                        .disabled(appState.isMigrationActive)
                        .help(l10n("更新助手：把 App 搬回内置盘，你更新完再一键搬回去。\n适合在外置盘上无法自动更新的应用。"))
                    }

                    // v3.1 盘间迁移：已在外置盘的应用，可直接搬到另一块在线外置盘，
                    // 不经过内置盘中转。Menu 形态——目标盘数量不确定，按钮放不下。
                    relocateMenu

                    Button(l10n("卸载")) {
                        uninstallApp()
                    }
                    .buttonStyle(.plain)
                    .foregroundColor(.red)
                    .font(.system(size: 11))
                    .disabled(appState.isMigrationActive)
                }
            }
        }
        .padding(.vertical, 4)
        .opacity(statusOpacity)
        // v3.5.0：存量升级入口——把经典软链接原子换成无箭头 Portal 启动器
        .contextMenu {
            if app.status == .migrated && app.isSymlink && !app.isPortal {
                Button(l10n("升级为无箭头启动器")) { upgradeToPortal() }
            }
        }
    }

    /// 存量升级：先建 stub 到临时名，rename 换入；失败保留原软链接（升级方内部保证）
    private func upgradeToPortal() {
        guard let target = app.symlinkTarget else { return }
        do {
            try PortalStub.upgradeFromSymlink(
                linkPath: app.path, targetPath: target, appName: app.bundleName)
            Task { await appState.scanApps() }
        } catch {
            AuditLog.append("升级启动器失败 \(app.bundleName)：\(error.localizedDescription)")
            Task { await appState.scanApps() }
        }
    }

    var statusBadge: some View {
        Group {
            switch app.status {
            case .normal:
                EmptyView()
            case .migrated:
                StatusPill(l10n("已迁移"),
                           systemImage: "externaldrive.fill",
                           color: appState.externalDrive != nil ? .green : .gray)
            case .migrating:
                StatusPill(l10n("迁移中"), color: .blue)
            case .restoring:
                StatusPill(l10n("回迁中"), color: .orange)
            case .needsSync:
                StatusPill(l10n("待同步"), systemImage: "clock.fill", color: .orange)
            case .systemApp:
                StatusPill(l10n("系统"), systemImage: "lock.fill", color: .secondary)
            case .externalOnly:
                StatusPill(l10n("在外置盘"), systemImage: "externaldrive",
                           color: appState.externalDrive != nil ? .teal : .gray)
            }
        }
    }
    
    var statusOpacity: CGFloat {
        let livesOnExternal = app.status == .migrated || app.status == .externalOnly
        return livesOnExternal && appState.externalDrive == nil ? 0.5 : 1.0
    }
    
    private func migrateApp() {
        // Task 4：普通迁移入口统一先进全局计划评审（确认后由迁移页执行链接管）。
        // App Store 的更新后果在评审页内展示，入口不再重复确认。
        appState.migrationPlanRequest = MigrationPlanRequest(apps: [app])
    }

    /// 纯搬迁：搬到外置盘但不在「应用程序」留链接（理由见按钮说明）。
    /// 与普通迁移共用同一计划评审和显式确认；更新后果在评审页内展示。
    private func moveToExternal() {
        appState.migrationPlanRequest = MigrationPlanRequest(apps: [app], createsLink: false)
    }
    
    private func restoreApp() {
        guard let drive = appState.externalDrive else { return }
        Task { @MainActor [weak appState] in
            guard let appState else { return }
            let task = MigrationTask(app: app, operation: .restore)
            let taskID = task.id
            appState.migrationTask = task
            
            let state = self.appState  // 值类型捕获，避免 Sendable 警告
            let result = await state.migrator.restore(
                app: app, from: drive.mountPoint,
                phaseProgress: { update in
                    Task { @MainActor in
                        state.reportMigrationProgress(update, taskID: taskID)
                    }
                },
                progress: { @Sendable pct, desc in
                Task { @MainActor in
                    state.reportMigrationProgress(pct, desc, taskID: taskID)
                }
            })
            
            if result.success {
                if var task = state.migrationTask {
                    task.status = .completed
                    state.migrationTask = task
                }
                state.migrationTask = nil
                state.notificationManager.notifyMigrationComplete(
                    appName: app.name, spaceSaved: result.spaceSaved)
                await state.scanApps()
            } else if var t = state.migrationTask {
                t.status = .failed(result.error ?? l10n("未知错误"))
                state.migrationTask = t
                state.notificationManager.notifyMigrationFailed(
                    appName: app.name, error: result.error ?? l10n("未知错误"))
            }
        }
    }
    
    /// 外置盘原住民：复制回内置盘、校验、删外置副本
    // MARK: - v3.1 盘间迁移

    /// 当前应用可搬往的目标盘（在线外置卷，排除所在卷）
    private var relocateTargets: [ManagedVolume] {
        let current = RelocateTargets.currentMount(for: app, volumes: appState.volumeStore.volumes)
        return RelocateTargets.candidates(currentMount: current, volumes: appState.volumeStore.volumes)
    }

    private var relocateMenu: some View {
        Menu(l10n("搬到…")) {
            ForEach(relocateTargets) { vol in
                Button(l10n("%@（可用 %@）", vol.displayName, vol.info.freeFormatted)) {
                    relocateApp(to: vol)
                }
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .font(.system(size: 11))
        .disabled(appState.isMigrationActive || relocateTargets.isEmpty)
        .help(l10n("盘间迁移：把应用从当前外置盘直接搬到另一块外置盘，不经过内置盘中转。\n目标盘空间不足或离线时不会出现在列表里。"))
    }

    /// 盘间迁移执行链：走 migrationTask 通道（全局任务胶囊可见），journal 由
    /// AppMigrator.relocate 内部记录（含 fromUUID/toUUID，撤销可反向搬回）。
    private func relocateApp(to volume: ManagedVolume) {
        guard let fromMount = RelocateTargets.currentMount(
            for: app, volumes: appState.volumeStore.volumes) else { return }
        Task { @MainActor [weak appState] in
            guard let appState else { return }
            let task = MigrationTask(app: app, operation: .relocate)
            let taskID = task.id
            appState.migrationTask = task

            let state = self.appState
            let result = await state.migrator.relocate(
                app: app, fromVolume: fromMount, toVolume: volume.info.mountPoint,
                phaseProgress: { update in
                    Task { @MainActor in
                        state.reportMigrationProgress(update, taskID: taskID)
                    }
                },
                progress: { @Sendable pct, desc in
                Task { @MainActor in
                    state.reportMigrationProgress(pct, desc, taskID: taskID)
                }
            })

            if result.success {
                if var task = state.migrationTask {
                    task.status = .completed
                    state.migrationTask = task
                }
                state.migrationTask = nil
                state.notificationManager.notifyMigrationComplete(
                    appName: app.name, spaceSaved: result.spaceSaved)
                await state.scanApps()
            } else if var t = state.migrationTask {
                t.status = .failed(result.error ?? l10n("未知错误"))
                state.migrationTask = t
                state.notificationManager.notifyMigrationFailed(
                    appName: app.name, error: result.error ?? l10n("未知错误"))
            }
        }
    }

    private func moveBack() {
        guard let drive = appState.externalDrive else { return }
        Task { @MainActor [weak appState] in
            guard let appState else { return }
            let task = MigrationTask(app: app, operation: .restore)
            let taskID = task.id
            appState.migrationTask = task

            let state = self.appState
            let result = await state.migrator.moveBackToInternal(
                app: app, drivePath: drive.mountPoint,
                phaseProgress: { update in
                    Task { @MainActor in
                        state.reportMigrationProgress(update, taskID: taskID)
                    }
                },
                progress: { @Sendable pct, desc in
                Task { @MainActor in
                    state.reportMigrationProgress(pct, desc, taskID: taskID)
                }
            })

            if result.success {
                if var task = state.migrationTask {
                    task.status = .completed
                    state.migrationTask = task
                }
                state.migrationTask = nil
                state.notificationManager.notifyMigrationComplete(
                    appName: app.name, spaceSaved: result.spaceSaved)
                await state.scanApps()
            } else if var t = state.migrationTask {
                t.status = .failed(result.error ?? l10n("未知错误"))
                state.migrationTask = t
                state.notificationManager.notifyMigrationFailed(
                    appName: app.name, error: result.error ?? l10n("未知错误"))
            }
        }
    }


    /// 更新助手第一步：把 App 搬回 /Applications，创建 session，进入"待更新"状态。
    /// migrated 用 restore（删链接、搬回内置盘），externalOnly 用 moveBackToInternal。
    private func beginUpdate() {
        // 该应用已有未完成的更新会话：不再重复开流程，直接调出向导
        if let existing = appState.updateSessions.first(where: {
            ($0.bundleID != nil && $0.bundleID == app.bundleID) || $0.appPath == app.path
        }) {
            appState.activeUpdateSession = existing
            appState.activeUpdateMechanism = app.updateMechanism
            return
        }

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

        Task { @MainActor [weak appState] in
            guard let appState else { return }
            guard let drive = appState.externalDrive else { return }
            let wasMigrated = (app.status == .migrated)
            let originalExternalPath = wasMigrated
                ? (app.symlinkTarget ?? app.path)
                : app.path
            let appFileName = (app.path as NSString).lastPathComponent

            appState.migrationTask = MigrationTask(app: app, operation: .restore)
            let state = appState
            let onProgress: @Sendable (Double, String) -> Void = { @Sendable pct, desc in
                Task { @MainActor in
                    state.reportMigrationProgress(pct, desc)
                }
            }

            let result: AppMigrator.MigrationResult
            if wasMigrated {
                result = await state.migrator.restore(
                    app: app, from: drive.mountPoint, progress: onProgress)
            } else {
                result = await state.migrator.moveBackToInternal(
                    app: app, drivePath: drive.mountPoint, progress: onProgress)
            }

            if result.success {
                state.migrationTask = nil
                let session = UpdateSession(
                    bundleID: app.bundleID,
                    appName: app.name,
                    appPath: "/Applications/\(appFileName)",
                    originalExternalPath: originalExternalPath,
                    wasMigrated: wasMigrated)
                await state.beginUpdateSession(session, mechanism: app.updateMechanism)
                await state.scanApps()
            } else if var t = state.migrationTask {
                t.status = .failed(result.error ?? l10n("未知错误"))
                state.migrationTask = t
                // 失败必须弹出来：这是向导流程的第一步，静默失败=用户"点了没反应"
                let fail = NSAlert()
                fail.messageText = l10n("更新助手未能把「%@」搬回内置盘", app.name)
                fail.informativeText = result.error ?? l10n("未知错误")
                fail.runModal()
            }
        }
    }
    /// 卸载一条龙（v2.13.0）：运行检测 → 应用/备份入废纸篓 → 残留排查（用户确认后清）
    private func uninstallApp() {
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
        Task { @MainActor [weak appState] in
            guard let appState else { return }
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
}
