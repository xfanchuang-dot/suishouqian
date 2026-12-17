import SwiftUI
import AppKit

// MARK: - 表面与控件语言（v3.6，对标 AppPorts 的界面语言）
//
// 结构约定：
//   画布（canvas，浅灰）上浮「内容面板」（content，纯色 + r12 连续圆角 + 发丝描边）；
//   面板内的行靠 1pt 分隔线分界，不再叠阴影——整体是「平的、薄的、线框的」。
// 强调色是 UU 远程官网的蓝（MockTheme.accent），只借用对方的版式与控件语言。

enum Surface {
    /// 页面画布：内容面板之外的底色
    static let canvas = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 26 / 255, green: 27 / 255, blue: 29 / 255, alpha: 1)
            : NSColor(srgbRed: 248 / 255, green: 248 / 255, blue: 248 / 255, alpha: 1)
    })

    /// 内容面板面（浅色纯白 / 深色深灰）
    static let content = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 35 / 255, green: 37 / 255, blue: 39 / 255, alpha: 1)
            : .white
    })

    /// 发丝线：面板描边、分隔线统一用这一档
    static let hairline = Color.primary.opacity(0.08)

    enum Corner {
        static let panel: CGFloat = 12
        static let control: CGFloat = 8
    }

    enum Typography {
        static let rowTitle = Font.system(size: 14, weight: .medium)
        static let columnHeader = Font.system(size: 11, weight: .medium)
        static let sidebar = Font.system(size: 14, weight: .medium)
        static let sidebarIcon = Font.system(size: 15, weight: .medium)
        static let toolbar = Font.system(size: 12.5)
    }

    /// 页面/卡片/行间距的唯一来源：各页直接用这些值，避免散落数字。
    enum Spacing {
        static let pageHorizontal: CGFloat = 16
        static let pageTop: CGFloat = 8
        static let pageBottom: CGFloat = 12
        static let card: CGFloat = 12
        static let cardInner: CGFloat = 14
        static let sectionGap: CGFloat = 16
        static let rowGap: CGFloat = 12
        static let toolbarHeight: CGFloat = 48
    }

    /// 文字层级：标题 26 / 区段 15 / 正文 13 / 说明 11 / 细节 10。
    enum TextStyle {
        static let screenTitle = Font.system(size: 26, weight: .bold)
        static let sectionTitle = Font.system(size: 15, weight: .semibold)
        static let body = Font.system(size: 13, weight: .medium)
        static let bodyRegular = Font.system(size: 13)
        static let detail = Font.system(size: 11)
        static let caption = Font.system(size: 10)
    }
}

// MARK: - 面板 / 卡片

/// 内容面板：纯色底 + r12 连续圆角 + 发丝描边（整页容器与页内卡片共用）
struct SurfacePanelModifier: ViewModifier {
    var cornerRadius: CGFloat = Surface.Corner.panel
    var padding: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Surface.content)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Surface.hairline, lineWidth: 1)
            )
    }
}

extension View {
    /// 页内卡片（r12 + 发丝描边，无阴影）
    func surfaceCard(padding: CGFloat = 12) -> some View {
        modifier(SurfacePanelModifier(padding: padding))
    }

    /// 内容面板（列表容器）：同 surfaceCard，但把内容裁进圆角
    func surfacePanel() -> some View {
        modifier(SurfacePanelModifier())
            .clipShape(RoundedRectangle(cornerRadius: Surface.Corner.panel, style: .continuous))
    }
}

// MARK: - 状态胶囊（对标 AppPorts StatusBadge）

/// 10pt 圆体小胶囊：同色 10% 底 + 20% 描边。一行里放 1~3 个，信息密度高但不吵。
struct StatusChip: View {
    let text: String
    var systemImage: String? = nil
    let color: Color

    init(_ text: String, systemImage: String? = nil, color: Color) {
        self.text = text
        self.systemImage = systemImage
        self.color = color
    }

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 9, weight: .bold))
            }
            Text(text)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .foregroundColor(color)
        .background(color.opacity(0.1), in: Capsule())
        .overlay(Capsule().strokeBorder(color.opacity(0.2), lineWidth: 0.5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(text))
    }
}

// MARK: - 顶栏

/// 统一页面顶栏（48pt 高）：左侧搜索/标题，右侧页面动作。
struct PageToolbar<Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 12) {
            leading()
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 10)
        .frame(height: 48)
    }
}

/// 胶囊搜索框（300×28）：空内容时右侧带 ⌘F 提示，有内容时变清除按钮。
struct ToolbarSearchField: View {
    let placeholder: String
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Button { focused = true } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(placeholder))

            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(Surface.Typography.toolbar)
                .focused($focused)
                .onExitCommand { text = "" }

            if text.isEmpty {
                Text(verbatim: "⌘F")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                    .accessibilityHidden(true)
            } else {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(l10n("清除搜索")))
            }
        }
        .padding(.horizontal, 10)
        .frame(width: 300, height: 28)
        .background(Surface.content, in: Capsule())
        .overlay(Capsule().strokeBorder(Surface.hairline, lineWidth: 1))
        .onReceive(NotificationCenter.default.publisher(for: .focusAppSearch)) { _ in
            focused = true
        }
    }
}

/// 顶栏图标按钮（28×28，悬停浅底）
struct ToolbarIconButton: View {
    let help: String
    let action: () -> Void
    var isBusy: Bool = false
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Group {
                if isBusy {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .medium))
                }
            }
            .frame(width: 28, height: 28)
            .background(
                RoundedRectangle(cornerRadius: Surface.Corner.control, style: .continuous)
                    .fill(!isBusy && isHovered ? Color.primary.opacity(0.08) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isBusy ? .secondary.opacity(0.45) : (isHovered ? Color.primary : Color.secondary))
        .disabled(isBusy)
        .onHover { isHovered = $0 }
        .help(Text(help))
        .accessibilityLabel(Text(help))
    }
}

/// 顶栏右侧的「过滤药丸」：可开关，开启时浅强调底 + 强调色。
struct ToolbarTogglePill: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 11, weight: .medium))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(isOn ? MockTheme.accent : Color.secondary)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(
                Capsule().fill(isOn ? MockTheme.accent.opacity(0.10) : Surface.content)
            )
            .overlay(Capsule().strokeBorder(isOn ? MockTheme.accent.opacity(0.25) : Surface.hairline, lineWidth: 1))
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - 按钮样式

/// 按压反馈：按下 0.8 透明度 + 0.97 缩放（Reduce Motion 下只降透明度）
struct PressableButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(isEnabled && configuration.isPressed ? 0.8 : 1)
            .scaleEffect(!reduceMotion && isEnabled && configuration.isPressed ? 0.97 : 1)
            .animation(reduceMotion ? nil : Motion.snappy, value: configuration.isPressed)
    }
}

/// 列表面板底部操作条上的按钮：主操作实色强调，次操作中性底；禁用时是灰面而非褪色紫。
struct PanelActionButtonStyle: ButtonStyle {
    var isSecondary = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(isEnabled ? (isSecondary ? Color.primary : Color.white) : Color.secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: Surface.Corner.control, style: .continuous)
                    .fill(isEnabled && !isSecondary ? MockTheme.accent : Color(nsColor: .controlBackgroundColor))
            )
            .overlay(RoundedRectangle(cornerRadius: Surface.Corner.control).strokeBorder(Surface.hairline))
            .shadow(color: .black.opacity(0.08), radius: 4, y: 2)
            .opacity(isEnabled && configuration.isPressed ? 0.8 : 1)
            .scaleEffect(!reduceMotion && isEnabled && configuration.isPressed ? 0.97 : 1)
            .animation(reduceMotion ? nil : Motion.snappy, value: configuration.isPressed)
            .contentShape(RoundedRectangle(cornerRadius: Surface.Corner.control, style: .continuous))
    }
}

// MARK: - 侧栏

/// 侧栏导航行：图标 + 标题 + 角标数 + 需处理红点。
struct SidebarTabButton: View {
    let title: String
    let systemImage: String
    let isSelected: Bool
    var badgeCount: Int = 0
    var needsAttention: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(Surface.Typography.sidebarIcon)
                    .frame(width: 22)
                Text(title)
                    .font(Surface.Typography.sidebar.weight(isSelected ? .semibold : .medium))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if needsAttention {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(Color.orange)
                        .accessibilityLabel(Text(l10n("需要处理")))
                        .help(Text(l10n("需要处理")))
                }
                if badgeCount > 0 {
                    Text(badgeCount, format: .number)
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(MockTheme.accent, in: Capsule())
                }
            }
            .foregroundColor(isSelected ? MockTheme.accent : .secondary)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 34)
            .modifier(SidebarSelectionBackground(selected: isSelected, accent: MockTheme.accent))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // 侧栏导航用鼠标/触控板点选；窗口成为关键窗口时不抢键盘焦点（否则首行常驻焦点圈）
        .focusable(false)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// 选中行背景：选中才上玻璃/浅紫底（与旧侧栏一致），未选中全透明
struct SidebarSelectionBackground: ViewModifier {
    let selected: Bool
    let accent: Color
    @ViewBuilder
    func body(content: Content) -> some View {
        if selected {
            content.sidebarSelectedGlass(accent: accent, cornerRadius: Surface.Corner.control)
        } else {
            content
        }
    }
}

// MARK: - 用量条（侧栏）

/// 一行标签 + 百分比，下面 5pt 胶囊用量条，再一行「空余 xx」。
struct CapacityMeter: View {
    let title: String
    let ratio: Double
    let available: Int64
    var fill: LinearGradient = MockTheme.builtinBar

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).fontWeight(.medium)
                Spacer(minLength: 4)
                Text(ratio.formatted(.percent.precision(.fractionLength(0))))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.15))
                    Rectangle()
                        .fill(fill)
                        .frame(width: geo.size.width * min(max(ratio, 0), 1))
                }
                .clipShape(Capsule())
            }
            .frame(height: 5)
            .accessibilityLabel(Text(title))
            .accessibilityValue(Text(ratio.formatted(.percent.precision(.fractionLength(0)))))
            HStack(spacing: 4) {
                Text(l10n("空余"))
                Text(ByteCountFormatter.string(fromByteCount: available, countStyle: .file))
                    .monospacedDigit()
                Spacer(minLength: 0)
            }
            .foregroundStyle(.secondary)
        }
        .font(.system(size: 11))
    }
}

// MARK: - 共享小组件

/// 已选数量/体积：仅在有选择时出现，用强调色胶囊让「选了什么」第一眼可见。
struct SelectionCaption: View {
    let count: Int
    let size: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "checklist")
                .font(.system(size: 10, weight: .semibold))
            Text(l10n("已选 %lld 个", count))
                .font(.system(size: 11, weight: .semibold))
            Text(verbatim: size)
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .foregroundStyle(MockTheme.accent)
        .background(MockTheme.accent.opacity(0.10), in: Capsule())
        .overlay(Capsule().strokeBorder(MockTheme.accent.opacity(0.25), lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(l10n("已选 %lld 个，共 %@", count, size))
    }
}

/// 扫描/加载状态条：必须有文案，不能只留一条无标签的渐变条。
struct ScanBanner: View {
    let title: String
    var detail: String? = nil
    var isBusy: Bool = true

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if isBusy {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundColor(MockTheme.healthGreen)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                if let detail {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: Surface.Corner.panel, style: .continuous)
                .fill(Surface.content)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Surface.Corner.panel, style: .continuous)
                .strokeBorder(Surface.hairline, lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
    }
}

/// 骨架行：用系统 redaction 占位（动效/减少动态效果由系统统一处理）。
struct SkeletonRow: View {
    var lines: Int = 2

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(0.06))
                .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(0..<max(1, lines), id: \.self) { index in
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.primary.opacity(index == 0 ? 0.09 : 0.06))
                        .frame(height: index == 0 ? 12 : 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
        .accessibilityHidden(true)
    }
}

// MARK: - 设置页分组卡（对标 AppPorts 的 inset grouped）

enum SettingsStyle {
    static let rowHorizontalPadding: CGFloat = 16
    static let rowVerticalPadding: CGFloat = 11
    static let minimumRowHeight: CGFloat = 48
    static let rowFont = Font.system(size: 13, weight: .medium)
    static let secondaryFont = Font.system(size: 12)
    static let groupSpacing: CGFloat = 18
}

/// 一组设置：12pt 灰色小标题 + 一张圆角卡，卡内行与行之间发丝分隔。
struct SettingsGroup<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
            VStack(spacing: 0) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .surfaceCard(padding: 0)
        }
    }
}

/// 设置行：左「标题 + 灰色说明」，右控件；行高 ≥48。
struct SettingsRow<Control: View>: View {
    let title: String
    let detail: String
    let control: Control

    init(_ title: String, _ detail: String,
         @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(SettingsStyle.rowFont)
                Text(detail)
                    .font(SettingsStyle.secondaryFont)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            control
                .fixedSize()
        }
        .padding(.horizontal, SettingsStyle.rowHorizontalPadding)
        .padding(.vertical, SettingsStyle.rowVerticalPadding)
        .frame(minHeight: SettingsStyle.minimumRowHeight)
    }
}

/// 行间发丝分隔线（默认缩进到设置行的文字起点；列表行传自己的内边距）
struct HairlineDivider: View {
    var leading: CGFloat = SettingsStyle.rowHorizontalPadding

    var body: some View {
        Divider()
            .padding(.leading, leading)
            .overlay(Surface.hairline)
    }
}

/// 设置页顶部页签：系统分段控件的样子（选中片白底浮起）。
struct SettingsTabBar: View {
    let tabs: [(value: SettingsView.Tab, title: String)]
    @Binding var selection: SettingsView.Tab

    var body: some View {
        HStack(spacing: 4) {
            ForEach(tabs, id: \.value) { tab in
                let selected = selection == tab.value
                Button { selection = tab.value } label: {
                    Text(tab.title)
                        .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                        .padding(.horizontal, 12)
                        .frame(height: 26)
                        .background(
                            RoundedRectangle(cornerRadius: Surface.Corner.control, style: .continuous)
                                .fill(selected ? Surface.content : .clear)
                                .shadow(color: .black.opacity(selected ? 0.06 : 0), radius: 2, y: 1)
                        )
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .padding(3)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .fixedSize()
    }
}
