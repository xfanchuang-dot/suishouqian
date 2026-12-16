import SwiftUI

/// 任务中心（v3.6，对标 AppPorts）：当前任务（进行中/收尾结果，复用迁移页同一份
/// MigrationExecutionView，不另造第二套进度 UI）+ 最近操作时间线（OperationJournal）。
/// 只陈列：撤销入口仍在总览页的时间线（那里有可行性重算），这里不做第二扇门。
struct TaskCenterView: View {
    @EnvironmentObject var appState: AppState
    @State private var entries: [JournalEntry] = []
    @State private var isLoading = true
    @State private var showHistory = false

    private var hasCurrentTask: Bool {
        appState.migrationTask != nil || appState.migrationOutcome != nil
            || !appState.migrationBatchResults.isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            PageToolbar {
                Text(l10n("任务中心"))
                    .font(.system(size: 13, weight: .semibold))
            } trailing: {
                Button(l10n("全部历史")) { showHistory = true }
                    .controlSize(.small)
                    .help(Text(l10n("打开完整的迁移历史")))
                ToolbarIconButton(help: l10n("刷新")) { loadEntries() }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if hasCurrentTask {
                        sectionCard(title: l10n("当前任务")) {
                            MigrationExecutionView(
                                task: appState.migrationTask,
                                outcome: appState.migrationOutcome,
                                outcomeTaskID: appState.migrationOutcomeTaskID,
                                batchResults: appState.migrationBatchResults,
                                onOpenApps: { appState.activePanel = .apps },
                                onShowHistory: { showHistory = true })
                        }
                    }

                    if !entries.isEmpty {
                        recentSection
                    } else if !hasCurrentTask && !isLoading {
                        emptyState
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 16)
            }
        }
        .onAppear { loadEntries() }
        // 任务换新/收尾后时间线跟上。journal 条目在管道末尾才异步落盘，
        // 稍等一下再读，避免读到上一轮的旧列表
        .onChange(of: appState.migrationTask?.id) { _, _ in
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 400_000_000)
                loadEntries()
            }
        }
        .sheet(isPresented: $showHistory) {
            MigrationHistoryView()
                .environmentObject(appState)
        }
    }

    // MARK: - 分区

    private func sectionCard<Content: View>(title: String,
                                            @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .surfaceCard(padding: 14)
        }
    }

    /// 最近操作：按天分组，一整天一张卡，行间发丝分隔
    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(groupedByDay.enumerated()), id: \.offset) { index, group in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(index == 0 ? l10n("最近操作") : dayFormatted(group.day))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if index == 0, groupedByDay.count > 1 {
                            Text(dayFormatted(group.day))
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.horizontal, 4)
                    VStack(spacing: 0) {
                        ForEach(Array(group.entries.enumerated()), id: \.element.id) { rowIndex, entry in
                            JournalRowView(entry: entry)
                            if rowIndex < group.entries.count - 1 {
                                HairlineDivider(leading: 14)
                            }
                        }
                    }
                    .surfaceCard(padding: 0)
                }
            }
        }
        .entrance(delay: 0.02)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "list.bullet")
                .font(.system(size: 36))
                .foregroundStyle(.secondary.opacity(0.35))
            Text(l10n("暂无迁移任务"))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            Text(l10n("在「应用」页选一个应用迁移或迁回，进度和结果会显示在这里"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
        .surfaceCard()
    }

    // MARK: - 数据

    private struct DayGroup {
        let day: Date
        let entries: [JournalEntry]
    }

    private var groupedByDay: [DayGroup] {
        let cal = Calendar.current
        let grouped = Dictionary(grouping: entries) { cal.startOfDay(for: $0.at) }
        return grouped.map { DayGroup(day: $0.key, entries: $0.value) }
            .sorted { $0.day > $1.day }
    }

    private func dayFormatted(_ day: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return l10n("今天") }
        if cal.isDateInYesterday(day) { return l10n("昨天") }
        let fmt = DateFormatter()
        fmt.dateFormat = "M月d日 EEEE"
        fmt.locale = Locale(identifier: "zh_CN")
        return fmt.string(from: day)
    }

    private func loadEntries() {
        isLoading = true
        Task { @MainActor in
            // 日志读取是文件 IO：走 OffPool（项目铁律，勿占协作线程池）
            let result = await OffPool.run {
                OperationJournal.shared.recent(limit: 40)
            }
            entries = result
            isLoading = false
        }
    }
}

// MARK: - 时间线行的展示映射（迁移历史 Sheet 与任务中心共用，文案/配色只有这一处）

enum JournalPresentation {
    static func icon(_ op: JournalOperation) -> String {
        switch op {
        case .migrate: return "arrow.up.right"
        case .restore: return "arrow.down.left"
        case .moveBack: return "arrow.down.to.line"
        case .uninstall: return "trash"
        case .remigrate: return "arrow.clockwise"
        case .relocate: return "arrow.left.arrow.right"
        case .undo: return "arrow.uturn.backward"
        case .backupRestore: return "clock.arrow.circlepath"
        }
    }

    static func color(_ op: JournalOperation) -> Color {
        switch op {
        case .migrate: return .blue
        case .restore: return .green
        case .moveBack: return .teal
        case .uninstall: return .red
        case .remigrate: return .orange
        case .relocate: return .purple
        case .undo: return .gray
        case .backupRestore: return .indigo
        }
    }

    static func title(_ op: JournalOperation) -> String {
        switch op {
        case .migrate: return l10n("迁移到外置盘")
        case .restore: return l10n("回迁到内置盘")
        case .moveBack: return l10n("搬回内置盘")
        case .uninstall: return l10n("卸载")
        case .remigrate: return l10n("重新迁移")
        case .relocate: return l10n("盘间迁移")
        case .undo: return l10n("撤销操作")
        case .backupRestore: return l10n("恢复备份版本")
        }
    }

    /// 失败原因：journal 的 result 是 "ok" 或 "failed: 原因"，这里剥掉前缀给人看
    static func failureReason(_ entry: JournalEntry) -> String? {
        guard !entry.isOK else { return nil }
        for prefix in ["failed: ", "failed：", "failed:"] where entry.result.hasPrefix(prefix) {
            return String(entry.result.dropFirst(prefix.count))
        }
        return entry.result
    }
}

/// 一条操作记录：彩色图标块 + 应用名/动作/时间 + 结果胶囊；失败行带原因（悬停看全文）
struct JournalRowView: View {
    let entry: JournalEntry

    var body: some View {
        let tint = JournalPresentation.color(entry.op)
        HStack(spacing: 12) {
            Image(systemName: JournalPresentation.icon(entry.op))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 30, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: Surface.Corner.control, style: .continuous)
                        .fill(tint.opacity(0.12))
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: entry.appName)
                    .font(Surface.Typography.rowTitle)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(JournalPresentation.title(entry.op))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Text(verbatim: Self.timeFormatter.string(from: entry.at))
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                    if let reason = JournalPresentation.failureReason(entry) {
                        Text(verbatim: reason)
                            .font(.system(size: 12))
                            .foregroundStyle(.red.opacity(0.85))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }
            Spacer(minLength: 8)

            statusChip
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .help(Text(JournalPresentation.failureReason(entry) ?? JournalPresentation.title(entry.op)))
        .accessibilityElement(children: .combine)
    }

    private static let timeFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm"
        return fmt
    }()

    @ViewBuilder
    private var statusChip: some View {
        if entry.isUndone {
            StatusChip(l10n("已撤销"), color: .secondary)
        } else if !entry.isOK {
            StatusChip(l10n("失败"), systemImage: "exclamationmark.triangle", color: .red)
        } else {
            StatusChip(l10n("成功"), systemImage: "checkmark", color: MockTheme.healthGreen)
        }
    }
}
