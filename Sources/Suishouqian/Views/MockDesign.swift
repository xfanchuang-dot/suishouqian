import AppKit
import SwiftUI

// MARK: - 效果图设计系统（五页统一皮肤）
//
// 来源：数据/迁移/概览/设置/应用 五张效果图。视觉语言：
//   灰窗底 + 内容区一张大白圆角卡（r=18，柔和投影）；
//   卡片白底 r=16 + 发丝描边 + 柔影；主蓝 #007AFF（UU 远程官网的蓝，与侧栏选中同源）；
//   主按钮实色 accent 胶囊（Task 5 冷静控制台规范，渐变已退役）；
//   健康横幅浅绿渐变；用量条蓝→青（内置）/绿（外置）。

enum MockTheme {
    /// 动态颜色：浅模式 / 深模式分别取（UU 远程官网的蓝 #007AFF / 深模式 #0A84FF）
    private static func dyn(_ light: NSColor, _ dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }

    /// 主蓝（与侧栏选中色一致）
    static let accent = dyn(NSColor(srgbRed: 0.0, green: 0.478, blue: 1.0, alpha: 1),
                            NSColor(srgbRed: 0.04, green: 0.52, blue: 1.0, alpha: 1))
    /// 用量条：内置盘 蓝→青（UU 远程官网的蓝/青；主按钮已统一实色 accent）
    static let builtinBar = LinearGradient(
        colors: [dyn(NSColor(srgbRed: 0.0, green: 0.478, blue: 1.0, alpha: 1),
                    NSColor(srgbRed: 0.04, green: 0.52, blue: 1.0, alpha: 1)),
                 dyn(NSColor(srgbRed: 0.0, green: 0.78, blue: 0.745, alpha: 1),
                    NSColor(srgbRed: 0.39, green: 0.82, blue: 1.0, alpha: 1))],
        startPoint: .leading, endPoint: .trailing)
    /// 用量条：外置盘 绿
    static let externalBar = LinearGradient(
        colors: [Color(red: 0.20, green: 0.78, blue: 0.55),
                 Color(red: 0.13, green: 0.70, blue: 0.47)],
        startPoint: .leading, endPoint: .trailing)
    /// 健康横幅：浅绿渐变底
    static let healthBanner = LinearGradient(
        colors: [Color(red: 0.90, green: 0.98, blue: 0.94),
                 Color(red: 0.85, green: 0.96, blue: 0.90)],
        startPoint: .leading, endPoint: .trailing)
    static let healthGreen = Color(red: 0.13, green: 0.70, blue: 0.45)
    static let statOrange = Color(red: 0.96, green: 0.62, blue: 0.20)
    /// 语义色：成功/警告/危险/信息。磁盘类型色（内置蓝、外置绿）只用于容量条，
    /// 风险/状态一律用这里，避免“绿=外置盘”和“绿=健康”混用。
    static let success = healthGreen
    static let warning = statOrange
    static let danger = Color(red: 0.90, green: 0.25, blue: 0.32)
    static let info = accent

    enum Corner {
        static let card: CGFloat = 12     // 页内卡片（与 Surface/Theme 一致）
        static let iconSquare: CGFloat = 10
        static let bar: CGFloat = 5
    }
}

// MARK: - 页面容器 / 页内卡片（v3.6 起对标 AppPorts 的「灰画布 + 发丝线面板」）
//
// 页面不再整页套一张带阴影的大白卡：内容直接坐在灰画布（Surface.canvas）上，
// 卡片是纯色面 + r12 连续圆角 + 发丝描边、不叠阴影。
// mockCard/surfaceCard/cardStyle 三处已合并到同一 modifier，只有内边距不同。

private struct MockPageModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 12)
    }
}

private struct MockCardModifier: ViewModifier {
    var padding: CGFloat = 16
    func body(content: Content) -> some View {
        content.surfaceCard(padding: padding)
    }
}

extension View {
    /// 整页大白卡（ContentView 对每个页面套用）
    func mockPage() -> some View { modifier(MockPageModifier()) }
    /// 页内白卡（概览统计卡、迁移任务卡、备份记录行…）
    func mockCard(padding: CGFloat = 16) -> some View { modifier(MockCardModifier(padding: padding)) }
    /// 悬停浮起：复用 Motion.swift 的 hoverLift（动效批已定义——重复声明会撞
    /// ambiguous use 编译错，本文件不再定义）
    /// 按压缩放（主按钮用）：按下时缩到 0.97，松开回弹
    func pressScale() -> some View { modifier(PressScaleModifier()) }
}

// MARK: - 微交互

/// 按压缩放：给主按钮加的触感反馈（Reduce Motion 下跳过缩放——终审补闸，
/// 动效批立的规矩：裸 .animation 必带 reduceMotion 闸）
private struct PressScaleModifier: ViewModifier {
    @State private var pressing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content
            .scaleEffect(pressing && !reduceMotion ? 0.97 : 1.0)
            .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.7),
                       value: pressing)
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in pressing = true }
                    .onEnded { _ in pressing = false }
            )
    }
}

// MARK: - 大标题（效果图：28pt 粗体左对齐）

struct MockPageTitle: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 26, weight: .bold))
            .foregroundColor(.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - 彩色图标方块（统计卡 / 备份记录行）

struct MockIconSquare: View {
    let systemImage: String
    var color: Color = MockTheme.accent
    var size: CGFloat = 44

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundColor(.white)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: MockTheme.Corner.iconSquare, style: .continuous)
                    .fill(color.gradient)
            )
    }
}

// MARK: - 用量条（渐变填充 + 灰底，胶囊圆角）

struct MockUsageBar: View {
    let ratio: Double
    var gradient: LinearGradient = MockTheme.builtinBar
    var height: CGFloat = 10

    var body: some View {
        GeometryReader { geo in
            Capsule()
                .fill(Color.primary.opacity(0.07))
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(gradient)
                        .frame(width: max(height, geo.size.width * min(max(ratio, 0), 1)))
                }
        }
        .frame(height: height)
        .clipShape(Capsule())
    }
}

// MARK: - 三色分段用量条（数据页「数据存储概览」）

struct MockSegment: Identifiable {
    let id = UUID()
    let label: String
    let bytes: Int64
    let color: Color
    var formatted: String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

struct MockSegmentedBar: View {
    let segments: [MockSegment]
    var height: CGFloat = 14

    var body: some View {
        let total = max(segments.reduce(Int64(0)) { $0 + $1.bytes }, 1)
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(segments) { seg in
                    let w = geo.size.width * CGFloat(seg.bytes) / CGFloat(total)
                    if w > 0.5 {
                        Rectangle().fill(seg.color).frame(width: max(w, 2))
                    }
                }
            }
        }
        .frame(height: height)
        .clipShape(Capsule())
        .background(Capsule().fill(Color.primary.opacity(0.07)))
    }
}

// MARK: - 底部统计条（效果图各页底栏：纯灰文本 · 分隔）

struct MockBottomBar: View {
    let items: [String]
    var body: some View {
        HStack(spacing: 8) {
            Spacer()
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                if index > 0 { Text("·") }
                Text(item)
            }
            Spacer()
        }
        .font(.system(size: 12))
        .foregroundColor(.secondary)
        .padding(.vertical, 10)
    }
}
