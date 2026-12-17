import SwiftUI
import AppKit

/// v3.6 侧栏（对标 AppPorts 的版式）：
/// 导航 → 任务中心（带角标）→ 目标存储（盘名/路径/弹出/更换位置）→ 用量条 → 设置 + 外观。
/// 设置从导航列表挪到左下角齿轮（⌘5 / ⌘, 与 Dock 菜单照旧能进设置页）。
struct SidebarView: View {
    @EnvironmentObject var appState: AppState
    @AppStorage("appAppearance") private var appearance = "system"

    private var taskBadge: Int {
        // 任务进行中显示「1」；有失败/取消的收尾结果等用户处理时显示「!」
        appState.isMigrationActive ? 1 : 0
    }

    private var taskNeedsAttention: Bool {
        appState.taskNeedsAttention
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            sidebarHeader

            VStack(spacing: 4) {
                SidebarTabButton(title: l10n("概览"), systemImage: "chart.pie",
                                 isSelected: appState.activePanel == .overview) {
                    appState.activePanel = .overview
                }
                SidebarTabButton(title: l10n("应用"), systemImage: "square.grid.2x2",
                                 isSelected: appState.activePanel == .apps) {
                    appState.activePanel = .apps
                }
                SidebarTabButton(title: l10n("迁移"), systemImage: "arrow.left.arrow.right",
                                 isSelected: appState.activePanel == .migrate) {
                    appState.activePanel = .migrate
                }
                SidebarTabButton(title: l10n("体检"), systemImage: "checkmark.shield",
                                 isSelected: appState.activePanel == .health) {
                    appState.activePanel = .health
                }
                SidebarTabButton(title: l10n("数据"), systemImage: "cylinder",
                                 isSelected: appState.activePanel == .data) {
                    appState.activePanel = .data
                }
                Divider().padding(.vertical, 4)
                SidebarTabButton(title: l10n("任务"), systemImage: "list.bullet",
                                 isSelected: appState.activePanel == .tasks,
                                 badgeCount: taskBadge,
                                 needsAttention: taskNeedsAttention) {
                    appState.activePanel = .tasks
                }
            }

            Divider().padding(.vertical, 4)

            TargetStorageSection(volumeStore: appState.volumeStore) { volume in
                appState.switchTargetVolume(to: volume)
            }

            Spacer(minLength: 8)

            capacitySection

            Divider()

            HStack(spacing: 4) {
                Button {
                    appState.activePanel = .settings
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "gearshape")
                            .font(.system(size: 13))
                        Text(l10n("设置"))
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(appState.activePanel == .settings ? Color.primary : Color.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .frame(height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(appState.activePanel == .settings
                                  ? Color.primary.opacity(0.08) : .clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .keyboardShortcut(",", modifiers: .command)
                .help(Text(l10n("设置")))
                .accessibilityLabel(Text(l10n("设置")))
                .accessibilityAddTraits(appState.activePanel == .settings ? .isSelected : [])

                Button { cycleAppearance() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: appearanceIcon)
                            .font(.system(size: 13))
                        Text(l10n("外观"))
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .frame(height: 30)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .help(Text(l10n("外观 · %@", appearanceTitle)))
                .accessibilityLabel(Text(l10n("外观")))
                .accessibilityValue(Text(appearanceTitle))
            }
            .padding(.horizontal, 4)
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.vertical, 12)
        // 顶部起点：hiddenTitleBar 下系统仍留着标题栏高度的顶部安全区（本机 macOS 27 实测 38pt）。
        // ignoresSafeArea 必须写在弹性 frame 之后才生效：写在 frame 里面时实测不起作用，
        // 首行仍从 38pt 起算（3.5.0 的首行就落在 y=80，交通灯下方空出一大块）。
        // 首行顶 = 12（纵向内边距）+ 22 = 34pt；交通灯下沿实测 24.5pt，留出约 10pt。
        .padding(.top, 22)
        .frame(maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea(.container, edges: .top)
        .navigationSplitViewColumnWidth(min: 185, ideal: 215, max: 280)
        .background(
            Color(nsColor: NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                    ? NSColor(srgbRed: 30 / 255, green: 32 / 255, blue: 36 / 255, alpha: 1)
                    : .white
            })
        )
        .overlay(alignment: .trailing) {
            Rectangle().fill(Surface.hairline).frame(width: 1)
        }
    }

    // MARK: - 外观

    /// 品牌行：图标 + 名称 + 一句话定位，替代旧版直接从导航开始。
    private var sidebarHeader: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(MockTheme.accent.opacity(0.12))
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(MockTheme.accent)
            }
            .frame(width: 26, height: 26)

            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: "随手迁")
                    .font(.system(size: 15, weight: .semibold))
                Text(l10n("迁移与整理"))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var appearanceIcon: String {
        switch appearance {
        case "light": return "sun.max"
        case "dark": return "moon"
        default: return "circle.lefthalf.filled"
        }
    }

    private var appearanceTitle: String {
        switch appearance {
        case "light": return l10n("浅色")
        case "dark": return l10n("深色")
        default: return l10n("跟随系统")
        }
    }

    /// 跟随系统 → 浅色 → 深色 → 跟随系统
    private func cycleAppearance() {
        switch appearance {
        case "system": appearance = "light"
        case "light": appearance = "dark"
        default: appearance = "system"
        }
    }

    // MARK: - 用量条（本机磁盘 + 目标存储）

    private var capacitySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(l10n("存储"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
            VStack(alignment: .leading, spacing: 12) {
            if let builtin = appState.builtinDrive {
                CapacityMeter(title: l10n("本机磁盘"), ratio: builtin.usageRatio,
                              available: builtin.freeSize, fill: MockTheme.builtinBar)
            }
            if let external = appState.externalDrive {
                CapacityMeter(title: l10n("目标存储"), ratio: external.usageRatio,
                              available: external.freeSize, fill: MockTheme.externalBar)
            }
            }
        }
    }
}

/// 目标存储：当前迁移目标盘的盘名、路径、弹出按钮与「更换位置」菜单。
struct TargetStorageSection: View {
    @ObservedObject var volumeStore: VolumeStore
    @EnvironmentObject var appState: AppState
    /// 选择另一块在线外置盘作为目标
    let onChoose: (ManagedVolume) -> Void
    @State private var isEjecting = false

    private var currentMount: String? {
        appState.externalDrive?.mountPoint
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text(l10n("目标存储"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Circle()
                    .fill(appState.externalDrive == nil ? Color.orange : Color.green)
                    .frame(width: 6, height: 6)
                    .accessibilityLabel(Text(appState.externalDrive == nil
                                             ? l10n("目标盘未连接") : l10n("目标盘已连接")))
                Spacer(minLength: 4)
                Button { showInFinder() } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(currentMount == nil)
                .help(Text(l10n("在 Finder 中显示")))
                .accessibilityLabel(Text(l10n("在 Finder 中显示")))

                locationMenu
            }
            .padding(.horizontal, 6)

            if let drive = appState.externalDrive {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .center, spacing: 6) {
                        Text(verbatim: drive.name)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        ejectButton(drive)
                    }
                    Text(verbatim: drive.mountPoint)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(Text(drive.mountPoint))
                        .textSelection(.enabled)
                        .contextMenu {
                            Button(l10n("复制路径")) { copyPath(drive.mountPoint) }
                        }
                }
                .padding(.horizontal, 6)
            } else if let offline = volumeStore.primary {
                // 主盘离线：保留它的名字，提醒用户插回（不静默换成别的盘）
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .center, spacing: 6) {
                        Image(systemName: "externaldrive.badge.xmark")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text(verbatim: offline.displayName)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        StatusChip(l10n("离线"), color: .secondary)
                    }
                    Text(l10n("插回后自动恢复"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 6)
                .help(Text(offline.info.mountPoint))
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "externaldrive.badge.exclamationmark")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(l10n("未检测到外置硬盘，插入后自动识别"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .padding(.horizontal, 6)
            }
        }
    }

    /// 「更换位置」：在线的其他外置盘，当前盘打勾
    private var locationMenu: some View {
        Menu {
            ForEach(volumeStore.onlineVolumes) { volume in
                let isCurrent = volume.info.mountPoint == currentMount
                Button { if !isCurrent { onChoose(volume) } } label: {
                    if isCurrent {
                        Label(volume.displayName, systemImage: "checkmark")
                    } else {
                        Text(verbatim: volume.displayName)
                    }
                }
            }
            if volumeStore.onlineVolumes.isEmpty {
                Text(l10n("没有其他可用的外置盘"))
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(appState.isMigrationActive || volumeStore.onlineVolumes.count < 2)
        .help(Text(l10n("更换迁移目标盘")))
        .accessibilityLabel(Text(l10n("更换迁移目标盘")))
    }

    private func ejectButton(_ drive: DriveInfo) -> some View {
        Button {
            eject(drive)
        } label: {
            Group {
                if isEjecting {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "eject")
                        .font(.system(size: 11, weight: .semibold))
                }
            }
            .foregroundStyle(.secondary)
            .frame(width: 18, height: 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isEjecting || appState.isMigrationActive)
        .help(Text(l10n("弹出外置硬盘")))
        .accessibilityLabel(Text(l10n("弹出外置硬盘")))
    }

    /// 弹出目标盘。拔盘保护（DiskEjectGuard）仍会审批：有应用正从该盘运行、
    /// 或迁移正在搬该盘时会被拦下并说明原因——这里不重复弹框。
    private func eject(_ drive: DriveInfo) {
        guard !isEjecting else { return }
        isEjecting = true
        let name = drive.name
        Task { @MainActor in
            defer { isEjecting = false }
            do {
                // 只卸载这一块卷（不动同物理盘的其他分区）；卸载会经过拔盘保护审批
                try await FileManager.default.unmountVolume(
                    at: URL(fileURLWithPath: drive.mountPoint), options: [])
            } catch {
                // 被自家拔盘保护拦下时，守卫已经发过带原因的通知
                if !appState.wasEjectVetoedRecently {
                    let alert = NSAlert()
                    alert.messageText = l10n("未能弹出「%@」", name)
                    alert.informativeText = error.localizedDescription
                    alert.addButton(withTitle: l10n("好"))
                    alert.runModal()
                }
            }
        }
    }

    private func showInFinder() {
        guard let mount = currentMount else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: mount)])
    }

    private func copyPath(_ path: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(path, forType: .string)
    }
}
