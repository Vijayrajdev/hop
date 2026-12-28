import SwiftUI

/// The menu bar item: a small live graph beside stacked download and upload speeds. It adapts to light and dark menu bars.
@MainActor func menuImage(log: [Traffic], now: Traffic?, warn: Bool) -> NSImage {
    let key = "\(warn) \(now.map { "\(mbps($0.down)) \(mbps($0.up))" } ?? "") \(warn ? "" : log.suffix(7).map { String(Int(max($0.down, $0.up) * 5)) }.joined(separator: ","))"
    if let l = lastMenuImage, l.key == key { return l.image }          // nothing to redraw
    let image = drawMenuImage(log: log, now: now, warn: warn); lastMenuImage = (key, image); return image
}
@MainActor private var lastMenuImage: (key: String, image: NSImage)?
private func drawMenuImage(log: [Traffic], now: Traffic?, warn: Bool) -> NSImage {
    let f = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .semibold), w: CGFloat = 92
    let img = NSImage(size: NSSize(width: w, height: 20), flipped: false) { _ in
        NSColor.black.setFill(); NSColor.black.setStroke()
        if warn, let s = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 14, weight: .bold)) {
            s.draw(at: NSPoint(x: 4, y: (20 - s.size.height) / 2), from: .zero, operation: .sourceOver, fraction: 1)
        } else {
            let v = Array(repeating: 0.0, count: max(0, 7 - log.count)) + log.suffix(7).map { max($0.down, $0.up) }, top = max(2, v.max() ?? 2)
            for (i, x) in v.enumerated() { NSColor.black.withAlphaComponent(i == 6 ? 1 : 0.35 + Double(i) * 0.07).setFill()
                NSBezierPath(roundedRect: NSRect(x: CGFloat(i) * 3.8, y: 3, width: 2.6, height: max(2, 14 * (x / top).squareRoot())), xRadius: 1.2, yRadius: 1.2).fill() } }
        for (i, t) in ["↓ \(now.map { mbps($0.down) } ?? "–") Mbps", "↑ \(now.map { mbps($0.up) } ?? "–") Mbps"].enumerated() {
            NSAttributedString(string: t, attributes: [.font: f, .foregroundColor: NSColor.black]).draw(at: NSPoint(x: 31, y: i == 0 ? 9 : -1.5)) }
        return true }
    img.isTemplate = true
    img.accessibilityDescription = "Hop. Download \(mbps(now?.down ?? 0)), upload \(mbps(now?.up ?? 0)) megabits per second\(warn ? ". Warning" : "")"
    return img
}

/// Live speed as a row of 3D bars: uploads in front, downloads behind.
struct Bars3D: View {
    let log: [Traffic]
    @ViewState private var at: Int?
    private let n = 22
    var body: some View {
        let v = Array(repeating: Traffic(), count: max(0, n - log.count)) + log.suffix(n), top = max(5, v.map { max($0.down, $0.up) }.max() ?? 5)
        VStack(alignment: .leading, spacing: 4) {
            Text(at.map { "\((n - 1 - $0) * 2) sec ago: \(mbps(v[$0].down)) down, \(mbps(v[$0].up)) up" } ?? "Last \(n * 2) seconds").font(.system(size: 12)).foregroundStyle(Color.soft).monospacedDigit()
            GeometryReader { g in
                let step = (g.size.width - 24) / CGFloat(n)
                Canvas { c, s in
                    for (row, back) in [(1, true), (0, false)] {
                        for i in 0..<n {
                            let x = CGFloat(i) * step + CGFloat(row) * 13, floor = s.height - 6 - CGFloat(row) * 17, w = step * 0.62, d: CGFloat = 5
                            let h = max(2, (back ? v[i].down : v[i].up) / top * (s.height - 38)), hot = at == i
                            let front = !back ? Color(hex: 0xB9CDEC) : hot ? Color(hex: 0x7FB0F7) : .blue
                            func quad(_ p: [CGPoint], _ k: Color) { var q = Path(); q.addLines(p); q.closeSubpath(); c.fill(q, with: .color(k)) }
                            let a = CGPoint(x: x, y: floor - h), b = CGPoint(x: x + w, y: floor - h)
                            quad([a, b, CGPoint(x: x + w, y: floor), CGPoint(x: x, y: floor)], front)
                            quad([a, CGPoint(x: a.x + d, y: a.y - d), CGPoint(x: b.x + d, y: b.y - d), b], !back || hot ? .white : Color(hex: 0x9CC2FA))
                            quad([b, CGPoint(x: b.x + d, y: b.y - d), CGPoint(x: b.x + d, y: floor - d), CGPoint(x: b.x, y: floor)], !back ? Color(hex: 0x6E87B0) : Color(hex: 0x1B4C9C))
                        } } }
                .onContinuousHover { h in if case .active(let l) = h { at = min(n - 1, max(0, Int(l.x / step))) } else { at = nil } }
            }.frame(height: 104)
        }.accessibilityElement(children: .ignore).accessibilityLabel("Live speed graph")
    }
}

struct MenuPanel: View {
    @ObservedObject var m: Monitor
    @Environment(\.openWindow) var openWindow
    @Environment(\.accessibilityReduceTransparency) var solid
    var testing: Bool { m.phase != .idle }
    var body: some View {
        let t = m.traffic ?? Traffic()
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                if !testing, m.verdict.level == .warn { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.pink) }
                Text(testing ? m.phase.rawValue : m.verdict.title).font(.system(size: 14, weight: .bold)).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: 0) { speed("arrow.down", t.down, "Download", .blue); speed("arrow.up", t.up, "Upload", Color(hex: 0xB9CDEC)) }
            Bars3D(log: m.trafficLog)
            HStack(spacing: 6) { spot("laptopcomputer"); leg(m.routerMs, 50); spot("wifi.router.fill"); leg(m.netMs, 150); spot("globe") }
                .accessibilityElement(children: .ignore).accessibilityLabel("Router \(msText(m.routerMs)), internet \(msText(m.netMs))")
            if let s = m.history.first { Row(k: "Last speed test", v: "\(mbps(s.down)) down, \(mbps(s.up)) up") }
            if !testing { HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) { Text(m.call?.title ?? "Joining a video call?").font(.system(size: 13, weight: .semibold)); Text(m.call.map { "Checked at \($0.date.formatted(date: .omitted, time: .shortened))" } ?? "Check in about 15 seconds").font(.system(size: 12)).foregroundStyle(Color.soft) }.fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0); Button("Check") { m.startCall() }.buttonStyle(.quiet).accessibilityLabel("Call check") } }
            HStack(spacing: 8) {
                if testing { Button("Stop test") { m.cancelTest() }.buttonStyle(.quiet) } else { Button("Run speed test") { m.startTest() }.buttonStyle(PillButton(filled: true)) }
                Button("Open") { openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }.buttonStyle(.quiet)
                Spacer(minLength: 0)
                Button { NSApp.terminate(nil) } label: { Image(systemName: "power").font(.system(size: 14, weight: .bold)).frame(width: 30, height: 38).contentShape(Rectangle()) }.buttonStyle(.plain).help("Quit Hop").accessibilityLabel("Quit Hop")
            }
        }.padding(18).frame(width: 330).background(Color.base.opacity(solid ? 1 : 0.8)).foregroundStyle(.white).environment(\.colorScheme, .dark)
    }
    func speed(_ i: String, _ v: Double, _ label: String, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 5) { Image(systemName: i).font(.system(size: 14, weight: .heavy)).foregroundStyle(c); Text(mbps(v)).font(wide(28, .heavy)).monospacedDigit().contentTransition(.numericText(value: v)); Text("Mbps").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.soft) }
            Text(label).font(.system(size: 12)).foregroundStyle(Color.soft)
        }.frame(maxWidth: .infinity, alignment: .leading).animation(.easeOut(duration: 0.4), value: v).accessibilityElement(children: .combine)
    }
    func spot(_ i: String) -> some View { Image(systemName: i).font(.system(size: 14, weight: .semibold)).frame(width: 34, height: 34).background(Color.blue.opacity(0.35), in: Circle()) }
    func leg(_ v: Double?, _ bad: Double) -> some View { VStack(spacing: 4) { Text(v.map { "\(Int($0.rounded())) ms" } ?? "–").font(.system(size: 12, weight: .bold)).monospacedDigit(); Capsule().fill((v ?? 0) > bad ? Color.pink : .blue).frame(height: 4) }.frame(maxWidth: .infinity) }
}
