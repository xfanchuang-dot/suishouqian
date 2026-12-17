import SwiftUI

/// 应用行（v3.6，对标 AppPorts）：图标 + 名称 + 状态胶囊 / 大小 / 「…」菜单。
/// 行内不再平铺按钮——操作收进行尾菜单、右键菜单与面板底部操作条（选中后可用），
/// 三处共用 AppActions 里的同一份实现。
struct AppRowView: View {
    let app: AppItem
    @EnvironmentObject var appState: AppState

    private var livesOnExternal: Bool {
        app.status == .migrated || app.status == .externalOnly
    }

    private var canUninstall: Bool {
        !app.isSystemApp && [.normal, .migrated, .externalOnly].contains(app.status)
    }

    /// 真身在离线的外置盘上：整行变淡，与「还在内置盘」区分
    private var isDimmed: Bool {
        livesOnExternal && appState.externalDrive == nil
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: app.icon ?? NSWorkspace.shared.icon(forFile: app.path))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: app.name)
                    .font(Surface.Typography.rowTitle)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(Text(app.bundleName))
                chips
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

            Text(verbatim: app.sizeFormatted)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .frame(width: 64, alignment: .trailing)

            rowMenu
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
        .padding(.horizontal, 12)
        .opacity(isDimmed ? 0.55 : 1)
        .contentShape(Rectangle())
        // 悬停即知这个应用的更新方式，以及搬走后更新会怎样（不占界面、不主动打扰）
        .help(Text(l10n("更新方式：%@\n\n%@", app.updateMechanism.label, app.updateMechanism.guidance)))
        .contextMenu { menuItems }
        // 保留行内按钮，VoiceOver 可以分别选择应用信息和操作
        .accessibilityElement(children: .contain)
    }

    // MARK: - 状态胶囊

    @ViewBuilder
    private var chips: some View {
        HStack(spacing: 6) {
            statusChip
            if app.updateMechanism == .appStore {
                StatusChip("App Store", systemImage: "apple.logo", color: .blue)
            }
            if appState.isRunning(app) {
                StatusChip(l10n("运行中"), systemImage: "play.fill", color: MockTheme.accent)
            }
            resumeUpdateChip
        }
        .lineLimit(1)
    }

    @ViewBuilder
    private var statusChip: some View {
        let online = appState.externalDrive != nil
        switch app.status {
        case .normal, .migrating, .restoring:
            EmptyView()
        case .migrated:
            StatusChip(l10n("已迁移"), systemImage: app.isPortal ? "sparkles" : "link",
                       color: online ? .green : .gray)
        case .needsSync:
            StatusChip(l10n("待同步"), systemImage: "clock.fill", color: .orange)
        case .systemApp:
            StatusChip(l10n("系统"), systemImage: "lock.fill", color: .secondary)
        case .externalOnly:
            StatusChip(l10n("在外置盘"), systemImage: "externaldrive",
                       color: online ? .teal : .gray)
        }
    }

    /// 更新助手进行中（App 已搬回内置盘等待更新/搬回）：恢复入口做成小胶囊
    @ViewBuilder
    private var resumeUpdateChip: some View {
        if app.status == .normal,
           AppActions.pendingUpdateSession(appState, app: app) != nil {
            Button {
                AppActions.resumeUpdate(appState, app: app)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 9, weight: .bold))
                    Text(l10n("继续更新"))
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                }
                .foregroundStyle(MockTheme.accent)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(MockTheme.accent.opacity(0.10), in: Capsule())
                .overlay(Capsule().strokeBorder(MockTheme.accent.opacity(0.25), lineWidth: 0.5))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(appState.isMigrationActive)
            .help(Text(l10n("更新助手进行中：「%@」已在内置盘等待更新，更新完成后在这里点搬回去。", app.name)))
        }
    }

    // MARK: - 行菜单

    private var rowMenu: some View {
        Menu {
            menuItems
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(Text(l10n("更多操作")))
        .help(Text(l10n("更多操作")))
    }

    /// 行尾「…」与右键菜单共用一份条目。
    /// 会动文件的操作在任务进行中禁用（并发触发会互相覆盖 migrationTask、留半完成副本）；
    /// 「在 Finder 中显示 / 复制路径」只读，始终可用。
    @ViewBuilder
    private var menuItems: some View {
        Group {
            if app.status == .normal && !app.isSystemApp {
                Button(l10n("迁移")) {
                    AppActions.requestMigration(appState, apps: [app])
                }
                Button(l10n("纯搬迁")) {
                    AppActions.requestPureMove(appState, apps: [app])
                }
            } else if app.status == .migrated {
                Button(l10n("回迁")) { AppActions.restore(appState, app: app) }
            } else if app.status == .externalOnly {
                Button(l10n("搬回内置盘")) { AppActions.moveBack(appState, app: app) }
            }

            if livesOnExternal {
                Divider()
                if app.updateMechanism != .appStore {
                    // 更新助手入口：App Store 应用实测不受更新影响，不显示
                    Button(l10n("更新")) { AppActions.beginUpdate(appState, app: app) }
                }
                relocateSubmenu
                // v3.5.0：存量升级入口——把经典软链接原子换成无箭头 Portal 启动器
                if app.status == .migrated && app.isSymlink && !app.isPortal {
                    Button(l10n("升级为无箭头启动器")) {
                        AppActions.upgradeToPortal(appState, app: app)
                    }
                }
                Divider()
            }

            // 系统自带应用受 SIP 保护，不提供卸载；迁移中的瞬态也不给入口
            if canUninstall {
                Divider()
                Button(role: .destructive) {
                    AppActions.uninstall(appState, app: app)
                } label: {
                    Text(l10n("卸载"))
                }
            }
        }
        .disabled(appState.isMigrationActive)

        Button(l10n("在 Finder 中显示")) {
            AppActions.showInFinder(app.symlinkTarget ?? app.path)
        }
        Button(l10n("复制路径")) { AppActions.copyPath(app.path) }
    }

    /// 盘间迁移：目标盘数量不确定，做成子菜单
    private var relocateSubmenu: some View {
        let targets = AppActions.relocateTargets(for: app, volumes: appState.volumeStore.volumes)
        return Menu(l10n("搬到…")) {
            ForEach(targets) { vol in
                Button(l10n("%@（可用 %@）", vol.displayName, vol.info.freeFormatted)) {
                    AppActions.relocate(appState, app: app, to: vol)
                }
            }
        }
        .disabled(targets.isEmpty)
        .help(Text(l10n("盘间迁移：把应用从当前外置盘直接搬到另一块外置盘，不经过内置盘中转。\n目标盘空间不足或离线时不会出现在列表里。")))
    }
}
