import SwiftUI
import Charts

/// In newer SDKs `@State` is a macro that needs full Xcode. This alias uses the same type directly, so the Command Line Tools are enough.
typealias ViewState = SwiftUI.State

extension Color {
    init(hex: UInt32) { self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
    // Lastlap
    static let base = Color(hex: 0x01183B), blue = Color(hex: 0x3C7FE5), pink = Color(hex: 0xED1F7E)
    static let soft = Color.white.opacity(0.74)
}
func wide(_ size: CGFloat, _ w: Font.Weight = .bold) -> Font { .system(size: size, weight: w).width(.expanded) }
func msText(_ v: Double?) -> String { v.map { "\(Int($0.rounded())) ms" } ?? "Not measured" }

/// Leans towards the pointer, like a card held in the hand.
struct Tilt: ViewModifier {
    @Environment(\.accessibilityReduceMotion) var still
    @ViewState private var p = CGPoint.zero
    @ViewState private var size = CGSize(width: 1, height: 1)
    func body(content: Content) -> some View {
        content.background(GeometryReader { g in Color.clear.onAppear { size = g.size }.onChange(of: g.size) { _, s in size = s } })
            .rotation3DEffect(.degrees(still ? 0 : p.x * 14), axis: (0, 1, 0), perspective: 0.6)
            .rotation3DEffect(.degrees(still ? 0 : -p.y * 14), axis: (1, 0, 0), perspective: 0.6)
            .onContinuousHover { h in withAnimation(.spring(duration: 0.4)) {
                if case .active(let l) = h { p = CGPoint(x: l.x / size.width * 2 - 1, y: l.y / size.height * 2 - 1) } else { p = .zero } } }
    }
}

struct PillButton: ButtonStyle {
    var tint: Color? = .pink
    var filled = false      // for the menu bar panel: macOS greys tinted glass in inactive windows, a fill keeps its colour
    @Environment(\.isEnabled) var on
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 14, weight: .bold)).lineLimit(1).fixedSize().foregroundStyle(.white).padding(.horizontal, 18).frame(height: 38)
            .background(filled ? tint ?? .clear : .clear, in: Capsule()).glass(Capsule(), tint: tint, press: on).scaleEffect(c.isPressed ? 0.97 : 1).opacity(on ? 1 : 0.45).contentShape(Capsule())
    }
}
extension ButtonStyle where Self == PillButton { static var quiet: PillButton { PillButton(tint: Color.blue.opacity(0.35)) } }

struct Row: View {
    let k: String, v: String
    var body: some View {
        HStack(alignment: .firstTextBaseline) { Text(k).foregroundStyle(Color.soft); Spacer(minLength: 16); Text(v).fontWeight(.semibold).multilineTextAlignment(.trailing) }
            .font(.system(size: 13)).padding(.vertical, 5).accessibilityElement(children: .combine)
    }
}
struct Note: View { let t: String; init(_ t: String) { self.t = t }
    var body: some View { Text(t).font(.system(size: 13)).foregroundStyle(Color.soft).fixedSize(horizontal: false, vertical: true) } }

enum Page: String, CaseIterable, Identifiable { case live = "Live", history = "History", usage = "Usage", devices = "Devices", outages = "Outages", signal = "Signal finder", author = "Author"; var id: Self { self } }

struct ContentView: View {
    @ObservedObject var m: Monitor
    @AppStorage("page") private var page = Page.live
    @ViewState private var settings = false
    var body: some View {
        ScrollView { if m.onscreen { content.frame(maxWidth: 1080).frame(maxWidth: .infinity) } }   // a closed window has nothing to redraw
            .background(WindowWatch { m.windowChanged($0) })
            .safeAreaInset(edge: .top, spacing: 0) {              // floats, so the page scrolls behind the glass
                GlassGroup {
                    HStack(spacing: 10) {
                        GlassTabs(items: Page.allCases, title: \.rawValue, pick: $page, keys: true)
                        Button { settings.toggle() } label: { Image(systemName: "gearshape.fill").font(.system(size: 15)).frame(width: 38, height: 38).contentShape(Circle()) }
                            .buttonStyle(.plain).glass(Circle(), tint: Color.base.opacity(0.55), press: true).keyboardShortcut(",").accessibilityLabel("Settings").help("Settings")
                            .popover(isPresented: $settings, arrowEdge: .bottom) { SettingsPanel(m: m) }
                    }
                }.frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            .id(page).ignoresSafeArea(.container, edges: .top)          // each page starts at its top
        .background(Color.base).foregroundStyle(.white).preferredColorScheme(.dark).tint(.blue).frame(minWidth: 840, minHeight: 600)
    }
    @ViewBuilder var content: some View {
        switch page { case .live: LivePage(m: m); case .history: HistoryPage(m: m); case .usage: UsagePage(m: m); case .devices: DevicesPage(m: m); case .outages: OutagePage(m: m); case .signal: SignalPage(m: m); case .author: AuthorPage() }
    }
}

struct LivePage: View {
    @ObservedObject var m: Monitor
    @ViewState var stop = Stop.router
    @ViewState private var confirm = false
    @Environment(\.accessibilityReduceMotion) var still
    var testing: Bool { m.phase != .idle }
    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            header.padding(.horizontal, 32)
            if !testing, let c = m.call { CallCard(c: c) { m.call = nil }.padding(.horizontal, 32) }
            RouteView(state: RouteState(routerMs: m.routerMs, netMs: m.netMs, traffic: m.traffic ?? Traffic(), recent: m.trafficLog.map(\.down), selected: stop, still: still)) { s in withAnimation(still ? nil : .easeOut(duration: 0.25)) { stop = s } }
                .frame(height: 400)
                .accessibilityElement().accessibilityLabel("Route from this Mac to the internet. Router \(msText(m.routerMs)), internet \(msText(m.netMs)).")
                .overlay(alignment: .bottom) { GlassTabs(items: Stop.allCases, title: \.name, pick: $stop) }
                .overlay(alignment: .bottomTrailing) { Text("Drag to look around").font(.system(size: 12)).foregroundStyle(Color.soft).padding(.trailing, 32).padding(.bottom, 12) }
            HStack(alignment: .top, spacing: 48) {
                SpeedPanel(m: m).frame(maxWidth: .infinity, alignment: .leading)
                StopPanel(m: m, stop: $stop).frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.horizontal, 32)
            LagChart(samples: m.samples).equatable().padding(.horizontal, 32)
        }.padding(.top, 14).padding(.bottom, 32)
    }
    var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    if !testing, m.verdict.level == .warn { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.pink).font(.system(size: 22)).accessibilityLabel("Warning") }
                    Text(m.calling ? "Checking for your call" : testing ? "Testing your speed" : m.verdict.title).font(wide(25)).fixedSize(horizontal: false, vertical: true)
                }
                Text(testing ? "Lag rises during a test. That's expected." : m.verdict.detail).font(.system(size: 14)).foregroundStyle(Color.soft).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if testing { Button("Stop test") { m.cancelTest() }.buttonStyle(.quiet) } else {
                Button("Call check") { m.startCall() }.buttonStyle(.quiet).keyboardShortcut("k").help("Takes about 15 seconds. Tells you if a video call will work.")
                Button("Ultimate test") { confirm = true }.buttonStyle(.quiet).keyboardShortcut("u")
                    .confirmationDialog("Run the ultimate test?", isPresented: $confirm) { Button("Start test") { m.startTest(ultimate: true) }; Button("Cancel", role: .cancel) {} }
                        message: { Text("It takes about a minute and uses roughly \(expectedMB(ultimate: true, last: m.history.first)) MB. It checks speed, lag, lost replies, website lookups, and both directions at once.") }
                Button("Run speed test") { m.startTest() }.buttonStyle(PillButton()).keyboardShortcut("r").help("Uses roughly \(expectedMB(ultimate: false, last: m.history.first)) MB")
            }
        }
    }
}

struct Dial: View {
    let label: String, value: Double, top: Double, live: Bool, dim: Bool
    @Environment(\.accessibilityReduceMotion) var still
    var body: some View {
        let f = min(1, max(0, value / top))
        ZStack {
            Circle().fill(RadialGradient(colors: [Color(hex: 0x0A2C66), .base], center: .init(x: 0.4, y: 0.25), startRadius: 4, endRadius: 120)).padding(22).shadow(color: .black.opacity(0.5), radius: 12, y: 8)
            ForEach(0..<41) { i in
                let on = Double(i) / 40 <= f && value > 0
                Capsule().fill(on ? .white : Color.blue.opacity(0.4)).frame(width: i % 10 == 0 ? 3 : 2, height: i % 10 == 0 ? 10 : 6).offset(y: -84).rotationEffect(.degrees(-135 + Double(i) * 6.75))
            }
            Circle().trim(from: 0, to: 0.75).stroke(Color.blue.opacity(0.22), style: .init(lineWidth: 11, lineCap: .round)).rotationEffect(.degrees(135)).padding(20)
            Circle().trim(from: 0, to: max(0.001, 0.75 * f)).stroke(LinearGradient(colors: [Color(hex: 0x1F56B0), Color(hex: 0x7FB0F7)], startPoint: .bottomLeading, endPoint: .topTrailing), style: .init(lineWidth: 11, lineCap: .round)).rotationEffect(.degrees(135)).padding(20)
            VStack(spacing: 0) {
                Text(dim ? "–" : mbps(value)).font(wide(36, .heavy)).monospacedDigit().contentTransition(.numericText(value: value))
                Text("Mbps").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.soft)
                Text(live ? "\(label), live" : label).font(.system(size: 13, weight: .bold)).padding(.top, 4)
            }
        }
        .frame(width: 184, height: 184).opacity(dim ? 0.55 : 1).animation(still ? nil : .easeOut(duration: 0.5), value: value).modifier(Tilt())
        .accessibilityElement(children: .ignore).accessibilityLabel("\(label), \(mbps(value)) megabits per second")
    }
}

struct SpeedPanel: View {
    @ObservedObject var m: Monitor
    @AppStorage("plan") var plan = 0.0
    var body: some View {
        let last = m.history.first, t = m.traffic ?? Traffic(), testing = m.phase != .idle
        let dLive = m.phase == .down || m.phase == .both, uLive = m.phase == .up || m.phase == .both
        let down = dLive ? t.down : testing ? m.partDown ?? 0 : last?.down ?? 0
        let up = uLive ? t.up : testing ? 0 : last?.up ?? 0
        let top = dialTop(max(plan, last?.down ?? 0, last?.up ?? 0, down, up))
        VStack(alignment: .leading, spacing: 16) {
            Text("Speed").font(wide(18))
            HStack(spacing: 20) {
                Dial(label: "Download", value: down, top: top, live: dLive, dim: down == 0 && !dLive)
                Dial(label: "Upload", value: up, top: top, live: uLive, dim: up == 0 && !uLive)
            }.frame(maxWidth: .infinity)
            if testing { TestProgress(m: m) }
            if let e = m.testError { Label(e, systemImage: "exclamationmark.triangle.fill").font(.system(size: 13)) }
            if !testing, let s = last {
                let x = explain(s, plan: plan)
                if !x.isEmpty { Note(x) }
                if s.deep != nil { RatingList(s: s) }
                VStack(spacing: 0) {
                    Row(k: "Lag while downloading", v: msText(s.downNet)); Row(k: "Lag while uploading", v: msText(s.upNet))
                    Row(k: "Tested", v: s.date.formatted(date: .abbreviated, time: .shortened)); Row(k: "Data used", v: "\(Int(s.megabytes)) MB")
                }
            } else if !testing { Note("Run a speed test to see your download and upload. It uses roughly \(expectedMB(ultimate: false, last: nil)) MB on a 50 Mbps line.") }
        }
    }
}

struct RatingList: View {
    let s: SpeedResult
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("What it can handle").font(.system(size: 13, weight: .bold)).padding(.bottom, 4)
            ForEach(ratings(s)) { r in
                HStack(spacing: 8) {
                    Image(systemName: r.grade == .good ? "checkmark.circle.fill" : r.grade == .fair ? "minus.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(r.grade == .poor ? Color.pink : r.grade == .good ? .white : .blue)
                    Text(r.name); Spacer(minLength: 8); Text(r.why).foregroundStyle(Color.soft); Text(r.grade.rawValue).fontWeight(.bold).frame(width: 38, alignment: .trailing)
                }.font(.system(size: 13)).padding(.vertical, 5).accessibilityElement(children: .combine)
            }
        }
    }
}

struct TestProgress: View {
    @ObservedObject var m: Monitor
    var body: some View {
        let at = m.steps.firstIndex(of: m.phase) ?? 0
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 5) { ForEach(m.steps.indices, id: \.self) { i in Capsule().fill(i < at ? .white : i == at ? Color.blue : Color.blue.opacity(0.25)).frame(height: 5) } }
            Text("\(m.phase.rawValue), step \(at + 1) of \(m.steps.count)").font(.system(size: 13, weight: .semibold))
            Chart {
                ForEach(Array(m.trace.enumerated()), id: \.offset) { i, t in
                    AreaMark(x: .value("Step", i), yStart: .value("Zero", 0), yEnd: .value("Mbps", t.down), series: .value("Way", "Fill")).foregroundStyle(LinearGradient(colors: [Color.blue.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Step", i), y: .value("Mbps", t.down), series: .value("Way", "Down")).foregroundStyle(Color.blue).lineStyle(.init(lineWidth: 2.5))
                    LineMark(x: .value("Step", i), y: .value("Mbps", t.up), series: .value("Way", "Up")).foregroundStyle(.white).lineStyle(.init(lineWidth: 2))
                }
            }.chartXAxis(.hidden).chartXScale(domain: 0...max(60, m.trace.count))
                .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in AxisGridLine().foregroundStyle(Color.blue.opacity(0.3)); AxisValueLabel { if let n = v.as(Double.self) { Text("\(Int(n))").foregroundStyle(Color.soft) } } } }
                .frame(height: 110).accessibilityLabel("Live speed during the test")
            HStack(spacing: 16) { Key(c: .blue, t: "Download, Mbps"); Key(c: .white, t: "Upload, Mbps") }
        }
    }
}
struct Key: View { let c: Color, t: String; var dot = false
    var body: some View { HStack(spacing: 6) { Capsule().fill(c).frame(width: dot ? 7 : 16, height: dot ? 7 : 4); Text(t).font(.system(size: 12)).foregroundStyle(Color.soft) } } }

struct StopPanel: View {
    @ObservedObject var m: Monitor
    @Binding var stop: Stop
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(stop.name).font(wide(18))
            switch stop { case .mac: mac; case .router: router; case .internet: internet }
        }
    }
    @ViewBuilder var mac: some View {
        if let w = m.wifi {
            VStack(spacing: 0) {
                Row(k: "Signal", v: "\(signalWord(w.rssi)), \(w.rssi) dBm"); Row(k: "Background noise", v: "\(w.noise) dBm")
                Row(k: "Band", v: "\(w.band), channel \(w.channel), \(w.width)"); Row(k: "Link speed", v: "\(Int(w.rate)) Mbps, \(w.standard)"); Row(k: "Security", v: w.security) }
            if w.security.contains("mixed") || w.security.contains("outdated") { Note("The older WPA mode is still allowed. Choose WPA2 with AES in your router's WLAN settings.") }
        } else { Note("Not on Wi-Fi.") }
    }
    @ViewBuilder var router: some View {
        if m.routerBlocked { Note("Your router isn't answering Hop. Allow Hop in System Settings, under Privacy & Security, Local Network.") }
        let options = RouterProfile.options(mac: m.routerMAC)
        if let r = m.router {
            Text(m.routerName ?? "Your router").font(.system(size: 15, weight: .bold)).fixedSize(horizontal: false, vertical: true)
            if !options.isEmpty {
                HStack { Text("Model on its label").font(.system(size: 13)).foregroundStyle(Color.soft); Spacer()
                    Picker("Model on its label", selection: Binding(get: { m.model }, set: { m.choose($0) })) { Text("Not chosen").tag(String?.none); ForEach(options) { Text($0.id).tag(String?.some($0.id)) } }.labelsHidden().fixedSize() }
            }
            VStack(spacing: 0) { Row(k: "Lag", v: msText(m.routerMs)); ForEach(m.profile?.facts ?? [], id: \.0) { Row(k: $0.0, v: $0.1) }; Row(k: "Settings page", v: r) }
            ForEach(m.profile?.advice ?? [], id: \.self) { Note($0) }
            if m.identity?.wps == true { Note("It advertises WPS pairing. Turn WPS off in the router's Wi-Fi settings if you don't use it.") }
            if m.profile == nil { Note(options.isEmpty ? "Hop has no detailed specs for this router. Everything else works as normal." : "Choose your model to see its specs. If it isn't listed, leave this as it is.") }
        } else { Note("Not connected to a router.") }
    }
    @ViewBuilder var internet: some View {
        let g = m.monthGB, t = m.traffic ?? Traffic()
        VStack(spacing: 0) {
            Row(k: "Total lag", v: msText(m.netMs)); Row(k: "Replies lost, last 30 sec", v: "\(Int(lossPercent(m.recent.map(\.net))))%")
            Row(k: "Downloading now", v: "\(mbps(t.down)) Mbps"); Row(k: "Uploading now", v: "\(mbps(t.up)) Mbps")
            Row(k: "Outages, last 7 days", v: "\(m.outages.filter { $0.start > Date().addingTimeInterval(-7 * 86400) }.count)")
            Row(k: "Data this month", v: String(format: "%.1f GB down, %.1f GB up", g.down, g.up))
        }
        Note("Data is this Mac's use, counted while Hop is open. Lag is measured to 1.1.1.1, run by Cloudflare.")
    }
}

/// Reports when the window opens and closes.
struct WindowWatch: NSViewRepresentable {
    let change: (Bool) -> Void
    final class V: NSView {
        var change: (Bool) -> Void = { _ in }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); let c = NotificationCenter.default; c.removeObserver(self)
            guard let w = window else { return }
            c.addObserver(self, selector: #selector(closed), name: NSWindow.willCloseNotification, object: w)
            for n in [NSWindow.didBecomeKeyNotification, NSWindow.didChangeOcclusionStateNotification] { c.addObserver(self, selector: #selector(shown), name: n, object: w) }
            shown() }
        @objc func closed() { report(false) }
        @objc func shown() { if window?.isVisible == true { report(true) } }
        private func report(_ on: Bool) { DispatchQueue.main.async { self.change(on) } }
    }
    func makeNSView(context: Context) -> V { let v = V(); v.change = change; return v }
    func updateNSView(_ v: V, context: Context) {}
}

struct LagChart: View, Equatable {
    let samples: [Sample]
    nonisolated static func == (a: LagChart, b: LagChart) -> Bool { a.samples.count == b.samples.count && a.samples.last?.id == b.samples.last?.id && a.samples.first?.id == b.samples.first?.id }
    @ViewState private var at: Date?
    var picked: Sample? { at.flatMap { a in samples.min { abs($0.time.timeIntervalSince(a)) < abs($1.time.timeIntervalSince(a)) } } }
    func word(_ p: PingResult) -> String { p.value.map { "\(Int($0.rounded())) ms" } ?? "no reply" }
    var body: some View {
        let top = max(100, (samples.flatMap { [$0.router.value, $0.net.value] }.compactMap { $0 }.max() ?? 0) * 1.1)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 18) { Text("Lag, last 3 minutes").font(wide(16)); Spacer(); Key(c: .white, t: "Router"); Key(c: .blue, t: "Internet"); Key(c: .pink, t: "No reply", dot: true) }
            Chart {
                ForEach(samples) { s in
                    if let v = s.net.value {
                        AreaMark(x: .value("Time", s.time), yStart: .value("Zero", 0), yEnd: .value("ms", v), series: .value("Hop", "Fill")).foregroundStyle(LinearGradient(colors: [Color.blue.opacity(0.4), .clear], startPoint: .top, endPoint: .bottom))
                        LineMark(x: .value("Time", s.time), y: .value("ms", v), series: .value("Hop", "Internet")).foregroundStyle(Color.blue).lineStyle(.init(lineWidth: 2.5)) }
                    if let v = s.router.value { LineMark(x: .value("Time", s.time), y: .value("ms", v), series: .value("Hop", "Router")).foregroundStyle(.white).lineStyle(.init(lineWidth: 2)) }
                    if s.net == .timeout { PointMark(x: .value("Time", s.time), y: .value("ms", top)).foregroundStyle(Color.pink).symbolSize(40) }
                }
                if let p = picked {
                    RuleMark(x: .value("Time", p.time)).foregroundStyle(.white.opacity(0.6)).lineStyle(.init(lineWidth: 1))
                        .annotation(position: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                            VStack(alignment: .leading, spacing: 2) { Text(p.time.formatted(date: .omitted, time: .standard)).foregroundStyle(Color.soft); Text("Router \(word(p.router))"); Text("Internet \(word(p.net))") }
                                .font(.system(size: 12, weight: .semibold)).padding(10).glass(RoundedRectangle(cornerRadius: 12), tint: Color.base.opacity(0.6)) } }
            }
            .chartXScale(domain: Date().addingTimeInterval(-180)...Date()).chartYScale(domain: 0...top)
            .chartXAxis { AxisMarks(values: .stride(by: .minute)) { _ in AxisValueLabel(format: .dateTime.hour().minute()).foregroundStyle(Color.soft) } }
            .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { v in AxisGridLine().foregroundStyle(Color.blue.opacity(0.3)); AxisValueLabel { if let n = v.as(Double.self) { Text("\(Int(n)) ms").foregroundStyle(Color.soft) } } } }
            .chartOverlay { c in GeometryReader { g in Color.clear.contentShape(Rectangle()).onContinuousHover { h in
                if case .active(let l) = h, let f = c.plotFrame { at = c.value(atX: l.x - g[f].origin.x, as: Date.self) } else { at = nil } } } }
            .frame(height: 170)
        }
    }
}
