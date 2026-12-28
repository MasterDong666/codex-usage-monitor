import AppKit
import UsageCore

@MainActor
struct StatusLabel {
    struct Item {
        let name: String
        let value: String
        let fraction: Double?
        let caution: Bool
    }
    var items: [Item] = []
    var tooltip = ""
    var key: String { items.map { "\($0.name)|\($0.value)|\($0.caution)" }.joined(separator: "/") + "!" }
    init(model: MonitorModel) {
        var labels: [String] = []
        let pins = model.settings.pins
        for (position, p) in pins.enumerated() {
            let state = model.accounts[p.id]
            let snapshot = state?.snapshot
            let choice = snapshot?.choice(p.preference, at: model.now)
            let value = state?.isCached == true ? nil : choice?.value(at: model.now)
            let caution = state?.isCached == true && snapshot != nil || state?.problem != nil || snapshot?.allowed == false
            let collision = pins.contains { $0.id != p.id && $0.shortName == p.shortName }
            let name = model.settings.showNames ? p.shortName + (collision ? String(position + 1) : "") : ""
            items.append(Item(name: name, value: Format.percent(value), fraction: value.map { $0 / 100 }, caution: caution))
            let window = choice.flatMap { snapshot?.title(for: $0) } ?? "额度不可用"
            var parts = [p.name, window, Format.percent(value)]
            if let reset = choice?.reset { parts.append(Format.resetDate(reset, now: model.now) + " 重置") }
            if snapshot?.allowed == false { parts.append("常规用量受限") }
            if let error = state?.problem { parts.append(error.localizedDescription) }
            if let snapshot, state?.isCached == true { parts.append("上次同步 " + snapshot.date.formatted()) }
            labels.append(parts.joined(separator: " · "))
        }
        if let (_, signal) = model.radar.forecast(at: model.now) {
            labels.append("Tibo · " + Format.expected(signal) + "（北京时间）")
        }
        if model.radarProblem { labels.append("X 监测异常 · 点击查看") }
        tooltip = labels.isEmpty ? "Codex Radar" : labels.joined(separator: "\n")
    }
    func image() -> NSImage {
        guard !items.isEmpty else {
            let icon = NSImage(systemSymbolName: "gauge.with.dots.needle.67percent", accessibilityDescription: tooltip) ?? NSImage(size: NSSize(width: 18, height: 18))
            icon.isTemplate = true
            return icon
        }
        let title: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11.5, weight: .medium), .foregroundColor: NSColor.black]
        let number: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold), .foregroundColor: NSColor.black]
        let words = items.map { item -> NSAttributedString in
            let result = NSMutableAttributedString(string: item.name.isEmpty ? "" : item.name + " ", attributes: title)
            result.append(NSAttributedString(string: item.value, attributes: number))
            return result
        }
        let width = words.reduce(CGFloat(0)) { $0 + ceil($1.size().width) + 18 } + CGFloat(12 * (items.count - 1))
        let img = NSImage(size: NSSize(width: width, height: 21), flipped: false) { _ in
            var x: CGFloat = 0
            for (i, word) in words.enumerated() {
                if i > 0 {
                    NSColor.black.withAlphaComponent(0.28).setFill()
                    NSRect(x: x + 5, y: 5, width: 1, height: 11).fill()
                    x += 12
                }
                let center = NSPoint(x: x + 7, y: 10.5)
                if items[i].caution {
                    NSImage(systemSymbolName: "exclamationmark.circle.fill", accessibilityDescription: nil)?.draw(in: NSRect(x: x, y: 3.5, width: 14, height: 14))
                } else {
                    let track = NSBezierPath(ovalIn: NSRect(x: x + 1.5, y: 5, width: 11, height: 11))
                    track.lineWidth = 2.4
                    NSColor.black.withAlphaComponent(0.23).setStroke()
                    track.stroke()
                    if let fraction = items[i].fraction, fraction > 0 {
                        let bar = NSBezierPath()
                        bar.appendArc(withCenter: center, radius: 5.5, startAngle: 90, endAngle: 90 - 360 * fraction, clockwise: true)
                        bar.lineWidth = 2.4
                        bar.lineCapStyle = .round
                        NSColor.black.setStroke()
                        bar.stroke()
                    }
                }
                x += 17
                word.draw(at: NSPoint(x: x, y: floor((21 - word.size().height) / 2)))
                x += ceil(word.size().width) + 1
            }
            return true
        }
        img.isTemplate = true
        return img
    }
}

extension StatusLabel {
    // The rows follow pin order, as do the full VoiceOver label, tooltip and panel.
    // Reserve room for 100% even while the first reading is still pending.
    func compactImage(names: Bool) -> NSImage {
        guard !items.isEmpty else { return image() }
        let double = items.count == 2
        let font = NSFont.monospacedDigitSystemFont(ofSize: double ? 10.5 : 12, weight: .semibold)
        let number: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        let name: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: double ? 10 : 11.5, weight: .medium),
            .foregroundColor: NSColor.black.withAlphaComponent(0.85)
        ]
        let left = items.map { item in
            let label = names ? item.name : ""
            return NSAttributedString(string: label + (item.caution ? "!" : ""), attributes: name)
        }
        let right = items.map { NSAttributedString(string: $0.value, attributes: number) }
        let first = ceil(left.map { $0.size().width }.max() ?? 0)
        let second = ceil((right + [NSAttributedString(string: "100%", attributes: number)]).map { $0.size().width }.max() ?? 0)
        let width = first + (first == 0 ? 0 : 4) + second
        let img = NSImage(size: NSSize(width: width, height: 22), flipped: false) { _ in
            for i in right.indices {
                let middle: CGFloat = double ? (i == 0 ? 16.5 : 5.5) : 11
                let y = middle - (font.ascender + font.descender) * 0.5
                // Center the glyph bodies on whole backing pixels, without scaling text.
                for (word, x) in [(left[i], CGFloat(0)), (right[i], width - right[i].size().width)] {
                    let baseline = (y * 2).rounded() / 2
                    let line = CTLineCreateWithAttributedString(word)
                    if let context = NSGraphicsContext.current?.cgContext {
                        context.saveGState()
                        context.textMatrix = .identity
                        context.textPosition = CGPoint(x: x, y: baseline)
                        CTLineDraw(line, context)
                        context.restoreGState()
                    }
                }
            }
            return true
        }
        img.isTemplate = true
        return img
    }

    func icon() -> NSImage {
        let symbol = items.contains { $0.caution } ? "exclamationmark.circle" : "gauge.with.dots.needle.67percent"
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium)) ?? image()
        img.isTemplate = true
        return img
    }
}

@MainActor
struct MenuArt {
    let key: String
    let images: [MenuPlacement.Style: NSImage]
    var widths: [MenuPlacement.Style: CGFloat] { images.mapValues { $0.size.width } }

    init(_ label: StatusLabel) {
        key = label.key
        images = [.wide: label.image(), .rows: label.compactImage(names: true),
                  .numbers: label.compactImage(names: false), .icon: label.icon()]
    }

    func render(_ placement: MenuPlacement) -> NSImage {
        let source = images[placement.style]!
        guard placement.trailingGap > 0 else { return source }
        let size = NSSize(width: source.size.width + placement.trailingGap, height: source.size.height)
        let padded = NSImage(size: size, flipped: false) { _ in
            source.draw(at: .zero, from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        padded.isTemplate = true
        return padded
    }
}
