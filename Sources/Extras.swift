import Foundation

struct Outage: Codable, Identifiable, Equatable {
    var id = UUID()
    var start: Date
    var end: Date?
    var cause: String
    static let internet = "Internet down, router fine", router = "Router not answering", wifi = "Not connected to a network"
    var seconds: Double { (end ?? Date()).timeIntervalSince(start) }
}

/// Turns single checks into outages. Three misses in a row open one, and the first reply closes it.
struct OutageTracker {
    private(set) var open: Outage?
    private var misses = 0, firstMiss = Date(), last: Date?, quiet = Date.distantPast
    /// Call during speed tests, when missed replies are expected.
    mutating func skip(at t: Date) { last = t; misses = 0 }
    /// Returns an outage when it opens or closes.
    mutating func note(_ cause: String?, at t: Date) -> Outage? {
        defer { last = t }
        if let l = last, t.timeIntervalSince(l) > 15 {     // the Mac slept, so give Wi-Fi time to reconnect
            misses = 0; quiet = t.addingTimeInterval(20)
            if var o = open { o.end = l; open = nil; return o } }
        guard t >= quiet else { return nil }
        guard let cause else { misses = 0
            if var o = open { o.end = t; open = nil; return o }
            return nil }
        if misses == 0 { firstMiss = t }
        misses += 1
        if open == nil, misses >= 3 { open = Outage(start: firstMiss, cause: cause); return open }
        return nil
    }
}

func length(_ s: Double) -> String {
    let n = Int(s.rounded())
    return n < 60 ? "\(n) sec" : n < 3600 ? "\(n / 60) min \(n % 60) sec" : "\(n / 3600) hr \(n % 3600 / 60) min" }

func dailyDue(now: Date, hour: Int, last: Date?, cal: Calendar = .current) -> Bool {
    cal.component(.hour, from: now) == hour && !(last.map { cal.isDate($0, inSameDayAs: now) } ?? false) }

/// Typical download speed for each part of the day that has tests.
func byDaypart(_ h: [SpeedResult], cal: Calendar = .current) -> [(name: String, down: Double, count: Int)] {
    [("Night", 0..<6), ("Morning", 6..<12), ("Afternoon", 12..<18), ("Evening", 18..<24)].compactMap { name, hours in
        let v = h.filter { hours.contains(cal.component(.hour, from: $0.date)) }.map(\.down)
        return median(v).map { (name, $0, v.count) } } }

struct Spot: Codable, Identifiable, Equatable { var id = UUID(); var name: String; var rssi: Int }
func signalWord(_ r: Int) -> String { r >= -55 ? "Excellent" : r >= -67 ? "Good" : r >= -72 ? "Fair" : "Weak" }
/// Signal as a share of the useful range, from -90 dBm (unusable) to -40 dBm (next to the router).
func signalShare(_ r: Int) -> Double { min(1, max(0, Double(r + 90) / 50)) }

/// Plain-text summary to paste into a message to the internet provider.
func providerReport(history: [SpeedResult], outages: [Outage], plan: Double, router: String?, now: Date = Date()) -> String {
    let from = now.addingTimeInterval(-30 * 86400), h = history.filter { $0.date > from }, o = outages.filter { $0.start > from && $0.cause == Outage.internet }
    let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short
    var t = ["Internet connection report, last 30 days", "Created \(f.string(from: now))", ""]
    if let router { t.append("Router: \(router)") }
    if plan > 0 { t.append("Plan speed: \(mbps(plan)) Mbps") }
    if h.isEmpty { t.append("Speed tests: none") } else {
        t.append("Speed tests: \(h.count), run over Wi-Fi or whichever network was active")
        t.append("Download: typically \(mbps(median(h.map(\.down))!)) Mbps, from \(mbps(h.map(\.down).min()!)) to \(mbps(h.map(\.down).max()!))")
        t.append("Upload: typically \(mbps(median(h.map(\.up))!)) Mbps, from \(mbps(h.map(\.up).min()!)) to \(mbps(h.map(\.up).max()!))")
        if let i = median(h.compactMap(\.idleNet)), let d = median(h.compactMap(\.downNet)) { t.append("Lag to the internet: \(Int(i)) ms idle, \(Int(d)) ms while downloading") }
        for p in byDaypart(h) { t.append("  \(p.name): \(mbps(p.down)) Mbps (\(p.count) test\(p.count == 1 ? "" : "s"))") } }
    t += ["", "Internet outages while the router was still answering: \(o.count)"]
    for x in o.prefix(30) { t.append("  \(f.string(from: x.start)), \(x.end == nil ? "still going" : length(x.seconds))") }
    return t.joined(separator: "\n") + "\n"
}
