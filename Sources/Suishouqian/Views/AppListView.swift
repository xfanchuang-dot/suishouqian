import SwiftUI
import UniformTypeIdentifiers

/// 应用页（v3.6，对标 AppPorts 的「应用迁移」）：双栏对照——
/// 左栏「本机应用」（真身在内置盘）、右栏「外置盘应用」（已迁移 + 外置盘原住民）。
/// 行内只留图标/名称/胶囊/大小/「…」；选中后各栏底部出操作条：
///   左栏：纯搬迁 / 迁移到外置盘     右栏：搬到… / 迁回内置盘
/// 搜索与刷新两栏共用；「大小」图表模式仍在顶栏切换。
struct AppListView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var searchText = ""
    @State private var selectedLocal = Set<UUID>()
    @State private var selectedExternal = Set<UUID>()
    /// 系统应用（/System/Applications）默认不占位——它们不可迁移；想看时一键打开
    @AppStorage("showSystemApps") private var showSystemApps = false
    @State private var viewMode: ViewMode = .list
    @State private var localSort = AppListSort(option: .size, ascending: false)
    @State private var externalSort = AppListSort(option: .size, ascending: false)
    @State private var isDropTargeted = false

    /// 视图模式：列表 / 大小横条图
    enum ViewMode: Hashable {
        case list
        case chart
    }

    // MARK: - 数据

    private func matches(_ app: AppItem) -> Bool {
        searchText.isEmpty
            || app.name.localizedCaseInsensitiveContains(searchText)
            || app.bundleName.localizedCaseInsensitiveContains(searchText)
    }

    private var localApps: [AppItem] {
        localSort.sorted(appState.apps.filter {
            $0.pane == .local && (showSystemApps || $0.status != .systemApp) && matches($0)
        })
    }

    private var externalApps: [AppItem] {
        externalSort.sorted(appState.apps.filter { $0.pane == .external && matches($0) })
    }

    /// 左栏可迁出的选中项：只认还在内置盘的普通应用
    private var movableSelection: [AppItem] {
        localApps.filter {
            selectedLocal.contains($0.id) && $0.status == .normal && !$0.isSystemApp
        }
    }

    /// 右栏可迁回的选中项：已迁移（回迁）+ 外置盘原住民（搬回）
    private var returnableSelection: [AppItem] {
        externalApps.filter {
            selectedExternal.contains($0.id)
                && ($0.status == .migrated || $0.status == .externalOnly)
        }
    }

    /// 选中项都能搬去的盘（各目标盘列表取交集）
    private var relocateTargetsForSelection: [ManagedVolume] {
        let volumes = appState.volumeStore.volumes
        guard let first = returnableSelection.first else { return [] }
        return AppActions.relocateTargets(for: first, volumes: volumes).filter { target in
            returnableSelection.dropFirst().allSatisfy {
                AppActions.relocateTargets(for: $0, volumes: volumes).contains { $0.id == target.id }
            }
        }
    }

    private static func totalSize(_ apps: [AppItem]) -> String {
        ByteCountFormatter.string(fromByteCount: apps.reduce(0) { $0 + $1.size }, countStyle: .file)
    }

    // MARK: - 页面

    var body: some View {
        VStack(spacing: 0) {
            PageToolbar {
                ToolbarSearchField(placeholder: l10n("搜索应用…"), text: $searchText)
            } trailing: {
                ToolbarTogglePill(title: l10n("系统应用"), isOn: $showSystemApps)
                    .help(Text(l10n("显示或隐藏系统自带应用（不可迁移）")))
                // 视图切换：列表 / 大小横条图
                Picker("", selection: $viewMode) {
                    Image(systemName: "list.bullet").tag(ViewMode.list)
                    Image(systemName: "chart.bar.fill").tag(ViewMode.chart)
                }
                .pickerStyle(.segmented)
                .frame(width: 72)
                .help(Text(l10n("切换列表/大小图表")))
                .accessibilityLabel(Text(l10n("切换列表或大小图表")))
                ToolbarIconButton(help: l10n("刷新"), action: {
                    Task { await appState.scanApps() }
                }, isBusy: appState.isScanning)
            }

            if viewMode == .chart {
                sizeChartView(local: localApps, external: externalApps)
            } else {
                HStack(alignment: .top, spacing: 10) {
                    localPane
                    externalPane
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }
        }
        // 搜索/筛选变化后，被藏起来的行不再算选中
        .onChange(of: searchText) { _, _ in pruneSelections() }
        .onChange(of: showSystemApps) { _, _ in pruneSelections() }
        // 重扫会重建 AppItem（id 是新 UUID）：选中集合跟着收敛到当刻列表
        .onChange(of: appState.apps.map(\.id)) { _, _ in pruneSelections() }
    }

    private func pruneSelections() {
        selectedLocal.formIntersection(Set(localApps.map(\.id)))
        selectedExternal.formIntersection(Set(externalApps.map(\.id)))
    }

    // MARK: - 两栏

    private var localPane: some View {
        let apps = localApps
        return VStack(spacing: 0) {
            paneHeader(symbol: "desktopcomputer", tint: MockTheme.accent,
                       title: l10n("本机应用"), subtitle: "/Applications",
                       count: apps.count, sizeText: Self.totalSize(apps))
            sortHeader($localSort)
            ZStack {
                Surface.content.ignoresSafeArea()
                if apps.isEmpty {
                    localEmptyState
                } else {
                    appList(apps: apps, selection: $selectedLocal)
                        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                            handleDrop(providers)
                            return true
                        }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottomTrailing) { localFooter }
        .surfacePanel()
        // 拖拽 .app 进来：高亮边框提示「松手即迁移（仍会先进计划评审）」
        .overlay(
            RoundedRectangle(cornerRadius: Surface.Corner.panel, style: .continuous)
                .strokeBorder(isDropTargeted ? MockTheme.accent.opacity(0.6) : .clear, lineWidth: 2)
        )
    }

    private var externalPane: some View {
        let apps = externalApps
        let subtitle = appState.externalDrive?.mountPoint ?? l10n("外置盘未连接")
        return VStack(spacing: 0) {
            paneHeader(symbol: "externaldrive.fill", tint: .teal,
                       title: l10n("外置盘应用"), subtitle: subtitle,
                       count: apps.count, sizeText: Self.totalSize(apps))
            sortHeader($externalSort)
            ZStack {
                Surface.content.ignoresSafeArea()
                if apps.isEmpty {
                    externalEmptyState
                } else {
                    appList(apps: apps, selection: $selectedExternal)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottomTrailing) { externalFooter }
        .surfacePanel()
    }

    /// 面板头：图标 + 标题 / 路径 · 个数 · 总大小（左缘与行内图标对齐）
    private func paneHeader(symbol: String, tint: Color, title: String, subtitle: String,
                            count: Int, sizeText: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(verbatim: subtitle)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(Text(subtitle))
                    Text(verbatim: "·")
                    Text(l10n("%lld 个应用", count))
                    Text(verbatim: "·")
                    Text(verbatim: sizeText)
                }
                .font(.system(size: 11))
                .foregroundStyle(.primary.opacity(0.65))
                .lineLimit(1)
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .frame(minHeight: 52, alignment: .leading)
        .overlay(alignment: .bottom) { HairlineDivider(leading: 0) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// 可排序列头：名称 / 大小（列宽与行内一致，保证上下对齐）
    private func sortHeader(_ sort: Binding<AppListSort>) -> some View {
        HStack(spacing: 10) {
            sortButton(l10n("名称"), option: .name, sort: sort)
                .frame(maxWidth: .infinity, alignment: .leading)
            sortButton(l10n("大小"), option: .size, sort: sort)
                .frame(width: 64, alignment: .leading)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(Surface.hairline)
                        .frame(width: 1, height: 16)
                        .offset(x: -10)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            Color.clear.frame(width: 28, height: 1)
        }
        .font(Surface.Typography.columnHeader)
        .foregroundStyle(.secondary)
        .padding(.leading, 16)
        .padding(.trailing, 16)
        .frame(height: 30)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: Surface.Corner.control, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
    }

    private func sortButton(_ title: String, option: AppListSort.Option,
                            sort: Binding<AppListSort>) -> some View {
        Button { sort.wrappedValue.select(option) } label: {
            HStack(spacing: 4) {
                Text(title)
                if sort.wrappedValue.option == option {
                    Image(systemName: sort.wrappedValue.ascending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityAddTraits(sort.wrappedValue.option == option ? .isSelected : [])
    }

    private func appList(apps: [AppItem], selection: Binding<Set<UUID>>) -> some View {
        List(selection: selection) {
            ForEach(Array(apps.enumerated()), id: \.element.id) { index, app in
                AppRowView(app: app)
                    .tag(app.id)
                    .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                    .modifier(AppRowAppearance(
                        isSelected: selection.wrappedValue.contains(app.id), index: index))
            }
            // 只在有选择时给底部操作条让位；没选中时不留空白
            if !selection.wrappedValue.isEmpty {
                Color.clear.frame(height: 48)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .accessibilityHidden(true)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        // 搜索/排序变化时，行变更用弹簧过渡（List 行级动画由系统处理）
        .animation(reduceMotion ? nil : Motion.snappy, value: apps.map(\.id))
    }

    // MARK: - 空状态

    private func paneEmptyState(symbol: String, text: String, hint: String? = nil) -> some View {
        EmptyStateView(
            symbol: symbol,
            accentSymbols: [],
            gradient: [MockTheme.accent, MockTheme.accent.opacity(0.55)],
            title: text,
            subtitle: hint ?? "",
            reduceMotion: reduceMotion,
            compact: true
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var localEmptyState: some View {
        if appState.isScanning && appState.apps.isEmpty {
            paneEmptyState(symbol: "magnifyingglass", text: l10n("正在扫描应用..."))
        } else if !searchText.isEmpty {
            paneEmptyState(symbol: "doc.text.magnifyingglass", text: l10n("未找到匹配应用"))
        } else {
            paneEmptyState(symbol: "desktopcomputer", text: l10n("「应用程序」里没有可列出的应用"))
        }
    }

    @ViewBuilder
    private var externalEmptyState: some View {
        if appState.externalDrive == nil {
            let volumeName = appState.volumeStore.primary?.displayName
            paneEmptyState(
                symbol: VolumeOfflineBanner.systemImage(for: volumeName),
                text: VolumeOfflineBanner.message(for: volumeName),
                hint: l10n("接入后这里显示已迁到外置盘的应用"))
        } else if appState.isScanning && appState.apps.isEmpty {
            paneEmptyState(symbol: "magnifyingglass", text: l10n("正在扫描应用..."))
        } else if !searchText.isEmpty {
            paneEmptyState(symbol: "doc.text.magnifyingglass", text: l10n("未找到匹配应用"))
        } else {
            paneEmptyState(
                symbol: "externaldrive", text: l10n("外置盘上还没有应用"),
                hint: l10n("在左栏选中应用，点「迁移到外置盘」"))
        }
    }

    // MARK: - 底部操作条

    /// 「已选 N 个（总大小）」：有选中才出现
    private var localFooter: some View {
        let chosen = localApps.filter { selectedLocal.contains($0.id) }
        // 任务进行中不再发起新的迁移：服务端同时只接受一个迁移任务
        let movable = appState.isMigrationActive ? [] : movableSelection
        if chosen.isEmpty { return AnyView(EmptyView()) }
        return AnyView(HStack(spacing: 8) {
            SelectionCaption(count: chosen.count, size: Self.totalSize(chosen))
            Spacer(minLength: 0)
            // 纯搬迁与「迁移」并列显示，不藏进菜单——它是对「更新把迁移顶掉」的
            // 机制性解法，必须在动手那一刻就看得见
            Button { AppActions.requestPureMove(appState, apps: movable) } label: {
                Text(l10n("纯搬迁")).lineLimit(1)
            }
            .buttonStyle(PanelActionButtonStyle(isSecondary: true))
            .disabled(movable.isEmpty)
            .help(Text(l10n("纯搬迁：把应用搬到外置盘，但不在「应用程序」留入口。\n\n好处是从机制上消除\"更新把迁移顶掉\"这个问题；代价是应用不再出现在「应用程序」里，改用 Spotlight / Dock 启动。")))
            Button { AppActions.requestMigration(appState, apps: movable) } label: {
                HStack(spacing: 6) {
                    Text(l10n("迁移到外置盘")).lineLimit(1)
                    Image(systemName: "arrow.right")
                }
            }
            .buttonStyle(PanelActionButtonStyle())
            .disabled(movable.isEmpty)
            .help(Text(l10n("迁移：把应用搬到外置盘，并在「应用程序」里留一个入口。应用照常出现在「应用程序」里，启动时转到外置盘；自更新器就地更新。")))
        }
        .padding(.leading, 12)
        .padding(.trailing, 24)
        .padding(.vertical, 10)
    )
    }

    private var externalFooter: some View {
        let chosen = externalApps.filter { selectedExternal.contains($0.id) }
        let returnable = appState.isMigrationActive ? [] : returnableSelection
        let busy = appState.isMigrationActive || appState.externalDrive == nil
        if chosen.isEmpty { return AnyView(EmptyView()) }
        return AnyView(HStack(spacing: 8) {
            SelectionCaption(count: chosen.count, size: Self.totalSize(chosen))
            Spacer(minLength: 0)
            // 多块外置盘在线时才有意义：整批搬到另一块盘（目标盘取各应用可去盘的交集）
            if appState.volumeStore.onlineVolumes.count >= 2 {
                Menu {
                    ForEach(relocateTargetsForSelection) { vol in
                        Button(l10n("%@（可用 %@）", vol.displayName, vol.info.freeFormatted)) {
                            // 整批交给一条串行链：逐个搬，不能每个应用各起一个任务
                            AppActions.relocate(appState, apps: returnable, to: vol)
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.left.arrow.right")
                        Text(l10n("搬到…")).lineLimit(1)
                    }
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(busy || returnable.isEmpty || relocateTargetsForSelection.isEmpty)
                .help(Text(l10n("盘间迁移：把应用从当前外置盘直接搬到另一块外置盘，不经过内置盘中转。")))
            }
            Button {
                AppActions.returnToInternal(appState, apps: returnable)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.turn.up.left")
                    Text(l10n("迁回内置盘")).lineLimit(1)
                }
            }
            .buttonStyle(PanelActionButtonStyle())
            .disabled(busy || returnable.isEmpty)
            .help(Text(l10n("迁回内置盘：已迁移的应用摘掉入口、原件搬回「应用程序」；外置盘原住民则复制回内置盘并清掉外置副本。")))
        }
        .padding(.leading, 12)
        .padding(.trailing, 24)
        .padding(.vertical, 10)
    )
    }

    // MARK: - 拖拽迁移

    /// 把 .app 拖进左栏：只接「应用程序」里已扫描到的应用，仍走全局计划评审
    private func handleDrop(_ providers: [NSItemProvider]) {
        // 任务进行中不开评审：服务端同时只接受一个迁移任务（操作条按钮同样禁用）
        guard !appState.isMigrationActive else { return }
        Task { @MainActor in
            var urls: [URL] = []
            for provider in providers
            where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                if let url = await Self.loadFileURL(provider) { urls.append(url) }
            }
            let byPath = Dictionary(appState.apps.map { ($0.path, $0) },
                                    uniquingKeysWith: { first, _ in first })
            var targets: [AppItem] = []
            var skipped: [String] = []
            for url in urls where url.pathExtension.lowercased() == "app" {
                let path = (url.path as NSString).standardizingPath
                if let app = byPath[path], app.status == .normal, !app.isSystemApp,
                   !targets.contains(where: { $0.path == app.path }) {
                    targets.append(app)
                } else {
                    skipped.append(url.lastPathComponent)
                }
            }
            if !targets.isEmpty {
                AppActions.requestMigration(appState, apps: targets)
            }
            if !skipped.isEmpty {
                let alert = NSAlert()
                alert.messageText = l10n("这些项目没有加入迁移")
                alert.informativeText = l10n("只能迁移「应用程序」里已扫描到的应用。未处理：%@", skipped.joined(separator: "、"))
                alert.addButton(withTitle: l10n("好"))
                alert.runModal()
            }
        }
    }

    private static func loadFileURL(_ provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { (continuation: CheckedContinuation<URL?, Never>) in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                switch item {
                case let url as URL:
                    continuation.resume(returning: url)
                case let data as Data:
                    continuation.resume(returning: URL(dataRepresentation: data, relativeTo: nil))
                default:
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    // MARK: - 大小图表

    /// 大小横条图：按大小降序，横条长度正比于大小，一眼定位巨无霸。
    /// 按本机/外置盘分组，避免一个应用出现在两个分组、和列表双栏口径不一致。
    private func sizeChartView(local: [AppItem], external: [AppItem]) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                chartPaneSection(title: l10n("本机应用"), subtitle: "/Applications",
                                apps: local, icon: "desktopcomputer", tint: MockTheme.accent)
                if !external.isEmpty {
                    HairlineDivider(leading: 0)
                    chartPaneSection(title: l10n("外置盘应用"), subtitle: l10n("外置盘"),
                                    apps: external, icon: "externaldrive.fill", tint: .teal)
                }
                if local.isEmpty && external.isEmpty {
                    Text(l10n("暂无应用可比较"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 24)
                }
            }
            .surfaceCard(padding: 0)
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
        }
    }

    private func chartPaneSection(title: String, subtitle: String, apps: [AppItem],
                                 icon: String, tint: Color) -> some View {
        let sorted = apps.sorted { $0.size > $1.size }
        let maxSize = max(sorted.first?.size ?? 1, 1)
        let top = Array(sorted.prefix(30))
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Text(verbatim: subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(l10n("%lld 个 · %@", apps.count, Self.totalSize(apps)))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.primary.opacity(0.025))

            if top.isEmpty {
                Text(l10n("暂无应用"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 18)
            } else {
                ForEach(Array(top.enumerated()), id: \.element.id) { index, app in
                    chartRow(app, maxSize: maxSize)
                    if index < top.count - 1 { HairlineDivider(leading: 14) }
                }
            }
            if apps.count > 30 {
                Text(l10n("仅显示最大的 30 个，共 %lld 个", apps.count))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 12)
            }
        }
    }

    private func chartRow(_ app: AppItem, maxSize: Int64) -> some View {
        HStack(spacing: 12) {
            Image(nsImage: app.icon ?? NSWorkspace.shared.icon(forFile: app.path))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(verbatim: app.name)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                    Spacer()
                    Text(verbatim: app.sizeFormatted)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                GeometryReader { geo in
                    Capsule().fill(Color.primary.opacity(0.06))
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(barColor(for: app))
                                .frame(width: max(4, geo.size.width * CGFloat(app.size) / CGFloat(maxSize)))
                        }
                }
                .frame(height: 8)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    /// 横条颜色：>5GB 红 / >1GB 橙 / 其他蓝紫渐变
    private func barColor(for app: AppItem) -> LinearGradient {
        let gb = Double(app.size) / 1_073_741_824
        if gb >= 5 {
            return LinearGradient(colors: [.red, .orange], startPoint: .leading, endPoint: .trailing)
        } else if gb >= 1 {
            return LinearGradient(colors: [.orange, .yellow], startPoint: .leading, endPoint: .trailing)
        } else {
            return MockTheme.builtinBar
        }
    }
}

/// 行外观：选中浅紫底、悬停浅灰底；行顶一条发丝分隔线（首行不要）。
/// 悬停状态留在行内，滚动不会让两个列表整体重算。
struct AppRowAppearance: ViewModifier {
    let isSelected: Bool
    let index: Int
    @State private var isHovered = false

    private var background: Color {
        if isSelected { return MockTheme.accent.opacity(0.14) }
        if isHovered { return Color.primary.opacity(0.05) }
        return Surface.content
    }

    func body(content: Content) -> some View {
        content
            .listRowBackground(
                background.overlay(alignment: .top) {
                    if index > 0 {
                        Divider()
                            .padding(.horizontal, 16)
                            .background(Surface.content)
                            .allowsHitTesting(false)
                    }
                }
            )
            .onHover { isHovered = $0 }
    }
}
