import Foundation

// MARK: Call check

struct CallCheck: Equatable { var date = Date(); var grade: Grade; var title: String; var why: String }

/// Rates a connection for a group video call. Limits follow what the big meeting apps ask for: about 4 Mbps each way and quick, steady replies.
func callCheck(down: Double, up: Double, lag: Double?, jitter: Double?, loss: Double, uploadLag: Double?, now: Date = Date()) -> CallCheck {
    var bad: [String] = [], meh: [String] = []
    func rate(_ poor: Bool, _ fair: Bool, _ why: String) { if poor { bad.append(why) } else if fair { meh.append(why) } }
    rate(up < 1.5, up < 4, "Upload is \(mbps(up)) Mbps, so your video may look blurry to others.")
    rate(down < 1.5, down < 4, "Download is \(mbps(down)) Mbps, so other people's video may freeze.")
    rate(loss > 10, loss > 0, "\(Int(loss.rounded()))% of replies went missing, so sound may cut out.")
    rate((lag ?? 999) > 250, (lag ?? 999) > 100, lag.map { "Lag is \(Int($0.rounded())) ms, so people may talk over each other." } ?? "Lag couldn't be measured.")
    rate((jitter ?? 0) > 60, (jitter ?? 0) > 25, "Lag is uneven, so sound may crackle.")
    let busy = (uploadLag ?? 0) > 250 ? " Pause uploads and backups during the call, because they slow everything down." : ""
    if let w = bad.first { return CallCheck(date: now, grade: .poor, title: "Not ready for a video call", why: w + " Move closer to the router, or turn your camera off.") }
    if let w = meh.first { return CallCheck(date: now, grade: .fair, title: "A call should work, with some rough moments", why: w + busy) }
    return CallCheck(date: now, grade: .good, title: "Ready for a video call", why: "\(mbps(down)) Mbps down, \(mbps(up)) up, \(Int((lag ?? 0).rounded())) ms lag." + busy)
}

// MARK: Weekly summary

struct Week: Equatable { var tests = 0, down: Double?, up: Double?, outages = 0, downtime = 0.0, slowest: String? }

/// The seven days that end at `end`.
func week(endingAt end: Date, history: [SpeedResult], outages: [Outage], cal: Calendar = .current) -> Week {
    let from = end.addingTimeInterval(-7 * 86400), h = history.filter { $0.date > from && $0.date <= end }, o = outages.filter { $0.start > from && $0.start <= end }
    let parts = byDaypart(h, cal: cal)
    return Week(tests: h.count, down: median(h.map(\.down)), up: median(h.map(\.up)), outages: o.count,
                downtime: o.reduce(0) { $0 + max(0, ($1.end ?? end).timeIntervalSince($1.start)) }, slowest: parts.count > 1 ? parts.min { $0.down < $1.down }?.name : nil)
}
/// Compares two typical speeds in words. Small differences are normal, so they count as the same.
func change(_ now: Double?, _ before: Double?) -> String? {
    guard let now, let before, before > 0 else { return nil }
    let p = Int(((now / before - 1) * 100).rounded())
    return abs(p) < 10 ? "About the same as the week before" : "\(abs(p))% \(p > 0 ? "faster" : "slower") than the week before" }
func weekText(_ w: Week, before b: Week) -> String {
    var t: [String] = []
    if let d = w.down, let u = w.up { t.append("Typically \(mbps(d)) Mbps down and \(mbps(u)) up." + (change(d, b.down).map { " \($0)." } ?? "")) }
    t.append(w.outages == 0 ? "No outages." : "\(w.outages) outage\(w.outages == 1 ? "" : "s"), \(length(w.downtime)) in total.")
    if let s = w.slowest { t.append("Slowest: \(s.lowercased()).") }
    return t.joined(separator: " ") }

// MARK: Data limit

/// 0, 80 or 100: the last warning point this month's use has passed.
func limitStage(used: Double, limit: Double) -> Int { limit <= 0 ? 0 : used >= limit ? 100 : used >= limit * 0.8 ? 80 : 0 }

// MARK: Apps using the internet

struct AppUse: Identifiable, Equatable { var id: String, name: String, path: String?; var down = 0.0, up = 0.0, total = 0.0 }   // Mbps now, bytes since opened

/// Reads `nettop -L` output: one block of "name.pid,in,out," lines for each sample.
func parseNettop(_ s: String) -> [[String: (Double, Double)]] {
    var out: [[String: (Double, Double)]] = []
    for l in s.split(separator: "\n") {
        var f = l.split(separator: ",", omittingEmptySubsequences: false); if f.last == "" { f.removeLast() }
        guard f.count >= 3 else { continue }
        if f[f.count - 2] == "bytes_in" { out.append([:]); continue }
        guard !out.isEmpty, let i = Double(f[f.count - 2]), let o = Double(f[f.count - 1]) else { continue }
        out[out.count - 1][f.dropLast(2).joined(separator: ",")] = (i, o)
    }
    return out
}
/// Bytes each process moved between the first and last sample. One that has just appeared is skipped, because its count may be old.
func moved(_ b: [[String: (Double, Double)]]) -> [(name: String, pid: Int32, down: Double, up: Double)] {
    guard b.count > 1, let a = b.first, let z = b.last else { return [] }
    return z.compactMap { k, v in
        guard let old = a[k], let dot = k.lastIndex(of: "."), let pid = Int32(k[k.index(after: dot)...]) else { return nil }
        let d = max(0, v.0 - old.0), u = max(0, v.1 - old.1)
        return d + u > 0 ? (String(k[..<dot]), pid, d, u) : nil }
}

// MARK: Devices on the network

struct Found: Equatable { var ip: String; var mac: String?; var name: String? }
struct Device: Codable, Identifiable, Equatable {
    var id: String, network: String, ip: String, mac: String?, name: String?, label: String?   // label is the owner's own name for it
    var first: Date, last: Date, isNew = false
    var title: String { label ?? name ?? "Unnamed device" }
    /// Phones, tablets and laptops use made-up addresses, marked by the second-lowest bit, so they can't be tracked.
    var hidesAddress: Bool { mac.flatMap { UInt8($0.prefix(2), radix: 16) }.map { $0 & 2 != 0 } ?? false }
}
/// Adds one scan to the known devices. The first scan of a network only learns what's there, so nothing in it counts as new.
/// macOS usually hides hardware addresses from apps, so devices are then matched by name, and by network address only when a name is missing or only its number changed.
func merge(_ known: [Device], _ found: [Found], network: String, now: Date) -> (all: [Device], new: [Device]) {
    func stem(_ s: String) -> String { s.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "0123456789 ()_-")) }
    var all = known, new: [Device] = [], used = Set<Int>(), left = found; let first = !known.contains { $0.network == network }
    func pass(_ same: (Device, Found) -> Bool) {              // surest matches first, and each known device only once
        left = left.filter { f in
            guard let i = all.indices.first(where: { all[$0].network == network && !used.contains($0) && same(all[$0], f) }) else { return true }
            used.insert(i); all[i].last = now; all[i].ip = f.ip; if let n = f.name { all[i].name = n }; if let m = f.mac { all[i].mac = m }
            return false } }
    pass { $0.mac != nil && $0.mac == $1.mac }
    pass { ($0.mac == nil || $1.mac == nil) && $0.name != nil && $0.name == $1.name && $0.ip == $1.ip }
    pass { ($0.mac == nil || $1.mac == nil) && $0.name != nil && $0.name == $1.name }
    pass { d, f in (d.mac == nil || f.mac == nil) && d.ip == f.ip && (d.name == nil || f.name == nil || stem(d.name!) == stem(f.name!)) }
    for f in left {
        let d = Device(id: UUID().uuidString, network: network, ip: f.ip, mac: f.mac, name: f.name, label: nil, first: now, last: now, isNew: !first)
        all.append(d); if !first { new.append(d) } }
    return (all, new)
}
/// A picture that fits the device's name.
func deviceIcon(_ d: Device) -> String {
    let n = d.title.lowercased(); func has(_ w: String...) -> Bool { w.contains { n.contains($0) } }
    if has("ipad", "tablet", " tab") { return "ipad" }
    if has("phone", "android", "galaxy", "pixel", "realme", "oppo", "redmi", "xiaomi", "poco", "vivo", "oneplus", "motorola", "nokia") { return "iphone" }
    if has("tv", "chromecast", "roku", "bravia") { return "tv" }
    if has("printer", "epson", "canon", "laserjet", "deskjet", "brother") { return "printer.fill" }
    if has("homepod", "echo", "speaker", "sonos", "nest") { return "hifispeaker.fill" }
    if has("macbook", "laptop", "thinkpad") { return "laptopcomputer" }
    if has("mac", "desktop", "windows") || n.hasSuffix("pc") { return "desktopcomputer" }
    return d.hidesAddress ? "iphone" : "wifi" }
/// Reads `arp -an`, keeping real devices on one interface.
func parseARP(_ s: String, interface: String) -> [Found] {
    s.split(separator: "\n").compactMap { l in
        let w = l.split(separator: " ").map(String.init)
        guard w.count > 5, w[2] == "at", w[4] == "on", w[5] == interface, let m = tidyMAC(w[3]), let b = UInt8(m.prefix(2), radix: 16), b & 1 == 0, m != "00:00:00:00:00:00" else { return nil }
        return Found(ip: w[1].trimmingCharacters(in: CharacterSet(charactersIn: "()")), mac: m) } }

/// A DNS question for the name behind an address.
func nameQuestion(_ ip: String) -> [UInt8] {
    var q: [UInt8] = [0x48, 0x50, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0]
    let labels: [String] = ip.split(separator: ".").reversed().map(String.init) + ["in-addr", "arpa"]
    for l in labels { q.append(UInt8(l.utf8.count)); q += Array(l.utf8) }
    return q + [0, 0, 12, 0, 1]
}
/// The first name in a DNS reply. Replies come from other devices, so every length is checked and odd characters are dropped.
func nameAnswer(_ p: [UInt8]) -> String? {
    func u16(_ i: Int) -> Int? { i + 1 < p.count ? Int(p[i]) << 8 | Int(p[i + 1]) : nil }
    func name(_ start: Int) -> (labels: [String], next: Int)? {
        var i = start, next: Int?, out: [String] = [], jumps = 0
        while i < p.count {
            let n = Int(p[i])
            if n == 0 { return (out, next ?? i + 1) }
            if n & 0xC0 == 0xC0 { guard let t = u16(i), jumps < 8 else { return nil }; next = next ?? i + 2; i = t & 0x3FFF; jumps += 1; continue }
            guard n < 64, i + n < p.count, out.count < 20 else { return nil }
            out.append(String(decoding: p[(i + 1)...(i + n)], as: UTF8.self)); i += n + 1 }
        return nil }
    guard p.count > 12, p[2] & 0x80 != 0, let q = u16(4), let a = u16(6), q < 5, a > 0 else { return nil }
    var i = 12
    for _ in 0..<q { guard let n = name(i) else { return nil }; i = n.next + 4 }
    for _ in 0..<min(a, 10) {
        guard let n = name(i), let type = u16(n.next), let len = u16(n.next + 8) else { return nil }
        if type == 12, let r = name(n.next + 10), let l = r.labels.first {
            let s = String(l.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || " -_'’.()".unicodeScalars.contains($0) }).replacingOccurrences(of: "-", with: " ").trimmingCharacters(in: .whitespaces)
            return s.isEmpty ? nil : String(s.prefix(40)) }
        i = n.next + 10 + len }
    return nil
}
