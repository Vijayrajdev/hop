import SwiftUI

/// A small live panel that sits on the desktop, under every window. It's part of Hop, not a macOS gallery widget, because those can't update every two seconds.
@MainActor final class DesktopWidget {
    static let shared = DesktopWidget()
    private var panel: NSPanel?
    func set(_ on: Bool, _ m: Monitor) {
        guard on else { panel?.close(); panel = nil; return }
        guard panel == nil else { return }
        let v = DragView(rootView: WidgetView(m: m)); v.setFrameSize(v.fittingSize)
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: v.fittingSize), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.contentView = v; p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false; p.isReleasedWhenClosed = false; p.hidesOnDeactivate = false
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        if let s = NSScreen.main?.visibleFrame { p.setFrameOrigin(NSPoint(x: s.maxX - p.frame.width - 24, y: s.maxY - p.frame.height - 24)) }
        if let t = UserDefaults.standard.string(forKey: "widgetPlace") {      // ignored if that screen is gone
            let o = NSPointFromString(t); if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(NSRect(origin: o, size: p.frame.size).insetBy(dx: 30, dy: 30)) }) { p.setFrameOrigin(o) } }
        v.remove = { UserDefaults.standard.set(false, forKey: "widget"); DesktopWidget.shared.set(false, m) }
        p.orderFrontRegardless(); panel = p
    }
}
private final class DragView: NSHostingView<WidgetView> {
    var remove: () -> Void = {}
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) {
        if e.clickCount == 2 { openHop(); return }
        window?.performDrag(with: e)
        if let o = window?.frame.origin { UserDefaults.standard.set(NSStringFromPoint(o), forKey: "widgetPlace") } }
    override func menu(for event: NSEvent) -> NSMenu? {
        let n = NSMenu(); for (t, a) in [("Open Hop", #selector(openHop)), ("Remove from desktop", #selector(removeIt))] { n.addItem(withTitle: t, action: a, keyEquivalent: "").target = self }; return n }
    @objc func openHop() { NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: .init()) }
    @objc func removeIt() { remove() }
}
private struct Blur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView { let v = NSVisualEffectView(); v.material = .hudWindow; v.blendingMode = .behindWindow; v.state = .active; v.wantsLayer = true; v.layer?.cornerRadius = 24; v.layer?.cornerCurve = .continuous; v.layer?.masksToBounds = true; return v }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}
struct WidgetView: View {
    @ObservedObject var m: Monitor
    @Environment(\.accessibilityReduceTransparency) var solid
    var body: some View {
        let t = m.traffic ?? Traffic(), warn = m.phase == .idle && m.verdict.level == .warn, shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) { if warn { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.pink) } else { Circle().fill(Color.blue).frame(width: 8) }
                Text(m.phase == .idle ? m.verdict.title : m.phase.rawValue).font(.system(size: 12, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8) }
            HStack(alignment: .firstTextBaseline, spacing: 0) { number("arrow.down", t.down); number("arrow.up", t.up) }
            spark.frame(height: 30)
            HStack { Text("Wi-Fi \(ms(m.routerMs))"); Spacer(); Text("Internet \(ms(m.netMs))") }.font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.soft).monospacedDigit()
        }.padding(16).frame(width: 250).background(Color.base.opacity(solid ? 1 : 0.8), in: shape).background { if !solid { Blur() } }
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing)))
            .foregroundStyle(.white).environment(\.colorScheme, .dark).accessibilityElement(children: .ignore)
            .accessibilityLabel("Hop. \(m.verdict.title). Download \(mbps(t.down)), upload \(mbps(t.up)) megabits per second.")
    }
    func ms(_ v: Double?) -> String { v.map { "\(Int($0.rounded())) ms" } ?? "–" }
    func number(_ i: String, _ v: Double) -> some View { HStack(alignment: .firstTextBaseline, spacing: 4) { Image(systemName: i).font(.system(size: 11, weight: .heavy)); Text(mbps(v)).font(wide(22, .heavy)).monospacedDigit(); Text("Mbps").font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.soft) }.frame(maxWidth: .infinity, alignment: .leading) }
    var spark: some View {
        let n = 28, v = Array(repeating: Traffic(), count: max(0, n - m.trafficLog.count)) + m.trafficLog.suffix(n), top = max(5, v.map { max($0.down, $0.up) }.max() ?? 5)
        return HStack(alignment: .bottom, spacing: 3) { ForEach(0..<n, id: \.self) { i in Capsule().fill(v[i].up > v[i].down ? Color.white : Color(hex: 0x6FA3F2)).frame(height: max(3, 30 * (max(v[i].down, v[i].up) / top).squareRoot())) } }.frame(maxHeight: .infinity, alignment: .bottom)
    }
}
