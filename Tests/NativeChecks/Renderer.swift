import AppKit
import SwiftUI
import UsageCore
@testable import Monitor

extension AppDelegate {
    func render<Content: View>(_ view: Content, width: CGFloat, height: CGFloat, in dir: URL,
                                name: String, dark: Bool, dynamic: Bool = false) async throws {
        let scene = VStack(spacing: 0) {
            view
            Text("DEMO   /   匿名演示数据").font(.caption2).foregroundStyle(.secondary).padding(.vertical, 5)
        }
        let host = NSHostingView(rootView: scene.background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, dark ? .dark : .light))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(250))
        if dynamic { window.setContentSize(host.fittingSize) }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(150))
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw MonitorError.storage }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw MonitorError.storage }
        try data.write(to: dir.appendingPathComponent(name + (dark ? "-dark" : "-light") + ".png"))
    }
}
