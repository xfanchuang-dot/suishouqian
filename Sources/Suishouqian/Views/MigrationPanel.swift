import SwiftUI

struct MigrationPanel: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var batchSummary: String?
    /// 一键腾空间选择结果先暂存，等建议 Sheet 关闭后再打开统一的迁移计划审阅。
    @State private var pendingSpaceFreeRequest: MigrationPlanRequest?
    @State private var showPlanSheet = false
    @State private var showHistory = false
    private let dataMigrator = DataMigrator()

    // 智能迁移建议（Pro）
    @StateObject private var licenseManager = LicenseManager.shared
    @State private var recommendations: [SmartRecommendation] = []
    @State private var adviceScanning = false
    @State private var adviceLoaded = false
    
    var body: some View {
        // 冷静控制台版：唯一主操作（实色 accent 胶囊）+ 状态卡 + 底部任务统计条
        let movableApps = appState.apps.filter { $0.status == .normal }
        let migratedApps = appState.apps.filter { $0.status == .migrated }
        return VStack(spacing: 0) {
            // 顶栏（v3.6 对标 AppPorts）：页面不带大标题，次要动作放右上角
            PageToolbar {
                EmptyView()
            } trailing: {
                Button(l10n("迁移历史")) { showHistory = true }
                    .controlSize(.small)
            }

            ScrollView {
                VStack(spacing: 20) {
                    // 唯一主操作（Task 5）：实色 accent「生成安全计划」——
                    // 点击后先进全局计划评审 Sheet，看到完整计划并「确认并开始」才执行
                    if !movableApps.isEmpty && appState.externalDrive != nil {
                        PrimaryActionButton(
                            title: l10n("生成安全计划"),
                            systemImage: "doc.text.magnifyingglass",
                            enabled: !appState.isMigrationActive) {
                            migrateAll()
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 12)
                    }

                    // 计划预览：可迁移数量 / 预计释放空间 / 目标盘，与主操作上下连续
                    if !movableApps.isEmpty, let drive = appState.externalDrive {
                        let size = movableApps.reduce(Int64(0)) { $0 + $1.size }
                        HStack(spacing: 8) {
                            Image(systemName: "square.stack.2x2")
                                .font(.system(size: 12))
                                .foregroundStyle(MockTheme.accent)
                            Text(l10n("%lld 个应用可迁移 · 可释放 %@", movableApps.count,
                                     ByteCountFormatter.string(fromByteCount: size, countStyle: .file)))
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            Label(l10n("目标 %@", drive.name), systemImage: "externaldrive.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: Surface.Corner.panel, style: .continuous)
                                .fill(Surface.content)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: Surface.Corner.panel, style: .continuous)
                                .strokeBorder(Surface.hairline, lineWidth: 1)
                        )
                    }

                    // 当前任务 / 终态结果：统一委托给执行视图
                    // （Task 3：阶段时间线 + 协作式取消 + 成功/取消/失败安全文案面）
                    if appState.migrationTask != nil || appState.migrationOutcome != nil
                        || !appState.migrationBatchResults.isEmpty {
                        MigrationExecutionView(
                            task: appState.migrationTask,
                            outcome: appState.migrationOutcome,
                            outcomeTaskID: appState.migrationOutcomeTaskID,
                            batchResults: appState.migrationBatchResults,
                            onOpenApps: { appState.activePanel = .apps },
                            onShowHistory: { showHistory = true })
                            // Task 5：迁移状态卡统一 10pt 圆角（Theme.Corner.card）
                            // + 细边框/阴影，与评审 Sheet 的卡片同一套静观感
                            .cardStyle()
                    } else if appState.apps.isEmpty || appState.externalDrive == nil {
                        emptyState
                    }

                    // 智能迁移建议（Pro）：排序 + 理由 + 一键计划；未解锁显示锁定卡
                    smartAdviceSection

                    if let summary = batchSummary {
                        Text(summary)
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity)
                    }

                    // 次级命令（Task 5 降级）：文字 + 发丝描边胶囊，权重一律低于
                    // 唯一主操作；「盘要退休」保留橙色文字以携带既有警告语义
                    if !appState.apps.isEmpty && appState.externalDrive != nil {
                        HStack(spacing: 10) {
                            if !migratedApps.isEmpty {
                                Button(l10n("全部回迁（%lld 个）", migratedApps.count)) { restoreAll() }
                                    .secondaryCommand()
                            }
                            Button(l10n("一键腾空间…")) { showPlanSheet = true }
                                .secondaryCommand()
                                .disabled(appState.volumeStore.onlineVolumes.isEmpty)
                                .help(l10n("告诉它想腾出多少空间，引擎自动挑出性价比最高的一批应用并给出理由"))
                            Button(l10n("盘要退休…")) { retireWizard() }
                                .secondaryCommand(tint: MockTheme.statOrange)
                                .help(l10n("换盘、卖盘、盘快不行了？把这块盘上由随手迁管理的内容全部迁回内置盘"))
                        }
                        .buttonStyle(.borderless)
                        .monospacedDigit()
                        .disabled(appState.isMigrationActive)
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .sheet(isPresented: $showPlanSheet, onDismiss: presentPendingSpaceFreeReview) {
                SpaceFreePlanSheet { assignments in
                    pendingSpaceFreeRequest = MigrationPlanRequest(assignments: assignments)
                }
            }
            .sheet(isPresented: $showHistory) {
                MigrationHistoryView()
                    .environmentObject(appState)
            }

            Divider().padding(.horizontal, 4)
            // 效果图底栏：任务统计（真实口径：待迁移/已迁移/可释放）；数字统一等宽
            MockBottomBar(items: bottomItems(movable: movableApps, migrated: migratedApps))
                .monospacedDigit()
        }
        // Task 4：评审通过的计划唯一消费点。
        // onAppear 覆盖「从别的页面确认后切到迁移页」的挂载场景；
        // onChange 覆盖「已在本页（一键迁移全部）确认」的场景。
        // 取走即置 nil：两条路即使同时触发，也只会有一方拿到非 nil 值，
        // 一份计划恰好执行一次。
        .onAppear { consumeApprovedPlan() }
        .onChange(of: appState.approvedMigrationPlan?.id) { _, _ in consumeApprovedPlan() }
    }

    // MARK: - 智能迁移建议（Pro）

    @ViewBuilder
    private var smartAdviceSection: some View {
        if licenseManager.entitlement.isActive {
            unlockedAdviceCard
        } else {
            ProLockedCard(
                icon: "wand.and.stars",
                title: l10n("智能迁移建议（Pro）"),
                detail: l10n("按占用空间 × 闲置时长排序，附上理由，一键生成迁移计划；最近 14 天用过的不会被推荐。"),
                note: adviceTeaser)
                .onAppear { loadAdvice() }
        }
    }

    /// 免费态钩子：不跑 mdls，只用体积算一句"值多少"
    private var adviceTeaser: String? {
        let candidates = SmartAdvice.candidates(appState.apps)
        guard !candidates.isEmpty else { return nil }
        let bytes = candidates.reduce(Int64(0)) { $0 + $1.size }
        return l10n("内置盘还有 %lld 个应用（共 %@）适合迁出。", candidates.count,
                    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
    }

    private var unlockedAdviceCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(MockTheme.accent)
                Text(l10n("智能迁移建议"))
                    .font(.system(size: 14, weight: .semibold))
                if let days = licenseManager.trialDaysLeft {
                    StatusPill(l10n("试用剩 %lld 天", days), color: MockTheme.statOrange)
                }
                Spacer()
                Button { loadAdvice(force: true) } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .disabled(adviceScanning)
                .help(l10n("重新分析使用记录"))
            }

            if adviceScanning {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(l10n("正在分析使用记录…"))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                .padding(.vertical, 6)
            } else if recommendations.isEmpty {
                Text(adviceLoaded
                     ? l10n("没有值得优先搬走的应用：要么都不大，要么最近 14 天都用过。")
                     : l10n("应用列表还在扫描中…"))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            } else {
                ForEach(Array(recommendations.prefix(SmartAdvice.displayLimit))) { rec in
                    adviceRow(rec)
                }
                HStack(spacing: 8) {
                    Text(l10n("共 %lld 个 · 可腾出 %@", recommendations.count,
                              ByteCountFormatter.string(
                                fromByteCount: SmartAdvice.totalSavings(recommendations),
                                countStyle: .file)))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .monospacedDigit()
                    Spacer()
                    Button(l10n("按建议生成计划")) {
                        appState.migrationPlanRequest =
                            MigrationPlanRequest(apps: recommendations.map(\.app))
                    }
                    .controlSize(.small)
                    .disabled(appState.isMigrationActive)
                }
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .mockCard()
        .onAppear { loadAdvice() }
        .onChange(of: licenseManager.entitlement) { _, status in
            if status.isActive { loadAdvice(force: true) }
        }
    }

    private func adviceRow(_ rec: SmartRecommendation) -> some View {
        HStack(spacing: 10) {
            if let icon = rec.app.icon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 22, height: 22)
                    .cornerRadius(5)
            } else {
                Image(systemName: "app.fill")
                    .font(.system(size: 14))
                    .foregroundColor(.secondary)
                    .frame(width: 22)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(rec.app.name)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Text(rec.reasons.joined(separator: " · "))
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(rec.sizeText)
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
                .foregroundColor(.secondary)
        }
        .padding(.vertical, 2)
    }

    private func loadAdvice(force: Bool = false) {
        guard licenseManager.entitlement.isActive else {
            recommendations = []
            return
        }
        guard !adviceScanning else { return }
        guard force || !adviceLoaded else { return }
        let apps = appState.apps
        let candidates = SmartAdvice.candidates(apps)
        guard !candidates.isEmpty else {
            recommendations = []
            adviceLoaded = true
            return
        }
        adviceScanning = true
        // 只把 Sendable 的键值对交给 OffPool（AppItem 含 NSImage，不跨线程捕获）
        let scanItems: [(id: String, path: String)] = candidates.map {
            ($0.bundleID ?? $0.path, $0.path)
        }
        Task {
            let lastUsed = await OffPool.run { () -> [String: Date] in
                var result: [String: Date] = [:]
                for item in scanItems {
                    if let date = UnusedAppsCheck.lastUsedDate(atPath: item.path) {
                        result[item.id] = date
                    }
                }
                return result
            }
            await MainActor.run {
                recommendations = SmartAdvice.rank(apps: apps, lastUsed: lastUsed)
                adviceScanning = false
                adviceLoaded = true
            }
        }
    }

    // 旧 taskCard 已移除（Task 3 Step 4）：无法完全委托给 MigrationExecutionView
    // （进度条、取消控制、状态呈现整体迁入执行视图），按计划整卡替换。

    private func bottomItems(movable: [AppItem], migrated: [AppItem]) -> [String] {
        let savable = movable.reduce(0) { $0 + $1.size }
        var items = [l10n("%lld 个待迁移", movable.count), l10n("%lld 个已迁移", migrated.count)]
        if savable > 0 {
            items.append(l10n("可释放 %@", ByteCountFormatter.string(fromByteCount: savable, countStyle: .file)))
        }
        return items
    }

    private func presentPendingSpaceFreeReview() {
        guard let request = pendingSpaceFreeRequest else { return }
        pendingSpaceFreeRequest = nil
        appState.migrationPlanRequest = request
    }

    /// 空状态：大图标 + 主副文案 + 硬盘状态提示
    private var emptyState: some View {
        VStack(spacing: 4) {
            EmptyStateView(
                symbol: "externaldrive.badge.plus",
                accentSymbols: ["arrow.right", "sparkles"],
                // Task 5：插画氛围光改用唯一强调色的低饱和紫对，去掉蓝→青竞争性渐变
                gradient: [MockTheme.accent, MockTheme.accent.opacity(0.6)],
                title: l10n("把大应用搬到外置硬盘"),
                subtitle: l10n("去「应用」页面挑选，点击「迁移」释放内置盘空间"),
                reduceMotion: reduceMotion,
                imageName: "empty-migrate"
            )
            .padding(.bottom, -20)

            if appState.externalDrive == nil {
                StatusPill(VolumeOfflineBanner.message(for: nil),
                           systemImage: VolumeOfflineBanner.systemImage(for: nil),
                           color: .orange)
            } else {
                StatusPill(l10n("外置硬盘已连接，可以开始迁移"),
                           systemImage: "checkmark.circle.fill",
                           color: .green)
            }
        }
        .frame(maxWidth: .infinity)
    }
    
    // 任务标题由 MigrationExecutionView 内部按 task.operation 生成。

    /// 一键迁移全部（Task 4）：跑完既有的 App Store 顾问决策后不再直接执行，
    /// 改为构造评审请求——用户在全局计划 Sheet 看到完整计划并点「确认并开始」，
    /// 摘要才会进入 executeReviewedPlan 的安全执行链。
    private func migrateAll() {
        guard appState.externalDrive != nil else { return }
        let movableApps = appState.apps.filter { $0.status == .normal }

        // App Store 应用迁完会被更新顶掉，批量前一次问清是否跳过（只问一次，不打扰）
        guard let targets = MigrationAdvisor.resolveBatch(movableApps) else { return }
        let skipped = movableApps.count - targets.count
        guard !targets.isEmpty else {
            batchSummary = l10n("已跳过全部 %lld 个 App Store 应用，没有需要迁移的应用", skipped)
            return
        }

        appState.migrationPlanRequest = MigrationPlanRequest(apps: targets)
    }

    // MARK: - 计划执行（Task 4）

    /// 评审通过的计划的唯一消费者：取走摘要并置 nil，交给执行链恰好一次。
    private func consumeApprovedPlan() {
        guard let summary = appState.approvedMigrationPlan else { return }
        appState.approvedMigrationPlan = nil
        executeReviewedPlan(summary)
    }

    /// 评审通过的执行链：沿用旧批量迁移的同一套串行安全链（逐应用重跑护栏 +
    /// journal 埋点 + 协作式取消），入口多了「按当刻状态复查计划」这一道——
    /// 批准与执行之间盘可能被拔、应用可能被升级顶掉、列表可能重新扫描
    /// （重扫会重建 AppItem，id 全换），任一条目在当刻 apps 里对不上号或
    /// 状态已非 .normal，整批拦下、绝不触碰文件系统；
    /// AppMigrator 自身的执行时校验原样保留，兜住批准之后的盘变化。
    private func executeReviewedPlan(_ summary: MigrationPlanSummary) {
        guard !appState.isMigrationActive, !summary.items.isEmpty else { return }
        appState.beginReviewedPlanBatch(items: summary.items)

        // 复查不碰文件系统：只对照内存里的当刻列表
        var freshApps: [(MigrationPlanItem, AppItem)] = []
        for item in summary.items {
            guard let app = appState.apps.first(where: { $0.id == item.id }),
                  app.status == .normal else {
                let outcome = MigrationOutcome(
                    kind: .failure,
                    title: l10n("计划已过期，未开始迁移"),
                    detail: l10n("「%@」在计划批准后已不可迁移", item.name)
                        + l10n("（可能已被迁移、正在运行或列表已重新扫描），")
                        + l10n("本批迁移未开始，未改动任何文件。请重新发起迁移。"),
                    spaceSaved: 0)
                appState.recordMigrationOutcome(outcome, taskID: nil)
                appState.recordBatchOutcome(outcome, itemID: item.id)
                appState.markPendingBatchItemsNotStarted()
                appState.finishReviewedPlanBatch()
                batchSummary = l10n("计划已过期，未开始迁移；本批其余条目未开始")
                return
            }
            freshApps.append((item, app))
        }

        Task { @MainActor in
            var interruption: (name: String, outcome: MigrationOutcome)?
            var identityCheckedApps: [(MigrationPlanItem, AppItem)] = []

            // UUID 直接从审阅时的挂载路径重新读取，不用缓存的挂载点列表推断身份。
            // 整批先过一遍，避免后续目标已换盘时前面的项目先开始执行。
            for (item, app) in freshApps {
                let mountedUUID = await OffPool.run {
                    MigrationManifest.volumeUUID(atPath: item.destinationPath)
                }
                guard VolumeIdentity.matches(
                    expected: item.destinationVolumeUUID, current: mountedUUID) else {
                    let outcome = MigrationPlanPresentation.destinationIdentityFailure(for: item)
                    recordBlockedReviewedItem(outcome, item: item)
                    appState.markPendingBatchItemsNotStarted()
                    appState.finishReviewedPlanBatch()
                    return
                }
                identityCheckedApps.append((item, app))
            }

            var okCount = 0, failCount = 0
            defer { appState.finishReviewedPlanBatch() }
            let total = identityCheckedApps.count
            for (index, entry) in identityCheckedApps.enumerated() {
                let item = entry.0
                let app = entry.1

                // Re-read immediately before dispatch. AppMigrator repeats the UUID check
                // inside its live target validation to close the mount-path reuse race.
                let mountedUUID = await OffPool.run {
                    MigrationManifest.volumeUUID(atPath: item.destinationPath)
                }
                guard VolumeIdentity.matches(
                    expected: item.destinationVolumeUUID, current: mountedUUID) else {
                    let outcome = MigrationPlanPresentation.destinationIdentityFailure(for: item)
                    // 关联到当前任务，避免收尾清空 migrationTask 时被 fallback 覆盖。
                    appState.recordMigrationOutcome(
                        outcome, taskID: appState.migrationTask?.id)
                    appState.recordBatchOutcome(outcome, itemID: item.id)
                    interruption = (item.name, outcome)
                    break
                }

                let task = MigrationTask(app: app, operation: .migrate)
                let taskID = task.id
                appState.migrationTask = task

                let appState = self.appState  // 值类型捕获
                let result = await appState.migrator.migrate(
                    app: app, to: item.destinationPath, createLink: item.createsLink,
                    expectedTargetVolumeUUID: item.destinationVolumeUUID,
                    cancellationToken: task.cancellationToken,
                    phaseProgress: { update in
                        Task { @MainActor in
                            appState.reportMigrationProgress(.init(
                                phase: update.phase,
                                progress: (Double(index) + update.progress) / Double(total),
                                message: update.message), taskID: taskID)
                        }
                    },
                    progress: { _, _ in }
                )

                let outcome = MigrationPlanPresentation.outcome(result: result, appName: app.name)
                appState.recordMigrationOutcome(outcome, taskID: task.id)
                appState.recordBatchOutcome(outcome, itemID: item.id)
                if result.cancelled {
                    if var current = appState.migrationTask {
                        current.status = outcome.kind == .cancelled
                            ? .cancelled : .failed(result.error ?? l10n("需要检查迁移状态"))
                        appState.migrationTask = current
                    }
                    interruption = (app.name, outcome)
                    break
                }

                if result.success {
                    okCount += 1
                    if var t = appState.migrationTask {
                        t.status = .completed
                        appState.migrationTask = t
                    }
                    appState.notificationManager.notifyMigrationComplete(
                        appName: app.name, spaceSaved: result.spaceSaved)
                } else {
                    // 普通失败：记录后继续剩余条目（与既有批量行为一致）
                    failCount += 1
                    if var t = appState.migrationTask {
                        t.status = .failed(result.error ?? l10n("未知错误"))
                        appState.migrationTask = t
                    }
                    appState.notificationManager.notifyMigrationFailed(
                        appName: app.name, error: result.error ?? l10n("未知错误"))
                }
            }

            if let interruption {
                appState.markPendingBatchItemsNotStarted()
                let state: String
                if interruption.outcome.kind == .cancelled {
                    state = l10n("已安全取消")
                } else if interruption.outcome.title.contains(l10n("目标盘身份")) {
                    state = l10n("目标盘身份变化，已阻止")
                } else {
                    state = l10n("需要检查恢复")
                }
                batchSummary = l10n("「%@」%@，本批剩余条目未开始", interruption.name, state)
            } else {
                batchSummary = failCount == 0
                    ? l10n("批量迁移完成：%lld 个全部成功", okCount)
                    : l10n("批量迁移结束：%lld 成功 / %lld 失败", okCount, failCount)
            }
            appState.migrationTask = nil
            await appState.scanApps()
        }
    }

    private func recordBlockedReviewedItem(_ outcome: MigrationOutcome, item: MigrationPlanItem) {
        appState.recordMigrationOutcome(outcome, taskID: nil)
        appState.recordBatchOutcome(outcome, itemID: item.id)
        batchSummary = l10n("目标盘身份已变化或不可用，计划未开始")
    }
    
    private func restoreAll() {
        guard let drive = appState.externalDrive else { return }
        let migratedApps = appState.apps.filter { $0.status == .migrated }

        Task { @MainActor in
            for app in migratedApps {
                let task = MigrationTask(app: app, operation: .restore)
                let taskID = task.id
                appState.migrationTask = task

                let appState = self.appState  // 值类型捕获
                let result = await appState.migrator.restore(
                    app: app, from: drive.mountPoint,
                    phaseProgress: { update in
                        Task { @MainActor in
                            appState.reportMigrationProgress(update, taskID: taskID)
                        }
                    },
                    progress: { @Sendable pct, desc in
                    Task { @MainActor in
                        // 节流上报：直接写 migrationTask 会让 200+ 列表行每秒重算 body
                        appState.reportMigrationProgress(pct, desc, taskID: taskID)
                    }
                })

                if var current = appState.migrationTask {
                    current.status = result.success
                        ? .completed : .failed(result.error ?? l10n("未知错误"))
                    appState.migrationTask = current
                }
                if result.success {
                    appState.notificationManager.notifyMigrationComplete(
                        appName: app.name, spaceSaved: result.spaceSaved)
                } else {
                    appState.notificationManager.notifyMigrationFailed(
                        appName: app.name, error: result.error ?? l10n("未知错误"))
                }
            }

            appState.migrationTask = nil
            await appState.scanApps()
        }
    }

    // MARK: - 盘要退休向导（v2.13.0）

    /// 换盘/卖盘/盘出问题前的场景化打包：链接应用、外置原住民、数据目录（含自选）
    /// 全部迁回内置盘，逐项执行互不打断；全部成功后可选清掉盘上的随手迁目录。
    private func retireWizard() {
        guard let drive = appState.externalDrive, !appState.isMigrationActive else { return }
        guard let builtinFree = appState.builtinDrive?.freeSize else { return }
        let migratedApps = appState.apps.filter { $0.status == .migrated }
        let nativeApps = appState.apps.filter { $0.status == .externalOnly }

        Task { @MainActor in
            // 数据条目要扫一遍才知道有哪些（scanDataLocations 内部已走 OffPool）
            let catalogData = await dataMigrator.scanDataLocations()
                .filter { $0.managedByUs && $0.isSymlink }
            let customData = await dataMigrator.scanCustomItems()
            let dataItems = catalogData + customData

            let totalCount = migratedApps.count + nativeApps.count + dataItems.count
            guard totalCount > 0 else {
                let alert = NSAlert()
                alert.messageText = l10n("这块盘上没有随手迁管理的内容")
                alert.informativeText = l10n("没有链接应用、外置盘原住民或已迁移的数据目录需要迁回。")
                alert.runModal()
                return
            }

            let totalBytes = migratedApps.reduce(Int64(0)) { $0 + $1.size }
                + nativeApps.reduce(Int64(0)) { $0 + $1.size }
                + dataItems.reduce(Int64(0)) { $0 + $1.sizeBytes }
            let totalText = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)

            // 内置盘放不下就不开始：逐项迁移各自的预检也都在，这里先给总量判断
            guard builtinFree > totalBytes else {
                let alert = NSAlert()
                alert.messageText = l10n("内置盘空间不够")
                alert.informativeText = l10n("全部迁回约需 %@，内置盘可用仅 %@。请先清理内置盘或改用更大的盘。", totalText, ByteCountFormatter.string(fromByteCount: builtinFree, countStyle: .file))
                alert.runModal()
                return
            }

            let confirm = NSAlert()
            confirm.messageText = l10n("把「%@」上的内容全部迁回内置盘？", drive.name)
            confirm.informativeText = l10n("\n            将逐项迁回（共 %lld 项，约 %@）：\n            · 链接迁移应用 %lld 个\n            · 外置盘原住民应用 %lld 个\n            · 数据目录（含自选）%lld 个\n\n            正在运行的应用会被跳过并在最后汇报。全部成功后可选择清掉盘上的随手迁目录。\n            ", totalCount, totalText, migratedApps.count, nativeApps.count, dataItems.count)
            confirm.addButton(withTitle: l10n("开始迁回"))
            confirm.addButton(withTitle: l10n("取消"))
            confirm.alertStyle = .warning
            guard confirm.runModal() == .alertFirstButtonReturn else { return }

            var failures: [(name: String, reason: String)] = []
            var done = 0

            // 任务占位：让顶部进度区显示"（i/N）正在处理谁"
            let taskApp = AppItem(name: l10n("盘要退休"), bundleName: "retire.task",
                                  path: drive.mountPoint, version: nil,
                                  size: totalBytes, isSymlink: false,
                                  symlinkTarget: nil, icon: nil)
            appState.migrationTask = MigrationTask(app: taskApp, operation: .restore)
            let taskID = appState.migrationTask?.id

            // 显式 @MainActor 闭包：嵌套 async 函数不继承隔离，读 migrationTask 会报错
            let runRestore: @MainActor (
                _ name: String,
                _ op: @escaping @Sendable () async -> (success: Bool, error: String?)
            ) async -> Void = { name, op in
                done += 1
                if let t = appState.migrationTask {
                    var task = t
                    task.currentFile = "（\(done)/\(totalCount)）\(name)"
                    appState.migrationTask = task
                }
                let r = await op()
                if !r.success { failures.append((name, r.error ?? l10n("未知错误"))) }
            }

            for app in migratedApps {
                await runRestore(app.name) { [weak appState] in
                    guard let appState else { return (false, l10n("状态丢失")) }
                    let r = await appState.migrator.restore(
                        app: app, from: drive.mountPoint,
                        phaseProgress: { update in
                            Task { @MainActor in
                                appState.reportMigrationProgress(update, taskID: taskID)
                            }
                        },
                        progress: { pct, file in
                            Task { @MainActor in
                                appState.reportMigrationProgress(pct, file, taskID: taskID)
                            }
                        })
                    return (r.success, r.error)
                }
            }
            for app in nativeApps {
                await runRestore(app.name) { [weak appState] in
                    guard let appState else { return (false, l10n("状态丢失")) }
                    let r = await appState.migrator.moveBackToInternal(
                        app: app, drivePath: drive.mountPoint,
                        phaseProgress: { update in
                            Task { @MainActor in
                                appState.reportMigrationProgress(update, taskID: taskID)
                            }
                        },
                        progress: { pct, file in
                            Task { @MainActor in
                                appState.reportMigrationProgress(pct, file, taskID: taskID)
                            }
                        })
                    return (r.success, r.error)
                }
            }
            for item in dataItems {
                await runRestore(item.title) { [weak appState] in
                    guard let appState else { return (false, l10n("状态丢失")) }
                    let r = await appState.dataMigrator.restoreData(
                        item: item, drivePath: drive.mountPoint) { pct, file in
                            Task { @MainActor in
                                appState.reportMigrationProgress(pct, file, taskID: taskID)
                            }
                        }
                    return (r.success, r.error)
                }
            }

            appState.migrationTask = nil
            await appState.scanApps()

            if failures.isEmpty {
                AuditLog.append("盘退休：\(totalCount) 项全部迁回「\(drive.name)」")
                let clean = NSAlert()
                clean.messageText = l10n("全部迁回完成（%lld 项）", totalCount)
                clean.informativeText = l10n("要把盘上的随手迁目录也清掉吗？（迁移备份与外置数据正本，共两类目录；确认盘上没有你还需要的其他文件后再清）")
                clean.addButton(withTitle: l10n("清掉随手迁目录"))
                clean.addButton(withTitle: l10n("保留"))
                clean.alertStyle = .warning
                if clean.runModal() == .alertFirstButtonReturn {
                    let checker = HealthChecker()
                    // 忽略返回值会造成"审计日志说清掉了、实际还在盘上"的假成功
                    // 跨盘备份：备份可能在指定盘上，各根目录都清
                    var notTrashed: [String] = []
                    var backupDirs = BackupLocations.backupRoots(for: drive.mountPoint)
                    backupDirs.append(DataMigrator.dataRoot(on: drive.mountPoint))
                    for dir in backupDirs {
                        guard FileManager.default.fileExists(atPath: dir) else { continue }
                        if !(await checker.recycleToTrash(dir)) { notTrashed.append(dir) }
                    }
                    AuditLog.append(notTrashed.isEmpty
                        ? l10n("盘退休：随手迁目录已入废纸篓")
                        : l10n("盘退休：部分目录未能入废纸篓（%@）", notTrashed.joined(separator: "、")))
                }
            } else {
                let list = failures.prefix(8)
                    .map { "· \($0.name)：\($0.reason)" }
                    .joined(separator: "\n")
                let alert = NSAlert()
                alert.messageText = l10n("迁回完成，但有 %lld 项未成功", failures.count)
                alert.informativeText = l10n("%@\n\n多半是应用正在运行——退出后再跑一次「盘要退休」即可补齐。", list)
                alert.runModal()
            }
        }
    }
}
