import SwiftUI

/// 数据面板：已知大数据目录的迁移（原生搬迁指引 / 链接迁移）+ 离线分叉对账
struct DataPanelView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var items: [DataMigrator.DataLocationItem] = []
    @State private var customItems: [DataMigrator.DataLocationItem] = []
    @State private var divergences: [DataMigrator.DataDivergence] = []
    @State private var isScanning = false
    @State private var activeTaskTitle: String?
    @State private var lastError: String?
    /// 备份总量（所有在线外置卷 .suishouqian-backup 目录的真实大小）
    @State private var backupBytes: Int64 = 0
    /// 备份问题项（孤儿/超期，来自体检引擎 overview 口径）
    @State private var backupIssues: [BackupIssue] = []

    // 版本化备份（Pro）
    @StateObject private var licenseManager = LicenseManager.shared
    @State private var versions: [BackupVersion] = []
    @State private var restoringVersionID: String?

    private let dataMigrator = DataMigrator()

    /// 搜索词：只过滤下方的目录清单；上方的存储概览、备份/版本区始终是全量口径
    @State private var searchText = ""

    /// 清单条目 + 已迁移的自选文件夹（排在后面）
    private var allItems: [DataMigrator.DataLocationItem] { items + customItems }

    private var toolItems: [DataMigrator.DataLocationItem] {
        displayItems.filter { $0.group == .tool }
    }

    /// 按名称/路径过滤后的清单（应用数据与工具目录都跟着筛）
    private var displayItems: [DataMigrator.DataLocationItem] {
        guard !searchText.isEmpty else { return allItems }
        return allItems.filter {
            $0.title.localizedCaseInsensitiveContains(searchText)
                || $0.path.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // 顶栏（v3.6 对标 AppPorts）：搜索 + 「迁移其他文件夹」 + 刷新
            PageToolbar {
                ToolbarSearchField(placeholder: l10n("搜索数据目录…"), text: $searchText)
            } trailing: {
                Button(l10n("迁移其他文件夹…")) { pickAndMigrateCustomFolder() }
                    .controlSize(.small)
                    .disabled(isScanning || activeTaskTitle != nil)
                ToolbarIconButton(
                    help: l10n("刷新"), action: { rescan() },
                    isBusy: isScanning || activeTaskTitle != nil)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // 冷扫描：没有任何数据就用骨架占位，主体不整片空白
                    if isScanning && items.isEmpty && customItems.isEmpty
                        && divergences.isEmpty && versions.isEmpty && backupBytes == 0 {
                        VStack(alignment: .leading, spacing: 10) {
                            ScanBanner(
                                title: l10n("正在扫描数据目录"),
                                detail: l10n("完成后显示可搬迁目录、备份与版本；首次扫描可能需要几十秒")
                            )
                            VStack(alignment: .leading, spacing: 8) {
                                Text(l10n("正在准备数据"))
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                SkeletonRow(lines: 2)
                                SkeletonRow(lines: 2)
                                SkeletonRow(lines: 1)
                            }
                            .padding(12)
                            .surfaceCard(padding: 0)
                        }
                        .padding(.vertical, 4)
                    } else {
                        // 热更新：保留上次结果，顶部一条带说明的扫描条
                        if isScanning {
                            ScanBanner(
                                title: l10n("正在更新数据目录"),
                                detail: l10n("保留上次结果，完成后刷新")
                            )
                        }

                        // —— 数据存储概览（三色分段条 + 圆点图例 + 统计口径）——
                        storageOverview

                        // —— 备份问题：优先级高于历史版本，是当前要处理的实事 ——
                        backupSection

                        // —— 离线分叉：需要用户决策，排在历史版本前 ——
                        if !divergences.isEmpty { divergenceSection }

                        // Pro：历史备份版本（列表/恢复/删除；未解锁显示锁定卡）
                        versionsSection

                        header
                        hint

                        ForEach(displayItems.filter { $0.group == .app }) { item in
                            row(item)
                        }

                        // 工具目录（v3.6）：开发/AI 工具的缓存与模型，单独一组
                        if !toolItems.isEmpty {
                            toolHeader
                            ForEach(toolItems) { item in
                                row(item)
                            }
                        }

                        if displayItems.isEmpty && !isScanning {
                            // 搜索没命中：不说「没有可处理的目录」，也不给重扫按钮
                            if searchText.isEmpty {
                                emptyState
                            } else {
                                noMatchState
                            }
                        }

                        if lastError != nil { errorBanner }
                    }
                }
                .padding(.vertical, 4)
                .padding(.bottom, 28)
            }
            .onAppear {
                licenseManager.refreshEntitlement()
                rescan()
            }

            Divider().padding(.horizontal, 4)
            // 效果图底栏摘要（真实口径）
            MockBottomBar(items: bottomItems)
        }
        // 试用/激活状态变化后重扫：历史版本要从"只数条数"切到带体积的完整列表
        .onChange(of: licenseManager.entitlement) { _, status in
            if status.isActive { rescan() }
        }
    }

    // MARK: - 数据存储概览（效果图三段条）

    /// 三段：迁移备份（蓝）/ 台账管理的应用数据（紫）/ 其他数据（绿，= 外置盘已用 − 前两项）
    private var storageOverview: some View {
        // 全量口径：搜索框里打了字也不能让这条概览跟着变
        let dataBytes = allItems.filter(\.managedByUs).reduce(Int64(0)) { $0 + $1.sizeBytes }
        let externalUsed = appState.externalDrive.map { $0.totalSize - $0.freeSize } ?? 0
        let otherBytes = max(externalUsed - backupBytes - dataBytes, 0)
        let segments = [
            MockSegment(label: l10n("迁移备份"), bytes: backupBytes,
                        color: Color(red: 0.23, green: 0.51, blue: 0.96)),
            MockSegment(label: l10n("应用数据"), bytes: dataBytes, color: MockTheme.accent),
            MockSegment(label: l10n("其他数据"), bytes: otherBytes,
                        color: Color(red: 0.20, green: 0.78, blue: 0.55)),
        ]
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "cylinder")
                    .font(.system(size: 12))
                    .foregroundStyle(MockTheme.accent)
                Text(l10n("数据存储概览"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .tracking(0.5)
                Spacer(minLength: 0)
                if let drive = appState.externalDrive {
                    Text(l10n("已用 %@ / 共 %@", ByteCountFormatter.string(fromByteCount: externalUsed, countStyle: .file), drive.totalFormatted))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            if appState.externalDrive == nil {
                HStack(spacing: 8) {
                    Image(systemName: "externaldrive.badge.exclamationmark")
                        .foregroundColor(MockTheme.warning)
                    Text(l10n("还没有连接目标盘；连接后这里显示迁移备份、应用数据与其他数据的真实占用"))
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: Surface.Corner.panel, style: .continuous)
                        .fill(MockTheme.warning.opacity(0.07))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Surface.Corner.panel, style: .continuous)
                        .strokeBorder(MockTheme.warning.opacity(0.25), lineWidth: 1)
                )
            } else {
                MockSegmentedBar(segments: segments)
                HStack(spacing: 20) {
                    ForEach(segments) { seg in
                        HStack(spacing: 6) {
                            Circle().fill(seg.color).frame(width: 8, height: 8)
                            Text("\(seg.label) \(seg.formatted)")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                        }
                    }
                    Spacer()
                }
                HStack(spacing: 16) {
                    Label(l10n("可释放空间"), systemImage: "rectangle.portrait.and.arrow.right")
                        .font(.system(size: 12))
                    Spacer(minLength: 0)
                    Text(ByteCountFormatter.string(fromByteCount: appState.externalDrive?.freeSize ?? 0, countStyle: .file))
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                    Text(l10n("/ 共 %@", appState.externalDrive?.totalFormatted ?? "-"))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                Text(l10n("口径：外置盘已用 = 迁移备份 + 台账应用数据 + 其他（＝已用 − 前两项）。搜索不影响本卡"))
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .surfaceCard(padding: 0)
    }

    // MARK: - 备份记录（效果图行样式：图标方块 + 标题/副标题 + 大小 + 箭头）

    private var backupSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 小节标题与「应用数据」「数据分叉」同款（此前是 20pt 孤儿字号，
            // 游离在 26pt 页标题与 11pt 小节标题的层级体系之外）
            HStack {
                SectionHeader(title: l10n("备份记录"), systemImage: "externaldrive.badge.timemachine")
                Spacer()
                if !backupIssues.isEmpty {
                    Button(l10n("清理残留")) { appState.activePanel = .health }
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(MockTheme.danger)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7)
                        .background(
                            Capsule().strokeBorder(
                                MockTheme.danger.opacity(0.6),
                                lineWidth: 1)
                        )
                        .buttonStyle(.plain)
                        .help(l10n("去体检页清理（破坏性操作全软件只保留一个入口）"))
                }
            }

            if backupIssues.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(MockTheme.healthGreen)
                    Text(backupBytes > 0
                         ? l10n("备份健康：没有孤儿或超期备份需要清理")
                         : l10n("还没有迁移备份，第一次迁移后会自动留底"))
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
                .mockCard()
            } else {
                ForEach(backupIssues) { issue in
                    HStack(spacing: 12) {
                        MockIconSquare(
                            systemImage: "doc.fill",
                            color: issue.isOrphan ? MockTheme.accent : MockTheme.healthGreen,
                            size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(issue.appName)
                                .font(.system(size: 15, weight: .semibold))
                            Text(issue.isOrphan
                                 ? l10n("孤儿备份（应用已不在）· %lld 天前", issue.ageDays)
                                 : l10n("超过保留期 · %lld 天前", issue.ageDays))
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Text(issue.sizeFormatted)
                            .font(.system(size: 15, weight: .semibold))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.secondary)
                    }
                    .mockCard(padding: 14)
                    .contentShape(Rectangle())
                    .onTapGesture { appState.activePanel = .health }
                }
            }
        }
    }

    // MARK: - 备份版本（Pro）

    private struct VersionGroup: Identifiable {
        let appName: String
        let items: [BackupVersion]
        var id: String { appName }
    }

    private var versionGroups: [VersionGroup] {
        let grouped = Dictionary(grouping: versions, by: \.appName)
        return grouped.keys.sorted().map { name in
            VersionGroup(appName: name,
                         items: grouped[name]!.sorted { $0.createdAt > $1.createdAt })
        }
    }

    private var versionsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionHeader(title: l10n("备份版本"), systemImage: "clock.arrow.circlepath")
                Spacer()
                if licenseManager.entitlement.isActive && !versions.isEmpty {
                    Text(l10n("每个应用保留最近 %lld 个", BackupVersionStore.maxVersionsPerApp))
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                }
            }

            if licenseManager.entitlement.isActive {
                if isScanning {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(l10n("正在读取历史版本…"))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    .padding(.vertical, 8)
                } else if versions.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "clock.arrow.circlepath")
                            .foregroundColor(.secondary)
                        Text(l10n("还没有历史版本。下次迁移时，上一份备份会自动归档到这里。"))
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }
                    .mockCard()
                } else {
                    ForEach(versionGroups) { group in
                        versionGroupCard(group)
                    }
                }
            } else {
                ProLockedCard(
                    icon: "clock.arrow.circlepath",
                    title: l10n("版本化备份（Pro）"),
                    detail: l10n("每次迁移保留最近 5 个历史版本；更新翻车或应用装坏时，一键恢复到任意旧版。"),
                    note: versions.isEmpty
                        ? nil
                        : l10n("已为你保留 %lld 份历史版本，升级或试用后即可恢复。", versions.count))
            }
        }
    }

    private func versionGroupCard(_ group: VersionGroup) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "app.fill")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                Text(group.appName)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Spacer()
                Text(l10n("%lld 个版本", group.items.count))
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .monospacedDigit()
            }
            ForEach(group.items) { version in
                HStack(spacing: 10) {
                    Text(BackupVersionStore.displayText(version.createdAt))
                        .font(.system(size: 12))
                        .monospacedDigit()
                    Text(version.sizeFormatted)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .monospacedDigit()
                    Spacer()
                    Button(l10n("恢复")) { confirmRestore(version) }
                        .controlSize(.small)
                        .disabled(restoringVersionID != nil || appState.isMigrationActive)
                    Button {
                        deleteVersion(version)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.plain)
                    .foregroundColor(.secondary)
                    .disabled(restoringVersionID != nil)
                    .help(l10n("删除这个历史版本（不影响当前应用）"))
                }
                .padding(.vertical, 3)
            }
        }
        .mockCard(padding: 14)
    }

    private func confirmRestore(_ version: BackupVersion) {
        guard let app = appState.apps.first(where: { $0.bundleName == version.appName }) else {
            let alert = NSAlert()
            alert.messageText = l10n("找不到对应的应用")
            alert.informativeText = l10n("「%@」不在当前应用列表里，无法从版本恢复。", version.appName)
            alert.runModal()
            return
        }
        let alert = NSAlert()
        alert.messageText = l10n("把「%@」恢复到 %@ 的版本？",
                                 version.appName,
                                 BackupVersionStore.displayText(version.createdAt))
        alert.informativeText = l10n("\n        当前版本会先存进版本库作为「恢复前快照」，再用这个历史版本替换应用。\n        应用正在运行时会被拒绝，请先退出应用。\n        ")
        alert.addButton(withTitle: l10n("恢复"))
        alert.addButton(withTitle: l10n("取消"))
        alert.alertStyle = .warning
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        restoringVersionID = version.id
        Task { @MainActor in
            let result = await appState.migrator.restoreVersion(version, for: app)
            restoringVersionID = nil
            if result.success {
                await appState.scanApps()
                rescan()
            } else {
                let fail = NSAlert()
                fail.messageText = l10n("恢复失败")
                fail.informativeText = result.error ?? l10n("未知错误")
                fail.runModal()
            }
        }
    }

    private func deleteVersion(_ version: BackupVersion) {
        let alert = NSAlert()
        alert.messageText = l10n("删除这个历史版本？")
        alert.informativeText = l10n("%@ · %@\n\n只删除这一份历史副本，当前应用与当前备份不受影响。",
                                     version.appName,
                                     BackupVersionStore.displayText(version.createdAt))
        alert.addButton(withTitle: l10n("删除"))
        alert.addButton(withTitle: l10n("取消"))
        alert.alertStyle = .warning
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task {
            let ok = await OffPool.run { BackupVersionStore.delete(version) }
            await MainActor.run {
                if ok {
                    versions.removeAll { $0.id == version.id }
                } else {
                    lastError = l10n("删除历史版本失败（目录可能被占用）")
                }
            }
        }
    }

    private var bottomItems: [String] {
        let releasable = backupIssues.reduce(Int64(0)) { $0 + $1.sizeBytes }
        var items = [
            l10n("共 %lld 条待清理备份", backupIssues.count),
            l10n("备份占用 %@", ByteCountFormatter.string(fromByteCount: backupBytes, countStyle: .file)),
        ]
        if releasable > 0 {
            items.append(l10n("可释放 %@", ByteCountFormatter.string(fromByteCount: releasable, countStyle: .file)))
        }
        return items
    }

    private var header: some View {
        HStack {
            SectionHeader(title: l10n("应用数据"), systemImage: "shippingbox")
            Spacer()
            if isScanning || activeTaskTitle != nil {
                ProgressView().controlSize(.small)
                Text(activeTaskTitle ?? l10n("扫描中..."))
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }
        }
    }

    private var toolHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(title: l10n("工具目录"), systemImage: "wrench.and.screwdriver")
            Text(l10n("开发与 AI 工具的下载缓存、模型权重、浏览器驱动。只在装依赖或加载模型时读写，放外置盘不影响日常速度；没插盘时这些工具读不到缓存，个别工具会在原位置重建目录——插回后按上方「分叉」提示处理。"))
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var hint: some View {
        Text(l10n("列出已知安全的数据目录，优先用应用自带的位置设置（零风险），苹果没给入口的才用链接迁移；也可以用「迁移其他文件夹」自选库外的大文件夹（≥100MB），系统目录、资源库、桌面/文稿/下载会被拦下。浏览器、聊天工具等日常热用的数据不建议搬。"))
            .font(.system(size: 11))
            .foregroundColor(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ item: DataMigrator.DataLocationItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "folder.fill")
                    .foregroundColor(.teal)
                    .font(.system(size: 12))

                Text(item.title)
                    .font(.system(size: 13, weight: .medium))

                Text(item.sizeDisplay)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)

                Spacer()

                if item.managedByUs {
                    if item.linkBroken {
                        StatusPill(l10n("硬盘未连接"), systemImage: "externaldrive.badge.exclamationmark",
                                   color: .orange)
                    } else {
                        StatusPill(l10n("已链接迁移"), systemImage: "link", color: .green)
                    }
                } else if item.isSymlink {
                    StatusPill(l10n("已是链接"), systemImage: "link", color: .secondary)
                } else if item.ownerRunning {
                    StatusPill(l10n("应用运行中"), systemImage: "bolt.fill", color: .orange)
                }

                actionButtons(item)
            }

            Text(item.path)
                .font(.system(size: 10))
                .foregroundColor(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)

            if let note = item.note {
                Text(note)
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }
            if case .symlink = item.relocation,
               !item.isSymlink, !item.managedByUs, !item.isWorthMigrating {
                Text(l10n("体积小于 100MB，不值得迁移"))
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 12)
        .cardStyle()
    }

    @ViewBuilder
    private func actionButtons(_ item: DataMigrator.DataLocationItem) -> some View {
        let busy = isScanning || activeTaskTitle != nil

        switch item.relocation {
        case .native(_, let launchAppName):
            Button(l10n("搬迁指引")) { showNativeGuide(item, launchAppName: launchAppName) }
                .controlSize(.small)
                .disabled(busy)
            if item.managedByUs {
                Button(l10n("回迁")) { restoreData(item) }
                    .controlSize(.small)
                    .disabled(busy)
            }
        case .symlink:
            // 只回迁我们自己接管的链接；用户自建链接（非台账管理）一律不碰
            if item.managedByUs {
                Button(l10n("回迁")) { restoreData(item) }
                    .controlSize(.small)
                    .disabled(busy)
            } else if !item.isSymlink {
                Button(l10n("迁移到外置盘")) { migrateData(item) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(busy || !item.isWorthMigrating || item.ownerRunning
                              || appState.externalDrive == nil)
            }
        }
    }

    // MARK: - 离线分叉对账

    private var divergenceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionHeader(title: l10n("数据分叉"), systemImage: "arrow.triangle.branch")
                Spacer()
                Text(l10n("拔盘期间应用重建了目录，插回后两边都有数据"))
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }

            ForEach(divergences) { divergence in
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.orange)
                        .font(.system(size: 11))
                    Text(divergence.title)
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                    Button(l10n("以外置盘为准（本地改名隔离）")) { isolate(divergence) }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                }
                .padding(.vertical, 2)
            }

            Text(l10n("处置会把本地重建的目录改名为「××（离线重建 日期）」留在原地，链接恢复指向外置盘；两边的合并请自行确认后手动处理，工具不做自动合并。"))
                .font(.system(size: 10))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .cardStyle()
    }

    private var emptyState: some View {
        EmptyStateView(
            symbol: "shippingbox",
            accentSymbols: [],
            gradient: [MockTheme.accent, MockTheme.accent.opacity(0.55)],
            title: l10n("没有发现可处理的数据目录"),
            subtitle: l10n("装了剪映、LM Studio、Docker 等应用后，这里会自动出现搬迁入口"),
            actionTitle: l10n("重新扫描"),
            action: rescan,
            reduceMotion: reduceMotion,
            compact: true
        )
        .frame(maxWidth: .infinity)
        .padding(16)
        .surfaceCard(padding: 0)
    }

    /// 搜索无命中：明确是“没匹配”，不假装扫描失败，也不提示重扫
    private var noMatchState: some View {
        EmptyStateView(
            symbol: "line.3.horizontal.decrease.circle",
            accentSymbols: [],
            gradient: [MockTheme.accent, MockTheme.accent.opacity(0.55)],
            title: l10n("未找到匹配的数据目录"),
            subtitle: l10n("搜索词没有命中目录名或完整路径；可以换关键词或清除搜索"),
            reduceMotion: reduceMotion,
            compact: true
        )
        .frame(maxWidth: .infinity)
        .padding(16)
        .surfaceCard(padding: 0)
    }

    /// 扫描失败：与“真没有”分开，保留重试与错误原文
    private var errorBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13))
                .foregroundColor(MockTheme.danger)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(l10n("扫描数据目录失败"))
                    .font(.system(size: 13, weight: .semibold))
                Text(lastError ?? "")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button(l10n("重试")) { rescan() }
                .controlSize(.small)
                .buttonStyle(.bordered)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: Surface.Corner.panel, style: .continuous)
                .fill(MockTheme.danger.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Surface.Corner.panel, style: .continuous)
                .strokeBorder(MockTheme.danger.opacity(0.25), lineWidth: 1)
        )
    }

    // MARK: - Actions

    private func rescan() {
        isScanning = true
        lastError = nil
        let drive = appState.externalDrive?.mountPoint
        let apps = appState.apps
        let mounts = appState.volumeStore.onlineVolumes.map { $0.info.mountPoint }
        let versionsEntitled = ProEntitlement.isEntitled(.versionedBackup)
        Task {
            // 6.6（Muse 审查）：heal 是同步 IO，OffPool 包一层，不占协作线程池
            _ = await OffPool.run { dataMigrator.healDataLinks() }
            let scanned = await dataMigrator.scanDataLocations()
            let custom = await dataMigrator.scanCustomItems()
            let diverged = await dataMigrator.checkDivergences()
            // 效果图「数据存储概览」需要备份真实总量：逐卷扫 .suishouqian-backup（IO 走 OffPool）
            let backupTotal = await OffPool.run {
                mounts.flatMap { BackupLocations.backupRoots(for: $0) }
                    .reduce(Int64(0)) { $0 + AppScanner.directorySizeBytes(atPath: $1) }
            }
            // 备份问题项：与总览同一引擎口径（overview scope 含备份检查，跳过最慢的两项）
            let report = await appState.checkEngine.run(drivePath: drive, apps: apps, scope: .overview)
            // Pro 历史版本：免费用户只数条数（不算大小），解锁后连体积一起读
            let loadedVersions = await OffPool.run { () -> [BackupVersion] in
                var roots: [String] = []
                for mount in mounts {
                    roots.append(contentsOf: BackupLocations.backupRoots(for: mount))
                }
                return BackupVersionStore.listAllVersions(roots: roots,
                                                          computeSize: versionsEntitled)
            }
            // @State 必须主线程写：Task 里的 await 会把续体切到协作池，
            // 原 MainActor.run 不是多余的（自审：替换 rescan 时曾被误删）
            await MainActor.run {
                items = scanned
                customItems = custom
                divergences = diverged
                backupBytes = backupTotal
                backupIssues = report.backups
                versions = loadedVersions
                isScanning = false
            }
        }
    }

    // MARK: - 自选文件夹迁移（v2.11.0）

    /// 选一个库外大文件夹迁到外置盘。护栏在 migrateCustomFolder 里，
    /// 这里只负责选目录、知情确认与进度显示。
    private func pickAndMigrateCustomFolder() {
        guard let drive = appState.externalDrive, activeTaskTitle == nil,
              !isScanning, !appState.isMigrationActive else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = l10n("选择要搬到外置盘的文件夹（≥100MB；系统目录、资源库、桌面/文稿/下载会被拦下）")
        panel.prompt = l10n("选择")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let path = url.path

        let alert = NSAlert()
        alert.messageText = l10n("把这个文件夹搬到外置盘？")
        alert.informativeText = l10n("\n        %@\n\n        将复制到外置盘、校验后在原位置建链接指回外置盘，原件留底可回滚。\n        迁移前请确认没有程序正在往这个文件夹写数据。\n        ", path)
        alert.addButton(withTitle: l10n("开始迁移"))
        alert.addButton(withTitle: l10n("取消"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        beginDataTask(l10n("迁移 自选 · %@...", url.lastPathComponent), operation: .migrate)
        Task { @MainActor in
            let result = await dataMigrator.migrateCustomFolder(
                at: path, drivePath: drive.mountPoint) { _, _ in }
            finishDataTask(error: result.success ? nil : result.error)
            rescan()
        }
    }

    private func showNativeGuide(_ item: DataMigrator.DataLocationItem,
                                 launchAppName: String?) {
        guard case .native(let guide, _) = item.relocation else { return }
        let alert = NSAlert()
        alert.messageText = l10n("「%@」搬迁指引", item.title)
        alert.informativeText = guide + l10n("\n\n让应用自己搬最稳：不建链接、升级不怕、拔盘不分叉。搬完回到这里重新扫描，确认旧位置已清空。")
        alert.addButton(withTitle: launchAppName != nil ? l10n("打开应用") : l10n("知道了"))
        if launchAppName != nil { alert.addButton(withTitle: l10n("关闭")) }
        let result = alert.runModal()

        if result == .alertFirstButtonReturn, let launchAppName {
            launchApp(named: launchAppName)
            AuditLog.append("原生搬迁指引：\(item.title)（已打开 \(launchAppName)）")
        } else {
            AuditLog.append("原生搬迁指引：\(item.title)")
        }
    }

    /// 打开应用（open -a 按名字解析，外置盘软链应用也能找到）
    private func launchApp(named name: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-a", name]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        if (try? process.run()) != nil {
            process.waitUntilExit()
        }
    }

    private func migrateData(_ item: DataMigrator.DataLocationItem) {
        guard let drive = appState.externalDrive, !appState.isMigrationActive else { return }
        let alert = NSAlert()
        alert.messageText = l10n("迁移「%@」到外置硬盘", item.title)
        alert.informativeText = l10n("\n        将复制 %@ 到外置盘，校验通过后在原位置建链接，原件留底可回滚。\n        请确认相关应用当前没有正在写入数据。\n        ", ByteCountFormatter.string(fromByteCount: item.sizeBytes, countStyle: .file))
        alert.addButton(withTitle: l10n("开始迁移"))
        alert.addButton(withTitle: l10n("取消"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        beginDataTask(l10n("迁移 %@...", item.title), operation: .migrate)
        Task { @MainActor in
            let result = await dataMigrator.migrateData(
                item: item, drivePath: drive.mountPoint) { _, _ in }
            finishDataTask(error: result.success ? nil : result.error)
            rescan()
        }
    }

    private func restoreData(_ item: DataMigrator.DataLocationItem) {
        guard let drive = appState.externalDrive, !appState.isMigrationActive else { return }
        // 与迁移方向补上对称的知情确认：回迁会先摘掉原位置的链接，
        // 期间属主应用若在运行，它新建/写入的数据会被复制流程的 removeItem 直接删掉
        let alert = NSAlert()
        alert.messageText = l10n("把「%@」回迁到内置盘？", item.title)
        alert.informativeText = l10n("\n        将删除原位置的链接，把外置盘上的数据复制回内置盘，校验通过后清理外置副本。\n        回迁期间请勿使用相关应用（属主应用正在运行时，工具会直接拒绝回迁）。\n        ")
        alert.addButton(withTitle: l10n("开始回迁"))
        alert.addButton(withTitle: l10n("取消"))
        alert.alertStyle = .warning
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        beginDataTask(l10n("回迁 %@...", item.title), operation: .restore)
        Task { @MainActor in
            let result = await dataMigrator.restoreData(
                item: item, drivePath: drive.mountPoint) { _, _ in }
            finishDataTask(error: result.success ? nil : result.error)
            rescan()
        }
    }

    // MARK: - 数据任务与全局任务状态

    /// 数据任务同样要占用 `AppState.migrationTask`。这不是界面装饰：
    /// 它是 ①强退保护（迁移中退出会二次确认）②与迁移页互斥 的唯一依据。
    /// 此前数据面板只设自己的 activeTaskTitle，于是可以边搬 200GB 数据边发起应用迁移，
    /// 数据搬迁期间强退也不受任何拦截。
    private func beginDataTask(_ title: String,
                               operation: MigrationTask.MigrationOperation) {
        activeTaskTitle = title
        let placeholder = AppItem(name: title, bundleName: "data.task", path: "",
                                  version: nil, size: 0, isSymlink: false,
                                  symlinkTarget: nil, icon: nil)
        appState.migrationTask = MigrationTask(app: placeholder, operation: operation)
    }

    private func finishDataTask(error: String?) {
        activeTaskTitle = nil
        appState.migrationTask = nil
        if let error { lastError = error }
    }

    private func isolate(_ divergence: DataMigrator.DataDivergence) {
        let alert = NSAlert()
        alert.messageText = l10n("数据分叉处置")
        alert.informativeText = l10n("\n        将把本地重建的「%@」改名隔离（保留在原地），链接恢复指向外置盘正本。\n        如果你离线期间产生的数据更重要，请先手动备份，或选择暂不处置。\n        ", divergence.title)
        alert.addButton(withTitle: l10n("以外置盘为准"))
        alert.addButton(withTitle: l10n("取消"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if dataMigrator.isolateDivergence(divergence) {
            divergences.removeAll { $0.id == divergence.id }
        } else {
            lastError = l10n("分叉隔离失败（目录可能被占用）")
        }
    }
}
