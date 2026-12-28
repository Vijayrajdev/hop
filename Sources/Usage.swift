import SwiftUI

func size(_ bytes: Double) -> String { bytes >= 1e9 ? String(format: "%.1f GB", bytes / 1e9) : bytes >= 1e6 ? "\(Int((bytes / 1e6).rounded())) MB" : "\(Int((bytes / 1e3).rounded(.up))) KB" }

/// Which apps are using the internet, and how much data the month has used.
struct UsagePage: View {
    @ObservedObject var m: Monitor
    @AppStorage("limit") var limit = 0.0
    @Environment(\.accessibilityReduceMotion) var still
    var body: some View {
        VStack(alignment: .leading, spacing: 32) {
            PageHead(title: "Usage", detail: "See which apps are using your internet right now.") { EmptyView() }
            month
            VStack(alignment: .leading, spacing: 4) {
                HStack { Text("Apps on this Mac").font(wide(16)); Spacer(); Key(c: .blue, t: "Download"); Key(c: .white, t: "Upload") }.padding(.bottom, 8)
                if let a = m.apps {
                    let top = max(1, a.map { max($0.down, $0.up) }.max() ?? 1)
                    if a.isEmpty { Note("No app is using the internet right now.") }
                    ForEach(a.prefix(12)) { x in row(x, top).transition(.opacity); Divider().overlay(Color.blue.opacity(0.35)) }
                    if !a.isEmpty { Note("Updates every few seconds. Totals start when you open this page, and include traffic inside your home network.").padding(.top, 10) }
                } else if m.appsFailed { Note("macOS didn't share app traffic. Hop will keep trying.") } else { HStack(spacing: 10) { ProgressView().controlSize(.small); Note("Measuring for a few seconds") } }
            }.animation(still ? nil : .easeOut(duration: 0.3), value: m.apps)
        }.padding(32).task { await m.watchApps() }
    }
    var month: some View {
        let g = m.monthGB, used = g.down + g.up, stage = limitStage(used: used, limit: limit)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) { Text("This month").font(wide(16)); Spacer()
                Text(limit > 0 ? "\(String(format: "%.1f", used)) of \(limit.formatted()) GB" : "\(String(format: "%.1f", used)) GB").font(.system(size: 15, weight: .bold)).monospacedDigit() }
            if limit > 0 { GeometryReader { r in Capsule().fill(Color.blue.opacity(0.22)); Capsule().fill(stage > 0 ? Color.pink : .blue).frame(width: max(9, r.size.width * min(1, used / limit))) }.frame(height: 9).accessibilityHidden(true) }
            Note((stage == 100 ? "You've reached your limit. " : stage == 80 ? "You're close to your limit. " : "") + "\(String(format: "%.1f", g.down)) GB down and \(String(format: "%.1f", g.up)) GB up, counted on this Mac while Hop is open." + (limit > 0 ? "" : " Set a monthly limit in Settings to get a warning."))
        }
    }
    func row(_ x: AppUse, _ top: Double) -> some View {
        HStack(spacing: 14) {
            Group { if let p = x.path { Image(nsImage: NSWorkspace.shared.icon(forFile: p)).resizable() } else { Image(systemName: "gearshape.2.fill").font(.system(size: 14)).foregroundStyle(Color.soft) } }.frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) { Text(x.name).fontWeight(.semibold).lineLimit(1); Text("\(size(x.total)) so far").font(.system(size: 11)).foregroundStyle(Color.soft) }.frame(width: 230, alignment: .leading)
            VStack(spacing: 4) { bar(x.down / top, .blue); bar(x.up / top, .white) }
            VStack(alignment: .trailing, spacing: 1) { Text("↓ \(speed(x.down))"); Text("↑ \(speed(x.up))").foregroundStyle(Color.soft) }.fontWeight(.semibold).monospacedDigit().frame(width: 96, alignment: .trailing)
        }.font(.system(size: 13)).padding(.vertical, 8).accessibilityElement(children: .combine)
    }
    func speed(_ v: Double) -> String { v == 0 ? "0 Mbps" : v < 0.1 ? "<0.1 Mbps" : "\(mbps(v)) Mbps" }
    func bar(_ f: Double, _ c: Color) -> some View { GeometryReader { g in Capsule().fill(c.opacity(0.14)); Capsule().fill(c).frame(width: f > 0 ? max(5, g.size.width * min(1, f)) : 0) }.frame(height: 5) }
}

/// Everything connected to the same network.
struct DevicesPage: View {
    @ObservedObject var m: Monitor
    @ViewState private var editing: String?
    @ViewState private var text = ""
    @FocusState private var focus: Bool
    var body: some View {
        let list = m.here.sorted { ($0.isNew ? 1 : 0, $0.last) > ($1.isNew ? 1 : 0, $1.last) }
        VStack(alignment: .leading, spacing: 24) {
            PageHead(title: "Devices", detail: m.scanning ? "Looking around your network" : m.scanned.map { "Last scan at \($0.formatted(date: .omitted, time: .shortened))." } ?? "See what's connected to your Wi-Fi. Scan only networks you own or may check.") {
                if m.scanning { ProgressView().controlSize(.small).frame(height: 38) }
                Button("Scan now") { Task { await m.scan() } }.buttonStyle(PillButton()).disabled(m.scanning || m.router == nil)
            }
            Toggle(isOn: Binding(get: { m.watched }, set: { m.setWatched($0) })) { VStack(alignment: .leading, spacing: 3) { Text("Tell me when a new device joins this network").fontWeight(.semibold); Note("Hop scans every 5 minutes while it's open. This applies to this network only.") } }
                .toggleStyle(.switch).font(.system(size: 13)).disabled(m.routerMAC == nil)
            if m.watched, let n = m.notifyNote { Note(n) }
            if let n = m.scanNote { Note(n) }
            VStack(spacing: 0) {
                row("laptopcomputer", "This Mac", ownAddress()?.ip ?? "Not connected", "Connected now", .white) { EmptyView() }
                ForEach(list) { d in Divider().overlay(Color.blue.opacity(0.35)); device(d) }
            }
            if !list.isEmpty { Note("Don't recognise something? It may be a phone, TV or plug you own. Switch it off, wait a few minutes and scan again to see if it goes. If it isn't yours, change your Wi-Fi password. Sleeping devices don't always answer, so one scan can miss some.") }
        }.padding(32)
    }
    @ViewBuilder func device(_ d: Device) -> some View {
        let isRouter = d.ip == m.router, on = m.scanned.map { d.last >= $0.addingTimeInterval(-5) } ?? false
        let detail = d.ip + (isRouter ? "" : d.name == nil && d.hidesAddress ? ", probably a phone, tablet or computer" : "") + (d.label != nil && d.name != nil ? ", \(d.name!)" : "")
        row(isRouter ? "wifi.router.fill" : deviceIcon(d), isRouter && d.label == nil ? m.routerName ?? "Router" : d.title, detail, d.isNew ? "New" : on ? "Connected now" : "Seen \(d.last.formatted(.relative(presentation: .named)))", d.isNew ? .pink : on ? .white : .soft) {
            Menu { Button("Rename") { text = d.label ?? d.name ?? ""; editing = d.id }
                if d.isNew { Button("I know this device") { m.rename(d, d.label ?? "") } }
                Button("Forget") { m.forget(d) } } label: { Image(systemName: "ellipsis").frame(width: 28, height: 28).contentShape(Rectangle()) }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Options for \(d.title)")
        }
        if editing == d.id {
            HStack { TextField("Name, such as Living room TV", text: $text).textFieldStyle(.plain).focused($focus).padding(.horizontal, 14).frame(width: 260, height: 38).background(Color.blue.opacity(0.2), in: Capsule()).overlay(Capsule().strokeBorder(Color.blue.opacity(0.7))).onSubmit { done(d) }.onAppear { focus = true }
                Button("Save") { done(d) }.buttonStyle(PillButton()); Button("Cancel") { editing = nil }.buttonStyle(.quiet); Spacer() }.padding(.leading, 40).padding(.bottom, 12) }
    }
    func done(_ d: Device) { m.rename(d, text); editing = nil }
    func row<B: View>(_ icon: String, _ name: String, _ detail: String, _ state: String, _ c: Color, @ViewBuilder _ menu: () -> B) -> some View {
        HStack(spacing: 14) { Image(systemName: icon).font(.system(size: 15)).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) { Text(name).fontWeight(.semibold).lineLimit(1); Text(detail).font(.system(size: 12)).foregroundStyle(Color.soft) }
            Spacer()
            if state == "New" { Text(state).fontWeight(.bold).padding(.horizontal, 10).padding(.vertical, 3).background(Color.pink, in: Capsule()) } else { Text(state).foregroundStyle(c) }
            menu().frame(width: 28) }.font(.system(size: 13)).padding(.vertical, 10) }
}

/// The last seven days against the seven before them.
struct WeekPanel: View {
    @ObservedObject var m: Monitor
    var body: some View {
        let now = Date(), w = week(endingAt: now, history: m.history, outages: m.outages), b = week(endingAt: now.addingTimeInterval(-7 * 86400), history: m.history, outages: m.outages)
        VStack(alignment: .leading, spacing: 14) {
            Text("Last 7 days").font(wide(16))
            HStack(alignment: .top, spacing: 24) {
                cell("Typical download", w.down.map { "\(mbps($0)) Mbps" } ?? "No tests", change(w.down, b.down) ?? "Nothing to compare yet")
                cell("Typical upload", w.up.map { "\(mbps($0)) Mbps" } ?? "No tests", change(w.up, b.up) ?? "Nothing to compare yet")
                cell("Outages", "\(w.outages)", w.outages == 0 ? "\(b.outages) the week before" : "\(length(w.downtime)) in total, \(b.outages) the week before")
                cell("Slowest time", w.slowest ?? "Not known yet", w.slowest == nil ? "Test at different times of day" : "By typical download")
            }
        }
    }
    func cell(_ k: String, _ v: String, _ d: String) -> some View {
        VStack(alignment: .leading, spacing: 4) { Text(k).font(.system(size: 12)).foregroundStyle(Color.soft); Text(v).font(wide(19)).lineLimit(1).minimumScaleFactor(0.7); Text(d).font(.system(size: 12)).foregroundStyle(Color.soft).fixedSize(horizontal: false, vertical: true) }
            .frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine) }
}

struct CallCard: View {
    let c: CallCheck; let close: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: c.grade == .good ? "video.fill" : c.grade == .fair ? "video.badge.ellipsis" : "video.slash.fill").font(.system(size: 20)).foregroundStyle(c.grade == .poor ? Color.pink : .white).frame(width: 30)
            VStack(alignment: .leading, spacing: 4) { Text(c.title).font(.system(size: 15, weight: .bold)); Note(c.why) }
            Spacer(minLength: 12)
            Text(c.date.formatted(date: .omitted, time: .shortened)).font(.system(size: 12)).foregroundStyle(Color.soft)
            Button(action: close) { Image(systemName: "xmark").frame(width: 22, height: 22).contentShape(Rectangle()) }.buttonStyle(.plain).foregroundStyle(Color.soft).accessibilityLabel("Close")
        }.padding(16).background(Color.blue.opacity(0.18), in: RoundedRectangle(cornerRadius: 16))
    }
}
