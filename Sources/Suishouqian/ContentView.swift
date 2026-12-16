import SwiftUI

/// v3.6 外壳（对标 AppPorts 的版式）：左 = 侧栏（SidebarView），右 = 灰画布上的页面。
/// 页面自带 48pt 顶栏（PageToolbar）与内容面板（surfaceCard）；本文件只负责路由、
/// 全局任务胶囊、两扇全局 Sheet（计划评审 / Pro）与外观偏好。
/// v3.1 的 NavigationSplitView 结构保留：应用列表是独立页面，设置入列（⌘, 窗口保留）。
struct ContentView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 外观：system / light / dark（侧栏右下角按钮循环切换）
    @AppStorage("appAppearance") private var appearance = "system"

    var body: some View {
        NavigationSplitView {
            SidebarView()
        } detail: {
            detail
        }
        .background(WindowFocusGuard())
        .preferredColorScheme(colorScheme)
        .onAppear {
            // 无人值守截图通道：SSQ_PANEL=0..6 直接落到指定页面
            // （概览/迁移/体检/数据/应用/设置/任务）；SSQ_SHOT_DELAY 可延长自拍前等待（秒）
            if let raw = ProcessInfo.processInfo.environment["SSQ_PANEL"],
               let v = Int(raw), let panel = Panel(rawValue: v) {
                appState.activePanel = panel
            }
            appState.refreshDrives()
            Task { @MainActor in
                await appState.scanApps()
            }
            // 锁屏/无头下 screencapture 不可用：SSQ_SHOT=/path.png 时延迟自拍后退出
            if let shot = ProcessInfo.processInfo.environment["SSQ_SHOT"] {
                let delay = ProcessInfo.processInfo.environment["SSQ_SHOT_DELAY"]
                    .flatMap(Double.init).map { max($0, 1) } ?? 8
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    Self.captureWindow(to: shot)
                    NSApp.terminate(nil)
                }
            }
        }
        // 更新助手向导：activeUpdateSession 非空时弹出
        .sheet(item: $appState.activeUpdateSession) { session in
            UpdateWizardView(session: session, mechanism: appState.activeUpdateMechanism)
                .environmentObject(appState)
        }
    }

    private var colorScheme: ColorScheme? {
        switch appearance {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    // MARK: - 内容区

    @ViewBuilder
    private var detail: some View {
        Group {
            switch appState.activePanel {
            case .apps:
                AppListView()
            case .settings:
                SettingsView()
                    .padding(.top, 6)
            case .health:
                HealthCheckView()
            case .overview:
                OverviewPanel()
            case .migrate:
                MigrationPanel()
            case .data:
                DataPanelView()
            case .tasks:
                TaskCenterView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // 画布：灰底，内容面板浮在上面（Surface.canvas）
        .background(Surface.canvas)
        // 顶掉系统顶部安全区（标题栏高度，本机实测 38pt）：页面顶栏从窗口顶边起算。
        // 任务胶囊走 safeAreaInset 区域，不受 container 忽略影响，出现时仍会把内容往下推
        .ignoresSafeArea(.container, edges: .top)
        // 任务胶囊浮在内容区顶部：任何页面都能看到在跑的任务，点一下进任务中心
        .safeAreaInset(edge: .top, spacing: 0) {
            GlobalTaskCapsule()
                .padding(.top, 6)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18),
                   value: appState.activePanel)
        // 全局唯一的迁移计划评审 Sheet：所有普通应用迁移入口只构造
        // migrationPlanRequest，在这里统一评审；「确认并开始」通过后摘要交给迁移页执行
        .sheet(item: $appState.migrationPlanRequest) { request in
            MigrationPlanReviewSheet(request: request) { summary in
                appState.migrationPlanRequest = nil
                appState.approvedMigrationPlan = summary
                appState.activePanel = .migrate
            }
            .environmentObject(appState)
        }
        // Pro 升级/激活：锁定卡与各页面入口都只置 showProUpgrade，统一在这里开一扇门
        .sheet(isPresented: $appState.showProUpgrade) {
            ProUpgradeSheet()
                .environmentObject(appState)
        }
    }

    /// 应用内截图（锁屏也能拍：直接渲染窗口内容位图，不走系统截屏服务）
    @MainActor
    private static func captureWindow(to path: String) {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
              let view = window.contentView else { return }
        let rect = view.bounds
        guard let rep = view.bitmapImageRepForCachingDisplay(in: rect) else { return }
        view.cacheDisplay(in: rect, to: rep)
        try? rep.representation(using: .png, properties: [:])?
            .write(to: URL(fileURLWithPath: path))
    }
}

/// 启动时不让任何控件顶着焦点环出现（对标 AppPorts 的干净首屏）。
/// 导航按钮都已 focusable(false)，系统工具栏自带的「隐藏侧栏」开关就成了第一响应者：
/// 这里在主窗口第一次成为关键窗口时清掉第一响应者。
/// 之后 ⌘F 仍能把焦点交给搜索框，点击列表照常获得键盘导航。
private struct WindowFocusGuard: NSViewRepresentable {
    func makeNSView(context: Context) -> GuardView { GuardView() }
    func updateNSView(_ nsView: GuardView, context: Context) {}

    final class GuardView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
            guard let window else { return }
            NotificationCenter.default.addObserver(
                self, selector: #selector(windowBecameKey),
                name: NSWindow.didBecomeKeyNotification, object: window)
        }

        @objc private func windowBecameKey(_ note: Notification) {
            guard let window = note.object as? NSWindow else { return }
            NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
            // 等系统这轮「挑第一响应者」走完再清，否则会被它覆盖回去
            DispatchQueue.main.async {
                window.makeFirstResponder(nil)
            }
        }
    }
}
