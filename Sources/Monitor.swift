import Foundation
import SwiftUI
import UserNotifications
import ServiceManagement

@MainActor final class Monitor: ObservableObject {
    enum Phase: String { case idle, steady = "Checking lag and lost replies", dns = "Timing website lookups", down = "Testing download", up = "Testing upload", both = "Testing both directions at once" }
    @Published var samples: [Sample] = []
    @Published var wifi: WifiInfo?
    @Published var router: String?
    @Published var routerMAC: String?
    @Published var identity: RouterIdentity?
    @Published var model: String?                      // chosen by the owner, saved for each router
    var profile: RouterProfile? { RouterProfile.chosen(model, mac: routerMAC) }
    var routerName: String? { profile?.name ?? identity?.name ?? RouterProfile.options(mac: routerMAC).first.map { "\($0.maker) router" } }
    @Published var verdict = Verdict(level: .checking, title: "Checking your connection", detail: "This takes about 10 seconds.")
    @Published var phase = Phase.idle
    @Published var history: [SpeedResult] = []
    @Published var testError: String?
    @Published var traffic: Traffic?
    @Published var trafficLog: [Traffic] = []          // recent live speeds, oldest first
    @Published var trace: [Traffic] = []               // live speeds during the current test
    @Published var partDown: Double?                   // finished part of the current test
    @Published var steps: [Phase] = []
    @Published var outages: [Outage] = []
    @Published var spots: [Spot] = []
    private(set) var dataUse: [String: [Double]] = [:]   // "2026-12-28": [bytes down, bytes up]. Changes show with the next live speed.
    @Published var onscreen = true { didSet { if onscreen && !oldValue { lastRead = .distantPast } } }   // the main window is open
    @Published var loginNote: String?
    @Published var call: CallCheck?
    @Published var calling = false                     // the current test is a call check
    @Published var apps: [AppUse]?                     // nil until the first reading
    @Published var appsFailed = false
    @Published var devices: [Device] = []
    @Published var scanning = false
    @Published var scanned: Date?
    @Published var scanNote: String?
    var network: String? { routerMAC ?? router }
    var here: [Device] { devices.filter { $0.network == network } }
    private var tracker = OutageTracker()
    private var lastUseSave = Date()
    @Published var notifyNote: String?
    private var phaseSamples: [Sample] = []
    private var current: Process?
    private var lastNotified: [String: Date] = [:]
    private var pendingWarn = 0
    private var lastRead = Date.distantPast
    private var tries = 0, nextTry = Date.distantPast
    private var cancelled = false
    private var quietUntil = Date.distantPast
    private let live: Bool
    private var awake: NSObjectProtocol?
    private static let folder: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Hop")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d }()
    private static func load<T: Decodable>(_ name: String, _ empty: T) -> T {
        let url = folder.appendingPathComponent(name)
        guard let d = try? Data(contentsOf: url) else { return empty }
        if let v = try? JSONDecoder().decode(T.self, from: d) { return v }
        // Keep a file that can't be read instead of overwriting it.
        try? FileManager.default.moveItem(at: url, to: folder.appendingPathComponent("\(name).unreadable-\(Int(Date().timeIntervalSince1970))"))
        return empty }
    private func save<T: Encodable>(_ v: T, _ name: String) {
        guard live else { return }
        try? JSONEncoder().encode(v).write(to: Self.folder.appendingPathComponent(name), options: .atomic) }

    init(live: Bool = true) {
        self.live = live
        guard live else { return }
        signal(SIGPIPE, SIG_IGN)   // macOS closes sockets when Local Network access is refused
        history = Self.load("history.json", []); outages = Self.load("outages.json", []); spots = Self.load("spots.json", []); dataUse = Self.load("data.json", [:]); devices = Self.load("devices.json", [])
        if UserDefaults.standard.bool(forKey: "widget") { Task { DesktopWidget.shared.set(true, self) } }
        for i in outages.indices where outages[i].end == nil { outages[i].end = outages[i].start }   // Hop quit during it, so the length is unknown
        // Without this, macOS slows Hop down when its window is closed, and outages would be missed. The Mac can still sleep.
        awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Watching the connection")
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.current?.terminate(); if let s = self { s.save(s.dataUse, "data.json") } } }
        Task { await loop() }
        Task { await trafficLoop() }
    }

    var recent: [Sample] { samples.suffix(15).filter { $0.time > Date().addingTimeInterval(-40) } }
    var routerMs: Double? { median(recent.compactMap(\.router.value)) }
    var netMs: Double? { median(recent.compactMap(\.net.value)) }
    var routerBlocked: Bool { recent.count >= 5 && routerMs == nil && netMs != nil }

    /// Hop stays open without its window only when the owner asked for that in Settings.
    func windowChanged(_ open: Bool) {
        if open != onscreen { onscreen = open }
        if !open, !UserDefaults.standard.bool(forKey: "background") { NSApp.terminate(nil) } }

    private func loop() async {
        while !Task.isCancelled {
            let g = await Self.background { currentRouter() }
            meet(g?.ip, g?.mac)
            if Date().timeIntervalSince(lastRead) >= (onscreen ? 2 : 15) {
                lastRead = Date()
                let w = await Self.background { readWifi() }
                if w != wifi { wifi = w }
            }
            if let g = router {
                async let r = Self.background { ping(g) }
                async let n = Self.background { ping("1.1.1.1") }
                let s = Sample(time: Date(), router: await r, net: await n)
                // Skip readings taken while a finished test was still draining.
                if s.time > quietUntil { samples = samples.filter { $0.time > Date().addingTimeInterval(-180) } + [s] }
                if phase != .idle { phaseSamples.append(s) }
            }
            if phase == .idle && Date() > quietUntil { judge(); watchOutage(); weekly(); watchDevices(); await dailyTest() } else { tracker.skip(at: Date()) }
            try? await Task.sleep(nanoseconds: phase != .idle ? 300_000_000 : onscreen ? 2_000_000_000 : 4_000_000_000)
        }
    }

    /// Notices a new router, even when it uses the same address as the last one, and forgets everything about the old one.
    func meet(_ ip: String?, _ mac: String?) {
        let changed = ip != router || (mac != nil && routerMAC != nil && mac != routerMAC)
        if changed { router = ip; routerMAC = nil; model = nil; identity = nil; samples = []; scanned = nil; scanNote = nil; call = nil; tries = 0; nextTry = Date() }
        if let mac, mac != routerMAC { routerMAC = mac; model = (UserDefaults.standard.dictionary(forKey: "models") as? [String: String])?[mac] }
        guard live, let ip, identity == nil, tries < 4, Date() >= nextTry else { return }
        tries += 1; nextTry = Date().addingTimeInterval(20)
        Task { let i = await Self.background { identify(ip) }; if router == ip, routerMAC == mac || mac == nil { identity = i } }
    }
    func choose(_ id: String?) {
        model = id
        guard live, let mac = routerMAC else { return }
        var d = (UserDefaults.standard.dictionary(forKey: "models") as? [String: String]) ?? [:]
        d[mac] = id; UserDefaults.standard.set(d, forKey: "models")
    }

    /// Live speed for the menu bar. It only reads counters, so it uses no data.
    private func trafficLoop() async {
        var last: (name: String, received: UInt64, sent: UInt64)?
        var at = DispatchTime.now().uptimeNanoseconds
        while !Task.isCancelled {
            let now = await Self.background { trafficCounters() }
            let t = DispatchTime.now().uptimeNanoseconds
            if let a = last, let b = now, a.name == b.name {
                traffic = rate(from: (a.received, a.sent), to: (b.received, b.sent), seconds: Double(t - at) / 1e9)
                if b.received >= a.received, b.sent >= a.sent { count(b.received - a.received, b.sent - a.sent) }
                if let x = traffic { trafficLog = trafficLog.suffix(39) + [x]; if phase != .idle { trace.append(x) } }
            } else { traffic = nil }
            last = now; at = t
            // Check more often during a test, so its dials move in real time.
            for _ in 0..<4 { try? await Task.sleep(nanoseconds: 500_000_000); if phase != .idle { break } }
        }
    }

    private func watchOutage() {
        var cause: String?
        if router == nil { cause = Outage.wifi }
        else if let s = samples.last, s.net != .blocked, s.net.value == nil { cause = s.router == .timeout ? Outage.router : Outage.internet }
        guard let o = tracker.note(cause, at: Date()) else { return }
        if let i = outages.firstIndex(where: { $0.id == o.id }) { outages[i] = o } else { outages.insert(o, at: 0) }
        outages = Array(outages.prefix(1000)); save(outages, "outages.json")
    }
    func clearOutages() { outages = []; save(outages, "outages.json") }

    private func dailyTest() async {
        let d = UserDefaults.standard
        guard d.bool(forKey: "daily"), router != nil, netMs != nil, dailyDue(now: Date(), hour: d.object(forKey: "dailyHour") as? Int ?? 20, last: d.object(forKey: "dailyLast") as? Date) else { return }
        d.set(Date(), forKey: "dailyLast"); startTest()
    }

    static func day(_ d: Date = Date()) -> String { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f.string(from: d) }
    private func count(_ down: UInt64, _ up: UInt64) {
        let k = Self.day(), v = dataUse[k] ?? [0, 0]
        dataUse[k] = [v[0] + Double(down), v[1] + Double(up)]
        if Date().timeIntervalSince(lastUseSave) > 60 { lastUseSave = Date(); save(dataUse, "data.json"); checkLimit() }
    }
    private func checkLimit() {
        let d = UserDefaults.standard, limit = d.double(forKey: "limit"), g = monthGB, stage = limitStage(used: g.down + g.up, limit: limit)
        let key = "\(Self.day().prefix(7)) \(limit) \(stage)"
        guard stage > 0, d.string(forKey: "limitSent") != key else { return }
        d.set(key, forKey: "limitSent")
        post(stage == 100 ? "You've reached your data limit" : "You've used 80% of your data limit", "\(String(format: "%.1f", g.down + g.up)) GB of \(limit.formatted()) GB this month, counted while Hop was open.")
    }

    private func weekly() {
        let d = UserDefaults.standard, now = Date()
        guard d.bool(forKey: "weekly") else { return }
        guard let last = d.object(forKey: "weeklySent") as? Date else { d.set(now, forKey: "weeklySent"); return }
        guard now.timeIntervalSince(last) >= 7 * 86400 else { return }
        d.set(now, forKey: "weeklySent")
        post("Your internet this week", weekText(week(endingAt: now, history: history, outages: outages), before: week(endingAt: now.addingTimeInterval(-7 * 86400), history: history, outages: outages)))
    }

    /// Networks the owner asked Hop to watch. Hop never scans any other network by itself.
    var watched: Bool { network.map { (UserDefaults.standard.stringArray(forKey: "watched") ?? []).contains($0) } ?? false }
    func setWatched(_ on: Bool) {
        guard let n = network else { return }
        var l = (UserDefaults.standard.stringArray(forKey: "watched") ?? []).filter { $0 != n }; if on { l.append(n); askToNotify { _ in } }
        UserDefaults.standard.set(l, forKey: "watched"); objectWillChange.send() }
    private func watchDevices() { if watched, routerMAC != nil, !scanning, Date().timeIntervalSince(scanned ?? .distantPast) > 300 { Task { await scan() } } }
    func scan() async {
        guard !scanning, let r = router, let n = network else { return }
        scanning = true; defer { scanning = false }
        let found = await Self.background { scanNetwork(router: r) }
        guard n == network else { return }                 // the Mac moved to another network meanwhile
        scanned = Date()
        guard let found else { scanNote = "This network can't be scanned."; return }
        scanNote = found.isEmpty ? "Nothing answered. Some networks hide devices from each other. Also check that Hop is on in System Settings, under Privacy & Security, Local Network." : nil
        let x = merge(devices, found, network: n, now: Date()); devices = x.all; save(devices, "devices.json")
        if watched, let f = x.new.first { post(x.new.count == 1 ? "New device on your Wi-Fi" : "\(x.new.count) new devices on your Wi-Fi", x.new.count == 1 ? "\(f.title) joined at \(f.ip)." : x.new.map(\.title).joined(separator: ", ")) }
    }
    func rename(_ d: Device, _ name: String) { guard let i = devices.firstIndex(where: { $0.id == d.id && $0.network == d.network }) else { return }
        let t = name.trimmingCharacters(in: .whitespaces); devices[i].label = t.isEmpty ? nil : t; devices[i].isNew = false; save(devices, "devices.json") }
    func forget(_ d: Device) { devices.removeAll { $0.id == d.id && $0.network == d.network }; save(devices, "devices.json") }

    /// Runs while the Usage page is open, and stops with it.
    func watchApps() async {
        apps = nil; var total: [String: Double] = [:]
        while !Task.isCancelled {
            let now = await Self.background { appTraffic() }
            guard !Task.isCancelled else { return }
            appsFailed = now == nil
            if let now {
                for x in now { total[x.id, default: 0] += x.total }
                let old = (apps ?? []).filter { a in !now.contains { $0.id == a.id } }.map { a -> AppUse in var b = a; b.down = 0; b.up = 0; return b }
                apps = (now + old).map { a in var b = a; b.total = total[a.id] ?? 0; return b }.sorted { ($0.down + $0.up, $0.total) > ($1.down + $1.up, $1.total) } }
            try? await Task.sleep(nanoseconds: now == nil ? 5_000_000_000 : 500_000_000)
        }
    }
    /// Data used this calendar month while Hop was open, in GB.
    var monthGB: (down: Double, up: Double) {
        let m = dataUse.filter { $0.key.hasPrefix(Self.day().prefix(7)) }.values
        return (m.reduce(0) { $0 + $1[0] } / 1e9, m.reduce(0) { $0 + $1[1] } / 1e9) }

    func mark(_ name: String) { guard let w = wifi else { return }; spots.append(Spot(name: name, rssi: w.rssi)); save(spots, "spots.json") }
    func removeSpot(_ s: Spot) { spots.removeAll { $0.id == s.id }; save(spots, "spots.json") }

    var opensAtLogin: Bool { SMAppService.mainApp.status == .enabled }
    func setOpenAtLogin(_ on: Bool) {
        do { if on { try SMAppService.mainApp.register(); UserDefaults.standard.set(true, forKey: "background") } else { try SMAppService.mainApp.unregister() }; loginNote = nil }
        catch { loginNote = "macOS didn't allow this. Move Hop to Applications, then try again." }
        objectWillChange.send() }

    private func judge() {
        let v = liveVerdict(online: router != nil, wifi: wifi, recent: recent)
        // A warning must hold for three checks in a row, so one bad moment doesn't raise it.
        if v.level == .warn { pendingWarn += 1; if pendingWarn < 3 { return } } else { pendingWarn = 0 }
        if v != verdict { verdict = v; if v.level == .warn { notify(v) } }
    }

    private func notify(_ v: Verdict) {
        guard UserDefaults.standard.bool(forKey: "notify"), Date().timeIntervalSince(lastNotified[v.title] ?? .distantPast) > 600 else { return }
        lastNotified[v.title] = Date(); post(v.title, v.detail)
    }
    private func post(_ title: String, _ body: String) {
        guard live else { return }
        let c = UNMutableNotificationContent(); c.title = title; c.body = body
        UNUserNotificationCenter.current().add(.init(identifier: title, content: c, trigger: nil))
    }

    func enableNotifications(_ key: String = "notify") { askToNotify { if !$0 { UserDefaults.standard.set(false, forKey: key) } } }
    func askToNotify(_ done: @escaping @MainActor (Bool) -> Void) {
        guard live else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { ok, _ in
            Task { @MainActor in self.notifyNote = ok ? nil : "Allow Hop in System Settings, under Notifications."; done(ok) } }
    }

    func startTest(ultimate: Bool = false) { guard phase == .idle else { return }; Task { await runTest(ultimate: ultimate) } }
    func cancelTest() { cancelled = true; current?.terminate() }

    func startCall() { guard phase == .idle else { return }; Task { await runCall() } }
    /// About 15 seconds: steady lag first, then a short burst each way. The bursts can read low, but only need to prove there's room for a call.
    func runCall() async {
        guard router != nil else { testError = "Connect to a network first."; return }
        testError = nil; cancelled = false; trace = []; partDown = nil; call = nil; calling = true; steps = [.steady, .down, .up]
        defer { phase = .idle; calling = false; current = nil; samples = []; quietUntil = Date().addingTimeInterval(3) }
        phaseSamples = []; phase = .steady
        for _ in 0..<12 where !cancelled { try? await Task.sleep(nanoseconds: 500_000_000) }
        let n = phaseSamples.map(\.net), v = n.compactMap(\.value)
        phaseSamples = []; phase = .down
        guard !cancelled, let d = await quality(["-u"], seconds: 4), !cancelled, let down = d["dl_throughput"] as? Double else { testError = cancelled ? nil : "The call check didn't finish. Try again."; return }
        partDown = down / 1e6; phaseSamples = []; phase = .up
        guard let u = await quality(["-d"], seconds: 4), !cancelled, let up = u["ul_throughput"] as? Double else { testError = cancelled ? nil : "The call check didn't finish. Try again."; return }
        call = callCheck(down: down / 1e6, up: up / 1e6, lag: median(v), jitter: jitter(v), loss: lossPercent(n), uploadLag: median(phaseSamples.compactMap(\.net.value)))
    }

    func runTest(ultimate: Bool = false) async {
        guard router != nil else { testError = "Connect to a network first."; return }
        testError = nil; cancelled = false; trace = []; partDown = nil
        steps = ultimate ? [.steady, .dns, .down, .up, .both] : [.down, .up]
        var idleR = routerMs, idleN = netMs, bytes = 0.0, jit: Double?, loss = 0.0, dns: Double?
        defer { phase = .idle; current = nil; samples = []; quietUntil = Date().addingTimeInterval(3) }
        func fail() { testError = cancelled ? nil : "The test didn't finish. Try again." }
        func enter(_ p: Phase) { phaseSamples = []; phase = p }
        func lag(_ k: KeyPath<Sample, PingResult>) -> Double? { median(phaseSamples.compactMap { $0[keyPath: k].value }) }

        if ultimate {
            enter(.steady)
            for _ in 0..<24 where !cancelled { try? await Task.sleep(nanoseconds: 500_000_000) }
            let n = phaseSamples.map(\.net)
            idleR = lag(\.router); idleN = lag(\.net); jit = jitter(n.compactMap(\.value)); loss = lossPercent(n)
            enter(.dns)
            if !cancelled { dns = await Self.background { lookupTime() } }
        }
        enter(.down)
        guard !cancelled, let d = await quality(["-u"]), !cancelled, let down = d["dl_throughput"] as? Double else { return fail() }
        partDown = down / 1e6; bytes += d["dl_bytes_transferred"] as? Double ?? 0
        let downR = lag(\.router), downN = lag(\.net)
        enter(.up)
        guard let u = await quality(["-d"]), !cancelled, let up = u["ul_throughput"] as? Double else { return fail() }
        bytes += u["ul_bytes_transferred"] as? Double ?? 0
        let upR = lag(\.router), upN = lag(\.net)
        var deep: Deep?
        if ultimate {
            enter(.both)
            guard let b = await quality([]), !cancelled, let bd = b["dl_throughput"] as? Double, let bu = b["ul_throughput"] as? Double else { return fail() }
            bytes += (b["dl_bytes_transferred"] as? Double ?? 0) + (b["ul_bytes_transferred"] as? Double ?? 0)
            deep = Deep(jitter: jit, loss: loss, dns: dns, bothDown: bd / 1e6, bothUp: bu / 1e6, bothNet: lag(\.net))
        }
        history.insert(SpeedResult(date: Date(), down: down / 1e6, up: up / 1e6, idleRouter: idleR, idleNet: idleN,
            downRouter: downR, downNet: downN, upRouter: upR, upNet: upN, megabytes: bytes / 1e6, deep: deep), at: 0)
        history = Array(history.prefix(1000)); save()
    }
    private func save() { save(history, "history.json") }
    func clearHistory() { history = []; save() }

    private func quality(_ flags: [String], seconds: Int = 20) async -> [String: Any]? {
        let data = await Self.background { run("/usr/bin/networkQuality", flags + ["-c", "-M", "\(seconds)"]) { p in
            Task { @MainActor in self.current = p } } }
        return data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    nonisolated static func background<T>(_ f: @escaping () -> T) async -> T {
        await withCheckedContinuation { c in DispatchQueue.global(qos: .userInitiated).async { c.resume(returning: f()) } }
    }
}

/// The owner's setting decides whether Hop stays open without its window, not the macOS default.
final class KeepOpen: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { !UserDefaults.standard.bool(forKey: "background") }
}
