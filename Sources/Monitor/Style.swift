import SwiftUI
import UsageCore

enum Palette {
    static let accent = Color(red: 0.02, green: 0.58, blue: 0.52)
    static func color(_ percent: Double?) -> Color {
        guard let percent else { return .secondary }
        switch percent {
        case ..<5: return .red
        case ..<10: return .orange
        case ..<20: return Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? .systemYellow : NSColor(srgbRed: 0.66, green: 0.44, blue: 0, alpha: 1)
        })
        default: return Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: 0.27, green: 0.84, blue: 0.72, alpha: 1)
                : NSColor(srgbRed: 0.00, green: 0.51, blue: 0.44, alpha: 1)
        })
        }
    }
}

enum Format {
    static func percent(_ v: Double?) -> String {
        guard let v else { return "—" }
        if v > 0 && v < 0.1 { return "<0.1%" }
        if v < 100 && v > 99.9 { return ">99.9%" }
        return v.formatted(.number.precision(.fractionLength(0...1))) + "%"
    }
    static func resetDate(_ date: Date, now: Date) -> String {
        let calendar = Calendar.current
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let day: String
        if calendar.isDate(date, inSameDayAs: now) { day = "今天" }
        else if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) { day = "明天" }
        else { day = "\(parts.month ?? 0)月\(parts.day ?? 0)日" }
        return day + String(format: " %02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }
    static func countdown(_ date: Date, now: Date) -> String {
        let d = date.timeIntervalSince(now)
        guard d > 0 else { return "等待确认" }
        let minutes = Int(ceil(d / 60))
        if minutes >= 1440 { return "\(minutes / 1440) 天 \((minutes % 1440) / 60) 小时" }
        if minutes >= 60 { return "\(minutes / 60) 小时 \(minutes % 60) 分" }
        if d < 60 { return "不足 1 分钟" }
        return "\(minutes) 分钟"
    }
    static func freshness(_ date: Date?, now: Date) -> String {
        guard let date else { return "尚未同步" }
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "刚刚更新" }
        if seconds < 3600 { return "\(Int(seconds / 60)) 分钟前更新" }
        if seconds < 86400 { return "\(Int(seconds / 3600)) 小时前更新" }
        return "\(Int(seconds / 86400)) 天前更新"
    }
}

struct BrandMark: View {
    var size: CGFloat = 28
    var body: some View {
        let mint = Color(red: 0.41, green: 1, blue: 0.8)
        let signal = Color(red: 0.89, green: 1, blue: 0.56)
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.265, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.14, green: 0.8, blue: 0.71),
                                              Color(red: 0, green: 0.53, blue: 0.51),
                                              Color(red: 0, green: 0.26, blue: 0.32)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            Circle()
                .fill(LinearGradient(colors: [Color(red: 0.02, green: 0.58, blue: 0.51),
                                              Color(red: 0, green: 0.31, blue: 0.34)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(Circle().fill(AngularGradient(stops: [
                    .init(color: .clear, location: 0.69),
                    .init(color: mint.opacity(0.43), location: 0.89),
                    .init(color: mint, location: 1)
                ], center: .center, angle: .degrees(-45))))
                .overlay(Circle().stroke(.white.opacity(0.93), lineWidth: max(1, size * 0.058)))
                .frame(width: size * 0.75, height: size * 0.75)
            Circle().stroke(mint.opacity(0.72), lineWidth: max(0.8, size * 0.04))
                .frame(width: size * 0.37, height: size * 0.37)
            Capsule().fill(.white)
                .frame(width: size * 0.066, height: size * 0.44)
                .offset(y: -size * 0.1875).rotationEffect(.degrees(45))
            Circle().fill(.white).frame(width: size * 0.15)
            Circle().fill(signal).frame(width: size * 0.13)
                .shadow(color: signal.opacity(0.8), radius: size * 0.04)
                .offset(x: -size * 0.176, y: -size * 0.2)
            if size >= 24 {
                Circle().fill(mint).frame(width: size * 0.082)
                    .offset(x: size * 0.195, y: size * 0.187)
            }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct ToolButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 14
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .medium))
                .foregroundStyle(hover ? .primary : .secondary)
                .frame(width: 27, height: 27).background(hover ? Color.primary.opacity(0.075) : .clear, in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(label).accessibilityLabel(label).onHover { hover = $0 }
    }
}

struct QuotaBar: View {
    let value: Double?
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.085))
                if let value, value > 0 {
                    Capsule().fill(Palette.color(value)).frame(width: max(1, g.size.width * value / 100))
                }
            }
        }.frame(height: 7).accessibilityHidden(true)
    }
}

struct PlanBadge: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 10.5, weight: .semibold)).lineLimit(1)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Color.primary.opacity(0.065), in: Capsule()).foregroundStyle(.secondary)
    }
}
