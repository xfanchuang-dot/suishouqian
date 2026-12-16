import SwiftUI
import Combine

/// 跨视图 UI 事件（菜单命令 → 列表搜索框聚焦等）
extension Notification.Name {
    static let focusAppSearch = Notification.Name("com.suishouqian.focusAppSearch")
}

/// 右侧面板（v2.14.0 起用枚举，替代散布各处的 0/1/2/3 魔法数字）
enum Panel: Int {
    case overview = 0
    case migrate = 1
    case health = 2
    case data = 3
    /// v3.1 侧边栏改版新增：应用列表从左栏升格为独立页面（raw 值沿用旧序号不迁移）
    case apps = 4
    case settings = 5
    /// v3.6 任务中心（对标 AppPorts）：进行中的任务 + 最近操作时间线
    case tasks = 6
}

/// 应用委托：迁移进行中拦截退出，杜绝半完成状态的最后一个人为入口
final class AppDelegate: NSObject, NSApplicationDelegate {
    // 仅主线程读写（applicationShouldTerminate 与 AppState.init 均在主线程）
    nonisolated(unsafe) static weak var appState: AppState?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let state = Self.appState, state.isMigrationActive else {
            return .terminateNow
        }

        let alert = NSAlert()
        alert.messageText = l10n("迁移正在进行中")
        alert.informativeText = l10n("\n        「%@」正在%@，\n        现在强制退出可能留下半完成状态（原件和备份都在，可通过体检页恢复）。\n        建议等待完成，通常只需几十秒。\n        ", state.migrationTask?.app.name ?? "", state.migrationTask?.operation == .migrate ? l10n("迁移") : l10n("回迁"))
        alert.addButton(withTitle: l10n("等待完成（推荐）"))
        alert.addButton(withTitle: l10n("强制退出"))
        alert.alertStyle = .warning

        return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }

    // MARK: Dock 菜单（右键 Dock 图标直达常用操作）

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu(title: l10n("随手迁"))
        let defs: [(title: String, tag: Int)] = [
            (l10n("立即扫描"), 0), (l10n("总览面板"), 1), (l10n("应用面板"), 5), (l10n("迁移面板"), 2),
            (l10n("体检面板"), 3), (l10n("数据面板"), 4), (l10n("设置面板"), 6), (l10n("任务面板"), 7),
        ]
        for (title, tag) in defs {
            let item = NSMenuItem(title: title,
                                  action: #selector(dockAction(_:)),
                                  keyEquivalent: "")
            item.tag = tag
            item.target = self
            menu.addItem(item)
        }
        return menu
    }

    @MainActor @objc private func dockAction(_ sender: NSMenuItem) {
        guard let state = Self.appState else { return }
        switch sender.tag {
        case 0:
            Task { await state.scanApps() }
        case 1: state.activePanel = .overview
        case 2: state.activePanel = .migrate
        case 3: state.activePanel = .health
        case 4: state.activePanel = .data
        case 5: state.activePanel = .apps
        case 6: state.activePanel = .settings
        case 7: state.activePanel = .tasks
        default: break
        }
    }
}

@main
struct SuishouqianApp: App {
    @StateObject private var appState = AppState()
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let updateManager = UpdateManager()
    /// 菜单栏常驻（v3.1 实验开关，默认关）
    @AppStorage("menuBarExtraEnabled") private var menuBarExtraEnabled = false
    /// 外观（v3.6）：system / light / dark，侧栏右下角按钮循环切换
    @AppStorage("appAppearance") private var appearance = "system"

    private var colorScheme: ColorScheme? {
        switch appearance {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }
    
    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(appState)
                // v3.6 应用页双栏：两栏各至少 ~320pt 才放得下「图标+名称+胶囊+大小」
                .frame(minWidth: 940, minHeight: 580)
        }
        // 整个标题条去掉（用户反馈：顶部「随手迁」文字所在一块全去）——
        // 交通灯直接悬浮在侧边栏上，窗口拖拽走顶部边缘
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu(l10n("操作")) {
                Button(l10n("重新扫描应用")) {
                    Task { @MainActor in await appState.scanApps() }
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(appState.isScanning)

                Button(l10n("搜索应用")) {
                    // 侧边栏改版后应用列表是独立页面：先切过去再聚焦，
                    // async 让视图挂载完成后再发通知，否则通知会发空
                    appState.activePanel = .apps
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(name: .focusAppSearch, object: nil)
                    }
                }
                .keyboardShortcut("f", modifiers: .command)

                Divider()

                Button(l10n("总览面板")) { appState.activePanel = .overview }
                    .keyboardShortcut("0", modifiers: .command)
                Button(l10n("迁移面板")) { appState.activePanel = .migrate }
                    .keyboardShortcut("1", modifiers: .command)
                Button(l10n("体检面板")) { appState.activePanel = .health }
                    .keyboardShortcut("2", modifiers: .command)
                Button(l10n("数据面板")) { appState.activePanel = .data }
                    .keyboardShortcut("3", modifiers: .command)
                Button(l10n("应用面板")) { appState.activePanel = .apps }
                    .keyboardShortcut("4", modifiers: .command)
                Button(l10n("设置面板")) { appState.activePanel = .settings }
                    .keyboardShortcut("5", modifiers: .command)
                Button(l10n("任务面板")) { appState.activePanel = .tasks }
                    .keyboardShortcut("6", modifiers: .command)
            }
            CommandGroup(replacing: .help) {
                Button(l10n("关于随手迁")) {
                    NSApplication.shared.orderFrontStandardAboutPanel()
                }
                Button(l10n("检查更新...")) {
                    updateManager.checkForUpdates()
                }
            }
        }
        Settings {
            SettingsView()
                .environmentObject(appState)
                .preferredColorScheme(colorScheme)
        }

        // v3.1 菜单栏常驻：实验开关，默认关闭；只读展示 + 打开/退出
        MenuBarExtra(l10n("随手迁"), systemImage: "externaldrive.fill", isInserted: $menuBarExtraEnabled) {
            MenuBarView()
                .environmentObject(appState)
        }
    }
}

@MainActor
class AppState: ObservableObject {
    @Published var apps: [AppItem] = []
    @Published var externalDrive: DriveInfo?
    @Published var isScanning = false
    @Published var migrationTask: MigrationTask? {
        didSet { migrationTaskDidChange(from: oldValue, to: migrationTask) }
    }
    @Published private(set) var migrationOutcome: MigrationOutcome?
    @Published private(set) var migrationOutcomeTaskID: UUID?
    @Published private(set) var migrationBatchResults: [MigrationBatchItemResult] = []
    private(set) var isExecutingReviewedPlan = false

    /// 迁移计划评审请求（Task 4）：普通应用迁移入口的唯一路由。
    /// 各入口只构造请求（迁移面板一键 / 应用列表多选 / 应用行「迁移」），
    /// 用户在全局评审 Sheet 看到计划并点「确认并开始」后，请求才被消费。
    @Published var migrationPlanRequest: MigrationPlanRequest?
    /// 评审通过的迁移计划。MigrationPanel 是唯一消费者：
    /// 取走即置 nil（consumeApprovedPlan），保证一份计划恰好执行一次。
    @Published var approvedMigrationPlan: MigrationPlanSummary?

    /// 全局 Pro 升级 Sheet（锁定卡/各页面入口共用一扇门）
    @Published var showProUpgrade = false

    // MARK: - 更新助手
    /// 未完成的更新会话（持久化在 UserDefaults `updateSessions.v1`）
    @Published var updateSessions: [UpdateSession] = []
    /// 当前正在向导中展示的会话（驱动 UpdateWizardView sheet）
    @Published var activeUpdateSession: UpdateSession?
    /// 启动检查只跑一次（scanApps 会被多次调用）
    private var didCheckPendingSessions = false
    /// 当前会话对应的更新方式（驱动向导第二步的指引文案）
    @Published var activeUpdateMechanism: UpdateMechanism = .unknown

    /// 进度节流上报：ditto 复制回调每秒触发几十次，直接写 @Published 会让
    /// 200+ 列表行跟着重算 body。0.5% + 250ms 双节流后，进度条依然平滑
    /// （200 步），全量重算从每秒几十次降到最多 4 次。
    /// 调用约定：所有调用点都在 Task { @MainActor in } 里（已逐一核对）。
    private var progressThrottle = ProgressThrottle()
    func reportMigrationProgress(_ pct: Double, _ file: String, taskID: UUID? = nil) {
        guard let task = migrationTask, taskID == nil || task.id == taskID else { return }
        // Legacy callbacks do not reveal whether they are copying, verifying,
        // or switching. Keep their UI truthful with a generic transfer state.
        let phase = task.phase.advancing(to: .transferring)
        updateMigrationProgress(pct, file, phase: phase, taskID: taskID)
    }

    func reportMigrationProgress(
        _ update: AppMigrator.MigrationProgressUpdate,
        taskID: UUID? = nil
    ) {
        updateMigrationProgress(
            update.progress, update.message, phase: update.phase, taskID: taskID)
    }

    private func updateMigrationProgress(
        _ pct: Double,
        _ file: String,
        phase proposedPhase: MigrationPhase,
        taskID: UUID?
    ) {
        guard let task = migrationTask, taskID == nil || task.id == taskID else { return }
        let phase = task.phase.advancing(to: proposedPhase)
        let phaseChanged = phase != task.phase
        let fresh = progressThrottle.filtered(
            pct: pct, file: file,
            currentProgress: task.progress, currentFile: task.currentFile,
            now: Date())
        var updated = task
        updated.phase = phase
        if let fresh {
            updated.progress = fresh.progress
            updated.currentFile = fresh.file
        } else if phaseChanged {
            // A stage transition is more meaningful than the 250ms progress
            // throttle, so update its truthful label immediately.
            updated.currentFile = file
        } else {
            return
        }
        migrationTask = updated
    }

    func recordMigrationOutcome(_ result: AppMigrator.MigrationResult, appName: String) {
        recordMigrationOutcome(
            MigrationPlanPresentation.outcome(result: result, appName: appName),
            taskID: migrationTask?.id)
    }

    func recordMigrationOutcome(_ outcome: MigrationOutcome, taskID: UUID?) {
        migrationOutcome = outcome
        migrationOutcomeTaskID = taskID
        noteOutcomeForAttention(outcome)
    }

    /// 失败/取消/待恢复的收尾结果要让侧栏任务入口亮「!」，成功不用
    private func noteOutcomeForAttention(_ outcome: MigrationOutcome) {
        if outcome.kind != .success { taskNeedsAttention = true }
    }

    // MARK: - 更换迁移目标盘（侧栏「目标存储 › 更换位置」）

    /// 用户显式指定目标盘。VolumeStore 记显式主盘键；DiskMonitor 选盘只认它自己的键，
    /// 所以同步写过去——两边指向同一块盘，才不会出现「多盘横条选 A、实际迁往 B」。
    /// 之后走一次 DiskMonitor.refresh(notifyChanges:)：挂载点变了会触发插盘同款链路
    /// （通知/自愈/重扫），无需在这里重复。
    func switchTargetVolume(to volume: ManagedVolume) {
        guard volume.isOnline else { return }
        guard volume.info.mountPoint != externalDrive?.mountPoint else { return }
        volumeStore.setPrimary(uuid: volume.id)
        UserDefaults.standard.set(volume.id, forKey: "selectedExternalVolumeUUID")
        let monitor = diskMonitor
        Task { @MainActor in
            await OffPool.run {
                _ = VolumeClassifier.refreshTimeMachineCache()
                monitor.refresh(notifyChanges: true)
            }
            self.refreshDrives()
            await self.volumeStore.refresh()
            await self.scanApps()
        }
    }

    func beginReviewedPlanBatch(items: [MigrationPlanItem]) {
        migrationBatchResults = MigrationPlanPresentation.batchResults(for: items)
        isExecutingReviewedPlan = true
    }

    func finishReviewedPlanBatch() {
        isExecutingReviewedPlan = false
    }

    func recordBatchOutcome(_ outcome: MigrationOutcome, itemID: UUID) {
        migrationBatchResults = MigrationPlanPresentation.recordBatchOutcome(
            outcome, itemID: itemID, in: migrationBatchResults)
    }

    func markPendingBatchItemsNotStarted() {
        migrationBatchResults = MigrationPlanPresentation.markPendingBatchItemsNotStarted(
            in: migrationBatchResults)
    }

    private func migrationTaskDidChange(from oldTask: MigrationTask?, to newTask: MigrationTask?) {
        if oldTask?.id != newTask?.id {
            if let newTask {
                migrationOutcome = nil
                migrationOutcomeTaskID = nil
                if !isExecutingReviewedPlan {
                    migrationBatchResults = []
                }
                if newTask.status.isTerminal {
                    migrationOutcome = MigrationPlanPresentation.fallbackOutcome(for: newTask)
                    migrationOutcomeTaskID = newTask.id
                }
            } else if let oldTask,
                      migrationOutcome == nil || migrationOutcomeTaskID != oldTask.id {
                migrationOutcome = MigrationPlanPresentation.fallbackOutcome(for: oldTask)
                migrationOutcomeTaskID = oldTask.id
            }
        } else if let newTask, newTask.status.isTerminal,
                  migrationOutcome == nil || migrationOutcomeTaskID != newTask.id {
            migrationOutcome = MigrationPlanPresentation.fallbackOutcome(for: newTask)
            migrationOutcomeTaskID = newTask.id
        }
        if let migrationOutcome {
            noteOutcomeForAttention(migrationOutcome)
        }
    }
    @Published var builtinDrive: DriveInfo?
    /// 侧边栏页面（⌘0~⌘6 可切，ContentView 绑定）。进任务中心即视为看过收尾结果
    @Published var activePanel: Panel = .overview {
        didSet { if activePanel == .tasks { taskNeedsAttention = false } }
    }
    /// 最近一次任务以失败/取消/待恢复收尾，且用户还没进任务中心看过（侧栏「!」）
    @Published private(set) var taskNeedsAttention = false
    /// 拔盘保护最近一次拦下弹出的时刻：自家弹出按钮失败时要据此判断是否已被守卫说明过原因
    private var lastEjectVetoAt: Date?
    var wasEjectVetoedRecently: Bool {
        guard let lastEjectVetoAt else { return false }
        return Date().timeIntervalSince(lastEjectVetoAt) < 5
    }

    let scanner = AppScanner()
    let migrator = AppMigrator()
    let diskMonitor = DiskMonitor()
    let notificationManager = NotificationManager()
    let healthChecker = HealthChecker()
    let dataMigrator = DataMigrator()
    /// 检查引擎：体检页与总览页共用的唯一编排（v2.14.0）
    let checkEngine = CheckEngine()
    /// 多盘存储（v3.0）：DiskMonitor 管"单盘选定"，VolumeStore 管"多卷聚合"，
    /// 枚举走同一个 enumerateVolumes() 口径；主盘只读 DiskMonitor 的键，不回写
    let volumeStore = VolumeStore()
    /// 启动监听令牌：addObserver(forName:) 的返回值必须持有，
    /// 否则令牌释放后回调静默失效（经典坑，编译器不报）
    private var launchObserver: NSObjectProtocol?

    /// v3.6：正在运行的应用真身路径（NSWorkspace 的 bundleURL，解析软链接后）。
    /// 应用行「运行中」胶囊与迁移按钮的禁用态共用；随应用启停实时更新。
    @Published private(set) var runningBundlePaths: Set<String> = []
    private var runningCancellable: AnyCancellable?
    /// runningApplications 每变一次自增；路径解析在 OffPool 完成，回来时只认最新一轮
    private var runningTrackerGeneration = 0

    func isRunning(_ app: AppItem) -> Bool {
        if runningBundlePaths.contains(app.path) { return true }
        if let target = app.symlinkTarget, runningBundlePaths.contains(target) { return true }
        return false
    }

    private func startRunningTracker() {
        runningCancellable = NSWorkspace.shared.publisher(for: \.runningApplications)
            .receive(on: RunLoop.main)
            .sink { [weak self] running in
                guard let self else { return }
                // 解析软链接要碰文件系统（网络卷上可能卡住）：放 OffPool，主线程只收结果
                let raw = running.compactMap(\.bundleURL?.path)
                runningTrackerGeneration += 1
                let generation = runningTrackerGeneration
                Task { @MainActor in
                    let paths = await OffPool.run {
                        Set(raw.map { ($0 as NSString).resolvingSymlinksInPath })
                    }
                    guard generation == runningTrackerGeneration else { return }
                    if paths != runningBundlePaths { runningBundlePaths = paths }
                }
            }
    }

    /// 是否有迁移/回迁任务正在进行（强退保护依据）。
    /// 评审批次的预检阶段还没有 migrationTask，但这段窗口同样不能并发起
    /// 第二个搬迁操作，因此把批次执行标记也计入。
    var isMigrationActive: Bool {
        if isExecutingReviewedPlan { return true }
        guard let task = migrationTask else { return false }
        return !task.status.isTerminal
    }

    // MARK: - 拔盘保护

    /// 弹出审批回调跑在主 RunLoop 上，AppState 状态可直接读
    private lazy var ejectGuard = DiskEjectGuard(
        isVolumeBusy: { [weak self] mount in self?.isVolumeBusyForTasks(mount) ?? false },
        onVeto: { [weak self] mount, apps in self?.handleEjectVeto(mount: mount, apps: apps) })

    func startEjectGuard() {
        ejectGuard.start()
    }

    /// 迁移任务是否正在搬走该卷上的应用真身（源侧判定）。
    /// 边界：「迁移」复制**到**外置盘的过程不拦——此时无应用受损，半截副本由
    /// copyWithDitto 的失败清理兜底；为此改 10+ 处任务调用点不值得。
    private func isVolumeBusyForTasks(_ mount: String) -> Bool {
        guard let task = migrationTask, !task.status.isTerminal else { return false }
        let realBody = task.app.symlinkTarget ?? task.app.path
        let resolved = (realBody as NSString).resolvingSymlinksInPath
        return DiskEjectGuard.path(resolved, isInsideVolume: mount)
    }

    private func handleEjectVeto(mount: String, apps: [String]) {
        lastEjectVetoAt = Date()
        let name = (mount as NSString).lastPathComponent
        if apps.isEmpty {
            AuditLog.append("拔盘保护：拦下「\(name)」的弹出（迁移任务正在搬走该卷上的应用）")
            notificationManager.notifyEjectBlockedWhileBusy(driveName: name)
        } else {
            AuditLog.append("拔盘保护：拦下「\(name)」的弹出（\(apps.joined(separator: "、")) 正从该卷运行）")
            notificationManager.notifyEjectBlocked(driveName: name, appNames: apps)
        }
    }

    // MARK: - 空间守卫

    private var lowDiskNotified = false
    private let lowDiskThreshold: Int64 = 40 * 1_073_741_824   // 40GB 警戒线

    private func startSpaceGuard() {
        // 首次运行只记录基线，不弹提醒（避免装完就被打扰）
        if UserDefaults.standard.stringArray(forKey: "knownAppNames") == nil {
            UserDefaults.standard.set(AppScanner.quickAppNames(), forKey: "knownAppNames")
        }

        Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                // 卷枚举 + 每个候选的 fileExists 都是阻塞 IO（网络卷上可能卡住），
                // 连同 Time Machine 目的盘缓存一起放 OffPool，别占主线程。
                // 顺序有意义：先刷 TM 缓存，目标盘过滤才不会拿旧快照做判断。
                let monitor = self.diskMonitor
                await OffPool.run {
                    _ = VolumeClassifier.refreshTimeMachineCache()
                    monitor.refresh()
                }
                await self.volumeStore.refresh()
                self.refreshDrives()
                self.checkLowDisk()
                self.checkNewLargeApps()
            }
        }
    }

    private func checkLowDisk() {
        // 设置页可关（每次 tick 读取，关闭即时生效于下一轮）
        guard UserDefaults.standard.bool(forKey: "spaceGuardEnabled") else { return }
        guard let free = builtinDrive?.freeSize else { return }
        if free < lowDiskThreshold && !lowDiskNotified {
            let movable = apps.filter { $0.status == .normal }
            let savable = movable.reduce(0) { $0 + $1.size }
            notificationManager.notifyLowDisk(
                free: free, movableCount: movable.count, totalSavable: savable)
            AuditLog.append("空间告警：内置盘仅剩 \(free / 1_073_741_824)GB")
            lowDiskNotified = true
        } else if free > lowDiskThreshold * 11 / 10 {
            lowDiskNotified = false   // 恢复到 44GB 以上才允许下次告警
        }
    }

    /// 新应用入住提醒：发现 /Applications 里新出现 ≥500MB 的应用就问要不要搬
    private func checkNewLargeApps() {
        guard UserDefaults.standard.bool(forKey: "newAppReminderEnabled") else { return }
        let defaults = UserDefaults.standard
        var known = Set(defaults.stringArray(forKey: "knownAppNames") ?? [])
        let current = AppScanner.quickAppNames()
        let fresh = current.filter { !known.contains($0) }
        guard !fresh.isEmpty else { return }

        // 先记账再测量：测量要跑 du，别让期间的重复 tick 反复提醒同一批应用
        known.formUnion(current)
        defaults.set(Array(known), forKey: "knownAppNames")

        Task.detached(priority: .utility) { [weak self] in
            for name in fresh {
                // .app 是目录：attributesOfItem 的 .size 只有几十字节（目录条目本身），
                // 拿它比 500MB 永远不成立——旧版提醒功能因此从未生效过。
                // 必须递归量体积。已迁移应用的入口是软链接，由 directorySizeBytes
                // 只解析路径各段；不能改回 du -L，否则包内回指链接会把体积算爆。
                // du 是阻塞子进程：放 OffPool，不占协作线程池
                let bytes = await OffPool.run {
                    AppScanner.directorySizeBytes(atPath: "/Applications/\(name)")
                }
                guard bytes >= 500 * 1_048_576 else { continue }
                let display = String(name.dropLast(4))
                await MainActor.run {
                    self?.notificationManager.notifyNewLargeAppInstalled(
                        name: display, size: bytes)
                }
                AuditLog.append("新应用提醒：\(display)（\(bytes / 1_048_576)MB）")
            }
        }
    }

    init() {
        AppDelegate.appState = self
        // 更新助手：加载未完成的会话（同步读 UserDefaults，很快）
        loadUpdateSessions()
        // 设置页各开关的默认值（注册一次，@AppStorage 与 bool 读取共用）
        UserDefaults.standard.register(defaults: [
            "spaceGuardEnabled": true,
            "newAppReminderEnabled": true,
            "ejectGuardEnabled": true,
            "notificationsEnabled": true,
            "backupRetentionDays": 7,
            "bigFileExtendedScanEnabled": false,
            "portalStubEnabled": true,
        ])
        startSpaceGuard()
        startEjectGuard()
        startRunningTracker()

        // v2.2: 启动即尝试断链自愈 + 给历史迁移补台账
        // （补账后，卷改名场景在下次插盘时就能自动接上，无需用户打开体检）
        // v2.3.1: 数据链接（~/... 下的）同样纳入自愈
        // v3.0.1: 这几步都是同步文件 IO，必须整体走 OffPool ——
        // Task.detached 占的是协作线程池，正是两次冻结事故的根因类别
        let bootChecker = healthChecker
        let bootDataMigrator = dataMigrator
        Task {
            // 高-4（2026-10-04 审计）：先认领崩溃遗留的 pending 数据迁移，
            // 再跑常规自愈（认领可能补建出链接，自愈接着能处理）
            let crashNotes = await OffPool.run {
                CrashJournal.shared.recover()
            }
            if !crashNotes.isEmpty {
                notificationManager.notifyCrashRecovery(notes: crashNotes)
                AuditLog.append("启动处理未完成的迁移/回迁：\(crashNotes.joined(separator: "；"))")
            }
            let recovered = await OffPool.run {
                bootDataMigrator.recoverPendingDataMigrations()
            }
            if !recovered.isEmpty {
                notificationManager.notifyLinksHealed(appNames: recovered)
                AuditLog.append("启动认领崩溃遗留数据迁移：\(recovered.joined(separator: "、"))")
            }
            await OffPool.run {
                _ = bootChecker.healBrokenLinks()
                _ = bootDataMigrator.healDataLinks()
                bootChecker.backfillManifest()
                bootChecker.pruneStaleManifestEntries()
            }
        }

        // Time Machine 目标盘缓存：只认本地挂载点。tmutil 是阻塞调用，走 OffPool。
        // 缓存建立后再重算一次目标盘：DiskMonitor 初始化时缓存还是空的，
        // 那一轮可能把 TM 备份盘当成候选（写盘边界还有第二道闸，但界面不该显示错目标）。
        let bootMonitor = diskMonitor
        let bootStore = volumeStore
        Task { @MainActor [weak self] in
            guard let self else { return }
            await OffPool.run { _ = VolumeClassifier.refreshTimeMachineCache() }
            // v3.0 多盘聚合（内部自带 OffPool 枚举；TM 缓存已就绪，过滤口径正确）
            await bootStore.refresh()
            await OffPool.run { bootMonitor.refresh() }
            self.refreshDrives()
            // 自动重迁（opt-in）：启动后若有被升级顶掉的应用，自动恢复
            _ = await AutoRemigrateService.run(appState: self)
        }

        // v2.9.0 使用频率顾问：只记「住在外置盘上的应用」的启动时刻。
        // bundleURL 是软链接解析后的真身路径，所以链接迁移态与外置盘原住民都会命中；
        // 内置盘应用的启动零记录——顾问只关心"外置盘有多离不开"。
        launchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil, queue: .main
        ) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.activationPolicy == .regular,
                  let path = app.bundleURL?.path,
                  path.hasPrefix("/Volumes/"),
                  let bid = app.bundleIdentifier, !bid.isEmpty
            else { return }
            LaunchUsageTracker.shared.record(
                bundleID: bid,
                name: app.localizedName ?? (path as NSString).lastPathComponent
            )
            // 不写 AuditLog：那是迁移/回迁/卸载/修复的操作台账，
            // 使用记录有自己的 launch-usage.json，混进来会稀释审计日志的契约
        }

        diskMonitor.onMountChange = { [weak self] drive in
            guard let self else { return }
            self.externalDrive = drive
            self.refreshDrives()
            self.onDriveChanged(drive)

            // v2.2: 插盘即自愈——按台账里的卷 UUID 重写断链，卷改名也能接上
            // v2.3.1: 数据链接一并自愈
            if drive != nil {
                let checker = self.healthChecker
                let dataMigrator = self.dataMigrator
                Task {
                    // 自愈是同步文件 IO：走 OffPool，不占协作线程池
                    let healed = await OffPool.run { () -> ([String], [String]) in
                        (checker.healBrokenLinks(), dataMigrator.healDataLinks())
                    }
                    if !healed.0.isEmpty || !healed.1.isEmpty {
                        self.notificationManager.notifyLinksHealed(
                            appNames: healed.0 + healed.1)
                    }
                }
                // v2.4.2: 插盘后重扫列表，外置盘原住民应用立即可见
                Task { @MainActor [weak self] in
                    await self?.scanApps()
                }
                // v3.0: 插盘/拔盘后多卷列表要跟着变（离线卷灰显、新卷入列）
                let store = self.volumeStore
                Task { await store.refresh() }
                // 自动重迁（opt-in）：插盘后若有被升级顶掉的应用，自动恢复
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    _ = await AutoRemigrateService.run(appState: self)
                }
            }
        }

        diskMonitor.onUnmount = { [weak self] driveName in
            guard let self else { return }
            // 安全：拔盘时若有已迁移应用仍在外置盘上运行，点名提醒
            let stillRunning = NSWorkspace.shared.runningApplications
                .filter { app in
                    guard let exec = app.executableURL?.path else { return false }
                    return exec.hasPrefix("/Volumes/") && app.activationPolicy == .regular
                }
                .compactMap(\.localizedName)
            if stillRunning.isEmpty {
                self.notificationManager.notifyExternalDriveDisconnected(driveName: driveName)
            } else {
                self.notificationManager.notifyUnmountWithRunningApps(
                    driveName: driveName, appNames: stillRunning)
                AuditLog.append("拔盘提醒：\(stillRunning.joined(separator: "、")) 仍在运行")
            }
        }
    }
    
    func scanApps() async {
        isScanning = true
        // 稳定性：不先清空列表，扫描完成原子替换，避免每次扫描整页闪空白
        // v2.4.2: 外置盘接入时连带扫描盘上 Applications（外置盘原住民应用）
        var roots: [String] = []
        if let mount = externalDrive?.mountPoint {
            roots = ["\(mount)/Applications", "\(mount)/Suishouqian_Apps"]
        }
        let scanned = await scanner.scanApplications(externalRoots: roots)
        apps = scanned.sorted { $0.size > $1.size }
        isScanning = false

        // 台账校准：应用被绕过本工具删掉后，台账会留下"幽灵记录"，
        // 顺手清掉（lstat 语义，断链但盘离线的情况不会误清）
        healthChecker.pruneStaleManifestEntries()
        
        // P0: 每次扫描顺带清理过期备份（此前 cleanOldBackups 从未被调用，
        // 外置盘上积累了 4 个月前的 1GB 陈旧备份）
        if let mountPoint = externalDrive?.mountPoint {
            await migrator.cleanOldBackups(at: mountPoint)
        }

        // 更新助手：首次扫描完成后，检查未完成的会话并提示继续
        if !didCheckPendingSessions {
            didCheckPendingSessions = true
            checkPendingUpdateSessions()
        }
    }
    
    func refreshDrives() {
        builtinDrive = diskMonitor.builtinDrive
        externalDrive = diskMonitor.externalDrive
    }
    
    private func onDriveChanged(_ drive: DriveInfo?) {
        guard let drive else { return }
        
        let movableApps = apps.filter { $0.status == .normal }
        let totalSavable = movableApps.reduce(0) { $0 + $1.size }
        
        notificationManager.notifyExternalDriveConnected(
            driveName: drive.name,
            movableCount: movableApps.count,
            totalSavable: totalSavable
        )
    }

    // MARK: - 更新助手：会话管理

    /// 从 UserDefaults 加载未完成的会话（init 时调用）
    func loadUpdateSessions() {
        updateSessions = UpdateSessionStore.load()
    }

    /// 开始一个新的更新会话：持久化 + 弹出向导
    func beginUpdateSession(_ session: UpdateSession, mechanism: UpdateMechanism) async {
        updateSessions.append(session)
        UpdateSessionStore.save(updateSessions)
        activeUpdateSession = session
        activeUpdateMechanism = mechanism
        AuditLog.append("更新助手开始：\(session.appName)")
    }

    /// 结束会话：completed=true 表示"搬回去"成功，删除 session；
    /// completed=false 表示用户取消/失败，保留 session 可下次继续。
    func finishUpdateSession(_ session: UpdateSession, completed: Bool) async {
        if completed {
            updateSessions.removeAll { $0.id == session.id }
            UpdateSessionStore.save(updateSessions)
            AuditLog.append("更新助手完成：\(session.appName) 已搬回外置盘")
        }
        if activeUpdateSession?.id == session.id {
            activeUpdateSession = nil
        }
    }

    /// 用户放弃此次更新助手：删除会话（App 留在内置盘，回外置盘改用普通迁移）。
    /// 与"完成"分开记审计——放弃时 App 并没有搬回外置盘，不能记成完成。
    func abandonUpdateSession(_ session: UpdateSession) {
        updateSessions.removeAll { $0.id == session.id }
        UpdateSessionStore.save(updateSessions)
        if activeUpdateSession?.id == session.id {
            activeUpdateSession = nil
        }
        AuditLog.append("更新助手放弃：\(session.appName)（留在内置盘，会话已删）")
    }

    /// 启动时检查：有未完成的会话则自动弹出向导（用户可"稍后"关闭；
    /// 同一运行内可从应用列表该行的「继续更新」按钮回到向导）
    func checkPendingUpdateSessions() {
        guard !updateSessions.isEmpty else { return }
        // 只自动弹出第一个；其余的从列表行「继续更新」进入
        // mechanism 需要从当前扫描结果里找，找不到就用 .unknown
        let session = updateSessions[0]
        let mechanism = apps.first(where: { $0.bundleID == session.bundleID })?.updateMechanism
            ?? .unknown
        activeUpdateSession = session
        activeUpdateMechanism = mechanism
    }
}
