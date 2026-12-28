import AppKit
import UsageCore

struct MenuPlacement: Equatable {
    enum Style: Int, CaseIterable { case wide, rows, numbers, icon }
    var style: Style
    var trailingGap: CGFloat = 0

    // Use the stable right edge of the status item's frame. Shrinking a right-anchored
    // item moves its left edge and must not immediately make it eligible to grow again.
    static func choose(preference: MenuLayout, widths: [Style: CGFloat],
                       frame: CGRect, cutout: ClosedRange<CGFloat>?, anchor: CGFloat?,
                       chrome: CGFloat, minimumStyle: Style = .wide) -> MenuPlacement {
        var first: Style
        switch preference {
        case .automatic: first = cutout == nil ? .wide : .rows
        case .horizontal: first = .wide
        case .stacked: first = .rows
        case .icon: first = .icon
        }
        if first.rawValue < minimumStyle.rawValue { first = minimumStyle }
        guard let anchor, frame.minX < anchor, anchor <= frame.maxX + 1 else {
            return MenuPlacement(style: first)
        }
        let margin: CGFloat = 5
        let overhead = max(0, chrome) + margin
        let options = Style.allCases.filter { $0.rawValue >= first.rawValue }
        func fits(_ style: Style, in space: CGFloat) -> Bool {
            guard let width = widths[style] else { return false }
            return width + overhead <= space
        }
        if let cutout {
            let room = anchor - cutout.upperBound
            if let choice = options.first(where: { fits($0, in: room) }) {
                return MenuPlacement(style: choice)
            }
            // macOS may keep the right edge *inside* the housing regardless of
            // image width. Reserve transparent space there and draw on its left.
            let gap = ceil(max(0, anchor - cutout.lowerBound + margin))
            let leftSpace = anchor - gap - frame.minX
            let choice = options.first { $0 != .wide && fits($0, in: leftSpace) } ?? .icon
            return MenuPlacement(style: choice, trailingGap: gap)
        }
        let space = anchor - frame.minX
        return MenuPlacement(style: options.first { fits($0, in: space) } ?? .icon)
    }
}

extension NSScreen {
    var cameraRange: ClosedRange<CGFloat>? {
        guard let left = auxiliaryTopLeftArea, let right = auxiliaryTopRightArea,
              left.maxX < right.minX else { return nil }
        return left.maxX...right.minX
    }
}
