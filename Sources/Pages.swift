import SwiftUI
import Charts
import UniformTypeIdentifiers

/// Asks where to save, then writes the text there. Returns a message only when it fails.
@MainActor func export(_ text: String, name: String, type: UTType) -> String? {
    let p = NSSavePanel(); p.nameFieldStringValue = name; p.allowedContentTypes = [type]
    guard p.runModal() == .OK, let u = p.url else { return nil }
    do { try text.write(to: u, atomically: true, encoding: .utf8); return nil } catch { return "The file couldn't be saved. \(error.localizedDescription)" }
}
struct PageHead<B: View>: View {
    let title: String, detail: String; @ViewBuilder var buttons: B
    var body: some View { HStack(alignment: .top, spacing: 12) { VStack(alignment: .leading, spacing: 6) { Text(title).font(wide(25)); Note(detail) }; Spacer(minLength: 0); buttons } }
}

struct HistoryPage: View {
    @ObservedObject var m: Monitor
    @AppStorage("plan") var plan = 0.0
    @ViewState var open: UUID?
    @ViewState private var clear = false
    @ViewState private var problem: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            PageHead(title: "History", detail: m.history.isEmpty ? "Your speed tests will appear here." : "\(m.history.count) test\(m.history.count == 1 ? "" : "s"), saved only on this Mac.") {
                Button("Clear") { clear = true }.buttonStyle(.quiet).disabled(m.history.isEmpty)
                    .confirmationDialog("Delete all saved tests?", isPresented: $clear) { Button("Delete all tests", role: .destructive) { m.clearHistory() }; Button("Cancel", role: .cancel) {} } message: { Text("This can't be undone. Export first if you want a copy.") }
                Button("Export CSV") { problem = export(csv(m.history), name: "Hop speed tests \(Monitor.day()).csv", type: .commaSeparatedText) }.buttonStyle(PillButton()).disabled(m.history.isEmpty)
            }
            if let problem { Label(problem, systemImage: "exclamationmark.triangle.fill").font(.system(size: 13)) }
            if !m.history.isEmpty {
                HStack(alignment: .top, spacing: 48) { trend.frame(maxWidth: .infinity); parts.frame(width: 280) }
                list
            }
        }.padding(32)
    }
    var trend: some View {
        let h = Array(m.history.prefix(30).reversed())
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 16) { Text("Last \(h.count) test\(h.count == 1 ? "" : "s")").font(wide(16)); Spacer(); Key(c: .blue, t: "Download"); Key(c: .white, t: "Upload") }
            Chart {
                ForEach(Array(h.enumerated()), id: \.offset) { i, s in
                    LineMark(x: .value("Test", i + 1), y: .value("Mbps", s.down), series: .value("Way", "Down")).foregroundStyle(Color.blue).lineStyle(.init(lineWidth: 2.5)).symbol { Circle().fill(Color.blue).frame(width: 7) }
                    LineMark(x: .value("Test", i + 1), y: .value("Mbps", s.up), series: .value("Way", "Up")).foregroundStyle(.white).lineStyle(.init(lineWidth: 2)).symbol { Circle().fill(.white).frame(width: 6) }
                }
                if plan > 0 { RuleMark(y: .value("Plan", plan)).foregroundStyle(Color.soft).lineStyle(.init(lineWidth: 1, dash: [5, 4])).annotation(position: .bottom, alignment: .trailing) { Text("Your plan").font(.system(size: 11)).foregroundStyle(Color.soft) } }
            }.chartXAxis(.hidden).chartXScale(domain: 0.5...Double(max(5, h.count)) + 0.5)
                .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { v in AxisGridLine().foregroundStyle(Color.blue.opacity(0.3)); AxisValueLabel { if let n = v.as(Double.self) { Text("\(Int(n)) Mbps").foregroundStyle(Color.soft) } } } }
                .frame(height: 180)
        }
    }
    var parts: some View {
        let p = byDaypart(m.history), best = p.map(\.down).max() ?? 1
        return VStack(alignment: .leading, spacing: 12) {
            Text("Download by time of day").font(wide(16))
            ForEach(p, id: \.name) { x in
                VStack(alignment: .leading, spacing: 5) {
                    HStack { Text(x.name).fontWeight(.semibold); Spacer(); Text("\(mbps(x.down)) Mbps").fontWeight(.bold) }.font(.system(size: 13))
                    GeometryReader { g in Capsule().fill(Color.blue.opacity(0.22)); Capsule().fill(Color.blue).frame(width: max(6, g.size.width * x.down / best)) }.frame(height: 7)
                }.accessibilityElement(children: .combine)
            }
            if p.count < 2 { Note("Turn on daily tests in Settings, or test at different times, to find your slow hours.") }
        }
    }
    var list: some View {
        VStack(spacing: 0) {
            line("Date", "Test", "Download", "Upload", "Lag, down", "Lag, up").font(.system(size: 12, weight: .bold)).foregroundStyle(Color.soft)
            LazyVStack(spacing: 0) {
                ForEach(m.history) { s in
                    Divider().overlay(Color.blue.opacity(0.35))
                    Button { open = open == s.id ? nil : s.id } label: {
                        line(s.date.formatted(date: .abbreviated, time: .shortened), s.deep == nil ? "Speed" : "Ultimate", mbps(s.down), mbps(s.up), msText(s.downNet), msText(s.upNet)).font(.system(size: 13, weight: .medium)).monospacedDigit().contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityHint("Shows details")
                    if open == s.id { detail(s) }
                }
            }
        }
    }
    func line(_ a: String, _ b: String, _ c: String, _ d: String, _ e: String, _ f: String) -> some View {
        HStack { Text(a).frame(maxWidth: .infinity, alignment: .leading); Text(b).frame(width: 80, alignment: .leading); ForEach(Array([c, d, e, f].enumerated()), id: \.offset) { Text($0.element).frame(width: 96, alignment: .trailing) } }.padding(.vertical, 10)
    }
    func detail(_ s: SpeedResult) -> some View {
        HStack(alignment: .top, spacing: 48) {
            VStack(spacing: 0) {
                Row(k: "Lag when idle", v: msText(s.idleNet)); Row(k: "Router lag, download", v: msText(s.downRouter)); Row(k: "Router lag, upload", v: msText(s.upRouter)); Row(k: "Data used", v: "\(Int(s.megabytes)) MB")
                if let d = s.deep { Row(k: "Lag variation", v: msText(d.jitter)); Row(k: "Replies lost", v: "\(Int(d.loss.rounded()))%"); Row(k: "Website lookup", v: msText(d.dns)); Row(k: "Both at once", v: "\(mbps(d.bothDown)) down, \(mbps(d.bothUp)) up") }
            }.frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 10) { let x = explain(s, plan: plan); if !x.isEmpty { Note(x) }; if s.deep != nil { RatingList(s: s) } }.frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.bottom, 16)
    }
}

struct OutagePage: View {
    @ObservedObject var m: Monitor
    @AppStorage("plan") var plan = 0.0
    @ViewState private var clear = false
    @ViewState private var copied = false
    @ViewState private var problem: String?
    var text: String { providerReport(history: m.history, outages: m.outages, plan: plan, router: m.profile?.name) }
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            PageHead(title: "Outages", detail: "Hop records each drop while it's open, and works out where it happened.") {
                Button("Clear") { clear = true }.buttonStyle(.quiet).disabled(m.outages.isEmpty)
                    .confirmationDialog("Delete the outage log?", isPresented: $clear) { Button("Delete log", role: .destructive) { m.clearOutages() }; Button("Cancel", role: .cancel) {} } message: { Text("This can't be undone.") }
            }
            if m.outages.isEmpty { Note("No outages so far. Keep Hop open, or let it open at login in Settings, so it doesn't miss any.") } else {
                LazyVStack(spacing: 0) { ForEach(m.outages) { o in
                    HStack(spacing: 12) {
                        Image(systemName: o.cause == Outage.internet ? "globe" : o.cause == Outage.router ? "wifi.router.fill" : "wifi.slash").frame(width: 24).foregroundStyle(o.end == nil ? Color.pink : .white)
                        Text(o.cause).fontWeight(.semibold); Spacer(); Text(o.start.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(Color.soft)
                        Text(o.end == nil ? "Still going" : o.seconds < 1 ? "Length unknown" : length(o.seconds)).fontWeight(.bold).frame(width: 120, alignment: .trailing)
                    }.font(.system(size: 13)).padding(.vertical, 11).accessibilityElement(children: .combine)
                    Divider().overlay(Color.blue.opacity(0.35)) } }
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack { VStack(alignment: .leading, spacing: 4) { Text("Report for your provider").font(wide(16)); Note("Your speeds, slow hours and outages from the last 30 days, ready to send.") }; Spacer()
                    Button("Save") { problem = export(text, name: "Internet report \(Monitor.day()).txt", type: .plainText) }.buttonStyle(.quiet)
                    Button(copied ? "Copied" : "Copy report") { NSPasteboard.general.clearContents(); copied = NSPasteboard.general.setString(text, forType: .string)
                        Task { try? await Task.sleep(nanoseconds: 2_000_000_000); copied = false } }.buttonStyle(PillButton()) }
                if let problem { Label(problem, systemImage: "exclamationmark.triangle.fill").font(.system(size: 13)) }
                Text(text).font(.system(size: 12, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(16).background(Color.blue.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
            }.padding(.top, 8)
        }.padding(32)
    }
}

struct SignalPage: View {
    @ObservedObject var m: Monitor
    @ViewState private var name = ""
    @Environment(\.accessibilityReduceMotion) var still
    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            PageHead(title: "Signal finder", detail: "Carry your Mac around. Wait a few seconds in each place, then save it to compare.") { EmptyView() }
            if let w = m.wifi {
                VStack(spacing: 14) {
                    tower(signalShare(w.rssi)).frame(height: 230).modifier(Tilt()).accessibilityHidden(true)
                    Text(signalWord(w.rssi)).font(wide(34, .heavy)); Text("\(w.rssi) dBm on \(w.band)").font(.system(size: 14)).foregroundStyle(Color.soft)
                    HStack { TextField("Place, such as Bedroom", text: $name).textFieldStyle(.plain).padding(.horizontal, 14).frame(width: 240, height: 38).background(Color.blue.opacity(0.2), in: Capsule(style: .circular)).overlay(Capsule(style: .circular).strokeBorder(Color.blue.opacity(0.7))).onSubmit(save)
                        Button("Save this place", action: save).buttonStyle(PillButton()).disabled(trimmed.isEmpty) }
                }.frame(maxWidth: .infinity)
            } else { Note("Connect to Wi-Fi to measure the signal.") }
            if !m.spots.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Saved places, strongest first").font(wide(16))
                    ForEach(m.spots.sorted { $0.rssi > $1.rssi }) { s in
                        HStack(spacing: 14) { Text(s.name).fontWeight(.semibold).lineLimit(1).frame(width: 160, alignment: .leading)
                            GeometryReader { g in Capsule().fill(Color.blue.opacity(0.22)); Capsule().fill(s.rssi < -72 ? Color.pink : .blue).frame(width: max(8, g.size.width * signalShare(s.rssi))) }.frame(height: 8)
                            Text("\(signalWord(s.rssi)), \(s.rssi) dBm").frame(width: 150, alignment: .trailing)
                            Button { m.removeSpot(s) } label: { Image(systemName: "xmark").frame(width: 24, height: 24).contentShape(Rectangle()) }.buttonStyle(.plain).foregroundStyle(Color.soft).accessibilityLabel("Remove \(s.name)")
                        }.font(.system(size: 13)) }
                }
            }
        }.padding(32)
    }
    var trimmed: String { name.trimmingCharacters(in: .whitespaces) }
    func save() { guard !trimmed.isEmpty else { return }; m.mark(trimmed); name = "" }
    /// Stacked 3D rings that light up from the bottom as the signal gets stronger.
    func tower(_ f: Double) -> some View {
        ZStack { ForEach(0..<9) { i in
            let on = Double(i) < (f * 9).rounded(), w = 110 + CGFloat(i) * 24
            ZStack { Ellipse().fill(on ? Color(hex: 0x1F56B0) : Color.blue.opacity(0.08)).offset(y: 8); Ellipse().fill(on ? Color.blue : Color.blue.opacity(0.14)); Ellipse().stroke(on ? .white.opacity(0.75) : Color.blue.opacity(0.35), lineWidth: 1.5) }
                .frame(width: w, height: w * 0.26).offset(y: 80 - CGFloat(i) * 21).animation(still ? nil : .spring(duration: 0.5).delay(Double(i) * 0.03), value: on) } }
    }
}

enum Author {
    static let name = "Vijay Raj CK"
    static let links: [(String, String)] = [("GitHub: vijayrajdev", "https://github.com/vijayrajdev")]
}
struct AuthorPage: View {
    @ViewState private var license = false
    var body: some View {
        VStack(alignment: .leading, spacing: 32) {
            HStack(spacing: 32) {
                Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(width: 150, height: 150).modifier(Tilt()).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Hop").font(wide(44, .heavy)); Text("See where your internet slows down.").font(.system(size: 16))
                    Note("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "2.0")") }
            }
            HStack(alignment: .top, spacing: 48) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Author").font(wide(18)); Text(Author.name).font(.system(size: 20, weight: .bold)); Note("Designed Hop for a new fibre line at home, to find out whether the Wi-Fi or the provider was slow.")
                    ForEach(Author.links, id: \.1) { l in if let u = URL(string: l.1) { Link(l.0, destination: u).font(.system(size: 14, weight: .bold)) } }
                }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 10) {
                    Text("Your privacy").font(wide(18)); Note("Hop has no account and no server. Tests, outages and places stay on this Mac.")
                    Note("It pings your router and Cloudflare (1.1.1.1) every few seconds. Speed tests use Apple's servers, through the networkQuality tool in macOS.")
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("License").font(wide(18)); Note("Hop is free and open source under the MIT License. You can use, change and share it, as long as you keep the copyright notice.")
                Button(license ? "Hide license" : "Read license") { license.toggle() }.buttonStyle(.quiet)
                if license { Text((Bundle.main.url(forResource: "LICENSE", withExtension: nil).flatMap { try? String(contentsOf: $0, encoding: .utf8) }) ?? "See the LICENSE file that comes with the source code.").font(.system(size: 12, design: .monospaced)).textSelection(.enabled) }
            }
        }.padding(32).frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsPanel: View {
    @ObservedObject var m: Monitor
    @AppStorage("plan") var plan = 0.0
    @AppStorage("notify") var notifyOn = false
    @AppStorage("daily") var daily = false
    @AppStorage("dailyHour") var hour = 20
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Settings").font(wide(16))
            HStack { Text("Your plan's speed"); Spacer(); TextField("Not set", value: Binding(get: { plan > 0 ? plan : nil }, set: { plan = max(0, $0 ?? 0) }), format: .number).textFieldStyle(.roundedBorder).frame(width: 74).multilineTextAlignment(.trailing).accessibilityLabel("Your plan's speed in Mbps"); Text("Mbps") }
            toggle("Notify me when something goes wrong", $notifyOn).onChange(of: notifyOn) { _, on in if on { m.enableNotifications() } }
            if let n = m.notifyNote { Note(n) }
            toggle("Run a speed test every day", $daily)
            if daily { HStack { Text("Time"); Spacer(); Picker("Time", selection: $hour) { ForEach(0..<24) { h in Text(Calendar.current.date(from: DateComponents(hour: h))!.formatted(date: .omitted, time: .shortened)).tag(h) } }.labelsHidden().fixedSize() }
                Note("Uses roughly \(expectedMB(ultimate: false, last: m.history.first)) MB a day. Hop must be open during that hour.") }
            toggle("Open Hop at login", Binding(get: { m.opensAtLogin }, set: { m.setOpenAtLogin($0) }))
            if let n = m.loginNote { Note(n) }
        }.font(.system(size: 13)).padding(20).frame(width: 330).tint(.blue)
    }
    func toggle(_ t: String, _ b: Binding<Bool>) -> some View { Toggle(isOn: b) { Text(t).frame(maxWidth: .infinity, alignment: .leading) }.toggleStyle(.switch) }
}
