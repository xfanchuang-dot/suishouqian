import SwiftUI

/// 链接体检面板：软链接状态一览 + 备份审计 + 一键修复/清理
///
/// v2.15.0 拆分：检查结果与装载在 `HealthCheckModel`；
/// 建议类分区（高频/长期未用/自启/Spotlight）在 HealthCheckView+Advisors.swift；
/// 问题类分区（回归/备份/残留/大文件）及其动作在 HealthCheckView+Issues.swift。
struct HealthCheckView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // model / isTogglingSpotlight / runCheck 被拆出的 extension 文件引用，不能 private
    @StateObject var model = HealthCheckModel()

    /// UI 瞬态（Spotlight 开关进行中、本轮手动修复条数），不进 Model
    @State var isTogglingSpotlight = false
    @State private var repairedCount = 0

    let checker = HealthChecker()

    var body: some View {
        VStack(spacing: 0) {
            // 顶栏（v3.6 对标 AppPorts）：页面不带大标题，右上角是「扫描中 / 重新扫描」
            PageToolbar {
                EmptyView()
            } trailing: {
                headerControls
            }

            // 磁盘横条（SMART 圆点/测速/离线卡）钉在卡顶，不随下面的列表滚动
            VStack(spacing: 0) {
                DiskBarView()
                    .padding(.horizontal, 14)
                    .padding(.top, 12)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        // 扫描中：微光条扫过，比干转的菊花更有"在干活"的感觉
                        if model.isChecking {
                            // 扫描中：有标题/说明的状态条 + 骨架，不是无标签的渐变条
                            VStack(alignment: .leading, spacing: 10) {
                                ScanBanner(
                                    title: l10n("正在扫描"),
                                    detail: l10n("上次结果会保留，完成后刷新；首次扫描可能需要几十秒")
                                )
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(l10n("正在核查"))
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                    SkeletonRow(lines: 2)
                                    SkeletonRow(lines: 2)
                                }
                                .padding(12)
                                .surfaceCard(padding: 0)
                            }
                            .transition(.opacity)
                        }

                        // 核心状态板：链接一览（健康态也是信息，常驻显示）
                        linkSection
                            .entrance(delay: 0.05)

                        // ── 需要行动：应用/盘处于问题状态，各分区都有修复或恢复动作 ──
                        if hasActionItems {
                            groupHeader(l10n("需要行动"), systemImage: "exclamationmark.circle.fill",
                                        tint: .orange)
                                .entrance(delay: 0.08)
                            if !model.regressions.isEmpty { regressionSection.entrance(delay: 0.1) }
                            if model.diskHealth.contains(where: \.isCritical) {
                                diskHealthSection.entrance(delay: 0.12)
                            }
                            if !model.speedAlerts.isEmpty { speedAlertSection.entrance(delay: 0.14) }
                            if !model.lostVolumes.isEmpty { lostVolumeSection.entrance(delay: 0.16) }
                            if !model.backups.isEmpty { backupSection.entrance(delay: 0.18) }
                            if !model.residues.isEmpty { residueSection.entrance(delay: 0.2) }
                        }

                        // ── 仅供参考：顾问建议与机会，不是问题状态 ──
                        if hasReferenceItems {
                            groupHeader(l10n("仅供参考"), systemImage: "info.circle.fill", tint: .secondary)
                                .entrance(delay: 0.22)
                            if !model.usageSuggestions.isEmpty { usageSection.entrance(delay: 0.24) }
                            if !model.unusedApps.isEmpty { unusedSection.entrance(delay: 0.26) }
                            if !model.launchAgents.isEmpty { launchAgentSection.entrance(delay: 0.28) }
                            if model.spotlightIndexing == true {
                                spotlightSection.entrance(delay: 0.3)
                            } else if model.spotlightIndexing == false {
                                spotlightOffSection.entrance(delay: 0.3)
                            }
                            if !model.bigFiles.isEmpty { bigFileSection.entrance(delay: 0.32) }
                        }

                        if isEmptyPage && !model.isChecking { emptyState }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
            }
            .surfaceCard()
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
        }
        .onAppear {
            runCheck()
            model.computeUsage(apps: appState.apps)
        }
    }

    // MARK: - 页面分组（行动 / 参考）

    /// 有问题状态才显示行动区：各分区本身已按"有问题才渲染"条件挂载
    private var hasActionItems: Bool {
        !model.regressions.isEmpty
            || model.diskHealth.contains(where: \.isCritical)
            || !model.speedAlerts.isEmpty
            || !model.lostVolumes.isEmpty
            || !model.backups.isEmpty
            || !model.residues.isEmpty
    }

    private var hasReferenceItems: Bool {
        !model.usageSuggestions.isEmpty || !model.unusedApps.isEmpty
            || !model.launchAgents.isEmpty || model.spotlightIndexing != nil
            || !model.bigFiles.isEmpty
    }

    private var isEmptyPage: Bool {
        model.links.isEmpty && !hasActionItems && !hasReferenceItems
    }

    /// 分组小标题：比分区标题更轻的一级
    private func groupHeader(_ title: String, systemImage: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(tint)
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(tint)
            Spacer()
        }
    }

    /// 顶栏右侧：扫描中显示转圈 + 文案（带呼吸），否则是「重新扫描」（静止，不呼吸）
    private var headerControls: some View {
        Group {
            if model.isChecking {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text(l10n("扫描中..."))
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
                .breathe()
                .transition(.opacity.combined(with: .scale(scale: 0.95)))
            } else {
                Button(l10n("重新扫描")) {
                    runCheck()
                    model.computeUsage(apps: appState.apps)
                }
                .controlSize(.small)
                .transition(.opacity.combined(with: .scale(scale: 0.95)))
            }
        }
        .animation(reduceMotion ? nil : Motion.snappy, value: model.isChecking)
    }

    private var summary: (healthy: Int, offline: Int, broken: Int) {
        let healthy = model.links.filter { $0.state == .healthy }.count
        let offline = model.links.filter { $0.state == .volumeOffline }.count
        let broken = model.links.filter { $0.state == .broken }.count
        return (healthy, offline, broken)
    }

    private var linkSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            let s = summary
            HStack(spacing: 8) {
                StatusPill(l10n("%@ 正常", s.healthy), systemImage: "checkmark.circle.fill", color: .green)
                    .entrance(delay: 0, distance: 8)
                StatusPill(l10n("%@ 硬盘未连接", s.offline), systemImage: "externaldrive.badge.exclamationmark", color: s.offline > 0 ? .orange : .secondary)
                    .entrance(delay: 0.05, distance: 8)
                StatusPill(l10n("%@ 断链", s.broken), systemImage: "link.badge.plus", color: s.broken > 0 ? .red : .secondary)
                    .entrance(delay: 0.1, distance: 8)
            }
            .animation(reduceMotion ? nil : Motion.snappy, value: s.healthy + s.offline + s.broken)

            if s.broken > 0 {
                Button {
                    repairAll()
                } label: {
                    Label(l10n("一键修复断链"), systemImage: "wand.and.stars")
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
            }

            if repairedCount > 0 {
                Text(l10n("上次修复：%lld 条", repairedCount))
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }

            if model.healedCount > 0 {
                Text(l10n("已按迁移台账自动自愈 %lld 条（卷改名/换挂载点）", model.healedCount))
                    .font(.system(size: 10))
                    .foregroundColor(.green)
            }

            ForEach(model.links) { link in
                linkRow(link)
            }
        }
        .cardStyle()
    }

    private func linkRow(_ link: LinkHealth) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(color(for: link.state))
                .frame(width: 8, height: 8)

            Text(link.appName.replacingOccurrences(of: ".app", with: ""))
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)

            Text(link.state.label)
                .font(.system(size: 11))
                .foregroundColor(color(for: link.state))

            Spacer()

            if link.state == .broken {
                Button(l10n("修复")) { repairOne(link) }
                    .controlSize(.small)
            }
        }
        .padding(.vertical, 3)
    }

    private var emptyState: some View {
        EmptyStateView(
            symbol: "checkmark.seal.fill",
            accentSymbols: ["sparkles", "shield.checkerboard"],
            gradient: [.green, .teal],
            title: l10n("一切正常"),
            subtitle: l10n("没有发现断链或可清理的备份"),
            actionTitle: l10n("重新体检"),
            action: { runCheck() },
            reduceMotion: reduceMotion,
            imageName: "empty-health"
        )
    }

    // MARK: - 链接修复动作

    /// 被 +Issues.swift 的 remigrate 尾部调用，不能 private
    func runCheck() {
        Task {
            await model.refresh(engine: appState.checkEngine,
                                drivePath: appState.externalDrive?.mountPoint,
                                apps: appState.apps)
        }
    }

    private func repairOne(_ link: LinkHealth) {
        if checker.repair(link) {
            runCheck()
            return
        }
        // 修复找不到同名应用：可能不是盘没插，而是更新器把应用本体弄丢了
        //（实测：VS Code 的更新进程写外置盘被系统权限拒绝，旧版移走、新版没写入）
        if let failure = checker.recoverVanishedTarget(link) {
            let alert = NSAlert()
            alert.messageText = l10n("修复失败")
            alert.informativeText = l10n("\n            在所有已挂载硬盘上都没有找到「%@」，更新缓存里也没有可恢复的新版本。\n\n            %@。请插入对应硬盘、重新安装该应用，或手动回迁。\n            ", link.appName, failure)
            alert.runModal()
        } else {
            let alert = NSAlert()
            alert.messageText = l10n("已从更新缓存恢复「%@」", link.appName.replacingOccurrences(of: ".app", with: ""))
            alert.informativeText = l10n("\n            这个应用的更新曾中途失败（更新进程写外置盘被系统权限拒绝，应用本体被移走了）。\n            已把更新缓存里的新版本放回原位，链接已接通。\n\n            提示：这类失败与\"迁移/纯搬迁\"无关，是更新器写外置盘缺权限；\n            若再次发生，可先回迁内置盘完成更新，再迁移出去。\n            ")
            alert.runModal()
            runCheck()
        }
    }

    private func repairAll() {
        var fixed = 0
        for link in model.links where link.state == .broken {
            if checker.repair(link) { fixed += 1 }
        }
        repairedCount = fixed
        runCheck()
    }

    private func color(for state: LinkHealth.LinkState) -> Color {
        switch state {
        case .healthy: return .green
        case .volumeOffline: return .orange
        case .broken: return .red
        }
    }
}
