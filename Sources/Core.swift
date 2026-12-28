import Foundation

enum PingResult: Equatable { case ms(Double), timeout, blocked
    var value: Double? { if case .ms(let v) = self { return v }; return nil } }

struct Sample: Identifiable { let id = UUID(); let time: Date; let router: PingResult; let net: PingResult }

struct SpeedResult: Codable, Identifiable {
    var id = UUID()
    var date: Date
    var down: Double, up: Double            // Mbps
    var idleRouter: Double?, idleNet: Double?
    var downRouter: Double?, downNet: Double?
    var upRouter: Double?, upNet: Double?
    var megabytes: Double
    var deep: Deep?                         // only set by the ultimate test
}

/// Extra readings taken by the ultimate test.
struct Deep: Codable, Equatable {
    var jitter: Double?, loss: Double, dns: Double?
    var bothDown: Double, bothUp: Double    // Mbps with both directions running at once
    var bothNet: Double?
}

enum Grade: String { case good = "Good", fair = "Fair", poor = "Poor" }
struct Rating: Identifiable { let name: String, grade: Grade, why: String; var id: String { name } }

/// What the connection can handle, judged from one ultimate test.
func ratings(_ s: SpeedResult) -> [Rating] {
    guard let d = s.deep else { return [] }
    let idle = s.idleNet ?? 999, jit = d.jitter ?? 999, upLag = s.upNet ?? 999, downLag = s.downNet ?? 999
    func pick(_ good: [(Bool, String)], _ fair: [Bool], _ ok: String) -> (Grade, String) {
        guard let miss = good.first(where: { !$0.0 }) else { return (.good, ok) }
        return (fair.allSatisfy { $0 } ? .fair : .poor, miss.1) }
    let calls = pick([(s.up >= 3 && s.down >= 5, "Not enough speed"), (d.loss < 2, "Some replies were lost"), (idle < 100 && jit < 30, "Lag is uneven"), (upLag < 200, "Uploads make it lag")],
                     [s.up >= 1.5, s.down >= 2.5, d.loss < 5, idle < 200], "Clear, even during uploads")
    let games = pick([(d.loss < 1, "Some replies were lost"), (idle < 50, "Lag is high"), (jit < 15, "Lag is uneven"), (downLag < 100, "Downloads make it lag")],
                     [d.loss < 3, idle < 100, jit < 40], "Quick and steady")
    let film = pick([(s.down >= 25, "Speed is tight for 4K")], [s.down >= 15], "Enough speed for 4K")
    let send = pick([(s.up >= 20, "Large files will take a while")], [s.up >= 5], "1 GB in about \(max(1, Int((8000 / s.up / 60).rounded()))) min")
    return [("Video calls", calls), ("Online games", games), ("4K streaming", film), ("Sending big files", send)].map { Rating(name: $0.0, grade: $0.1.0, why: $0.1.1) }
}

/// Average change between one reading and the next.
func jitter(_ v: [Double]) -> Double? {
    v.count < 2 ? nil : zip(v, v.dropFirst()).map { abs($0 - $1) }.reduce(0, +) / Double(v.count - 1) }

/// Rough data use in MB, from the last known speeds. The ultimate test adds a run with both directions at once.
func expectedMB(ultimate: Bool, last: SpeedResult?) -> Int {
    let one = ((last?.down ?? 50) + (last?.up ?? 50)) * 15 / 8
    return max(10, Int((one * (ultimate ? 1.6 : 1) / 10).rounded()) * 10) }

func csv(_ h: [SpeedResult]) -> String {
    func n(_ v: Double?) -> String { v.map { String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), $0) } ?? "" }
    let f = ISO8601DateFormatter(); f.timeZone = .current
    let head = "date,test,download_mbps,upload_mbps,idle_router_ms,idle_internet_ms,download_router_ms,download_internet_ms,upload_router_ms,upload_internet_ms,jitter_ms,lost_percent,dns_ms,both_download_mbps,both_upload_mbps,data_mb"
    return ([head] + h.map { r in
        ([f.string(from: r.date), r.deep == nil ? "speed" : "ultimate"] + [r.down, r.up, r.idleRouter, r.idleNet, r.downRouter, r.downNet, r.upRouter, r.upNet,
          r.deep?.jitter, r.deep?.loss, r.deep?.dns, r.deep?.bothDown, r.deep?.bothUp, r.megabytes].map(n)).joined(separator: ",") }).joined(separator: "\n") + "\n" }

/// Top of a dial: the next round number above the value.
func dialTop(_ v: Double) -> Double { [10, 25, 50, 100, 200, 300, 500, 1000, 2500, 5000].first { $0 >= v * 1.05 } ?? 10000 }

struct WifiInfo: Equatable {
    var rssi = 0, noise = 0, rate = 0.0
    var channel = 0, band = "", width = "", standard = "", security = ""
}

enum Level: Int { case checking, good, warn }
struct Verdict: Equatable { var level: Level; var title: String; var detail: String }

func median(_ v: [Double]) -> Double? {
    guard !v.isEmpty else { return nil }
    let s = v.sorted(), m = s.count / 2
    return s.count % 2 == 1 ? s[m] : (s[m - 1] + s[m]) / 2
}

func lossPercent(_ r: [PingResult]) -> Double {
    r.isEmpty ? 0 : Double(r.filter { $0 == .timeout }.count) / Double(r.count) * 100
}

/// Judges the last ~30 seconds. Checks run from the Mac outwards, so the nearest fault is named first.
func liveVerdict(online: Bool, wifi: WifiInfo?, recent: [Sample]) -> Verdict {
    guard online else { return .init(level: .warn, title: "You're offline", detail: "This Mac isn't connected to a network. Check that Wi-Fi is on.") }
    guard recent.count >= 5 else { return .init(level: .checking, title: "Checking your connection", detail: "This takes about 10 seconds.") }
    let r = recent.map(\.router), n = recent.map(\.net)
    let rMs = median(r.compactMap(\.value)), nMs = median(n.compactMap(\.value))
    if let w = wifi, w.rssi != 0, w.rssi < -72 {
        return .init(level: .warn, title: "Your Wi-Fi signal is weak", detail: "Move closer to the router, or clear walls and metal between you and it.") }
    if nMs == nil {
        if rMs != nil { return .init(level: .warn, title: "The internet isn't responding", detail: "Your router answers, so Wi-Fi is fine. Restart the router, then call your provider if it stays down.") }
        return .init(level: .warn, title: "Nothing is responding", detail: "Neither the router nor the internet answers. Turn Wi-Fi off and on, then restart the router.") }
    if let v = rMs, v > 50 {
        return .init(level: .warn, title: "Your Wi-Fi is slow to respond", detail: "The delay is between this Mac and the router. Move closer, or try channel 1, 6 or 11.") }
    if lossPercent(n) >= 20 {
        return .init(level: .warn, title: "Your connection is dropping data", detail: lossPercent(r) >= 20 ? "It starts on your Wi-Fi. Move closer to the router." : "Your Wi-Fi is fine. The loss is past your router.") }
    if let v = nMs, v > 150 {
        return .init(level: .warn, title: "The internet is lagging", detail: "Your Wi-Fi is fine. Pause big downloads or uploads. If nothing is running, the delay is on your provider's side.") }
    return .init(level: .good, title: "Your connection is healthy", detail: "Wi-Fi and internet are both responding normally.")
}

/// Explains a finished speed test, using lag measured on each hop while the line was full.
func explain(_ s: SpeedResult, plan: Double) -> String {
    var out: [String] = []
    if plan > 0 {
        let p = Int((s.down / plan * 100).rounded())
        out.append(p >= 80 ? "You're getting \(p)% of your plan's download speed." : "You're getting only \(p)% of your plan's download speed.")
    }
    let idle = s.idleNet ?? 0
    if let r = s.downRouter, r > 60 { out.append("Wi-Fi was the slow part: the router itself took \(Int(r)) ms to answer during the download.") }
    else if let n = s.downNet, s.downRouter != nil, n - idle > 80 { out.append("The delay built up past your router, not on your Wi-Fi. Pause big downloads during calls.") }
    else if s.downNet != nil, s.downRouter != nil { out.append("Lag stayed low during the download.") }
    if let r = s.upRouter, r > 60 { out.append("Uploads crowd your Wi-Fi: the router took \(Int(r)) ms to answer. Pause backups during calls.") }
    else if let n = s.upNet, n - idle > 80 { out.append("Uploads add lag past your router. Pause backups during calls.") }
    return out.joined(separator: " ")
}

/// Detailed specs for a model. Routers don't announce these, so the owner picks the model from the label.
/// To add yours, add an entry to `all` with the first three parts of its hardware address.
struct RouterProfile: Identifiable {
    let id: String, maker: String, prefix: String, facts: [(String, String)], advice: [String]
    var name: String { "\(maker) \(id)" }
    private static func syrotech(_ id: String, _ facts: [(String, String)], _ advice: [String] = []) -> RouterProfile {
        RouterProfile(id: id, maker: "Syrotech", prefix: "74:61:d1", facts: facts, advice: advice) }
    static let all = [
        syrotech("SY-GPON-1110-WDONT", [("Type", "Fibre router, GPON and EPON"), ("Chip", "Realtek"), ("Wi-Fi", "2.4 GHz only, Wi-Fi 4 (b/g/n)"), ("Top Wi-Fi link", "300 Mbps, 2 antennas"),
            ("Network ports", "1 gigabit, 1 at 100 Mbps"), ("Phone port", "1"), ("Power", "12 V, 1 A")],
            ["This model has no 5 GHz Wi-Fi. For faster Wi-Fi, connect a dual-band router to its gigabit port."]),
        syrotech("SY-GPON-2000-WADONT", [("Type", "Fibre router"), ("Wi-Fi", "2.4 and 5 GHz, Wi-Fi 5"), ("Network ports", "2 gigabit")]),
        syrotech("SY-GPON-2010-WADONT", [("Type", "Fibre router"), ("Wi-Fi", "2.4 and 5 GHz"), ("Network ports", "2 gigabit"), ("Phone port", "1")]),
        syrotech("SY-GPON-4010-AX1500", [("Type", "Fibre router"), ("Wi-Fi", "2.4 and 5 GHz, Wi-Fi 6"), ("Network ports", "4 gigabit"), ("Phone port", "1")]),
    ]
    /// Models from the same maker as this router. The maker alone never decides the model.
    static func options(mac: String?) -> [RouterProfile] { mac.map { m in all.filter { m.hasPrefix($0.prefix + ":") } } ?? [] }
    static func chosen(_ id: String?, mac: String?) -> RouterProfile? { options(mac: mac).first { $0.id == id } }
}

/// Lower case with two digits in each part, so the same address always compares equal.
func tidyMAC(_ m: String?) -> String? {
    guard let p = m?.lowercased().split(separator: ":"), p.count == 6 else { return nil }
    return p.map { $0.count == 1 ? "0" + $0 : String($0) }.joined(separator: ":") }

/// What a router says about itself on the network (UPnP).
struct RouterIdentity: Equatable { var name: String?, wps = false }

/// The address of a router's description, only if it is on the router itself.
func descriptionURL(_ reply: String, router: String) -> String? {
    guard let line = reply.components(separatedBy: .newlines).first(where: { $0.lowercased().hasPrefix("location:") }) else { return nil }
    let u = line.dropFirst(9).trimmingCharacters(in: .whitespaces)
    guard let c = URLComponents(string: u), c.scheme?.lowercased() == "http", c.host == router, c.user == nil else { return nil }
    return u }

func parseIdentity(_ xml: Data) -> RouterIdentity {
    final class Reader: NSObject, XMLParserDelegate {
        var first: [String: String] = [:], text = "", wps = false
        func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) { text = "" }
        func parser(_ p: XMLParser, foundCharacters s: String) { if text.count < 200 { text += s } }
        func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
            let t = String(text.components(separatedBy: .controlCharacters).joined().trimmingCharacters(in: .whitespaces).prefix(48))
            if first[e] == nil, !t.isEmpty { first[e] = t }          // the first device is the router itself
            if e == "serviceType", text.contains("WFAWLANConfig") { wps = true }
            text = "" }
    }
    let r = Reader(), p = XMLParser(data: xml); p.delegate = r; p.parse()
    // Many routers only name their chip or software. That isn't a model, so leave it out.
    let vagueStart = ["realtek", "rtl8", "rtk", "broadcom", "mediatek", "ralink", "miniupnp", "linux", "openwrt", "wlan access point"]
    let vagueWhole = ["upnp", "unknown", "default", "generic", "router", "wireless router", "igd", "gateway", "internet gateway device"]
    func clear(_ s: String?) -> String? { s.flatMap { x in let l = x.lowercased(); return vagueWhole.contains(l) || vagueStart.contains { l.hasPrefix($0) } ? nil : x } }
    let maker = clear(r.first["manufacturer"]), model = clear(r.first["modelName"]) ?? clear(r.first["friendlyName"])
    var name = model
    if let maker, let m = model, !m.lowercased().contains(maker.lowercased().split(separator: " ").first.map(String.init) ?? "") { name = "\(maker) \(m)" } else if model == nil { name = maker }
    return RouterIdentity(name: name, wps: r.wps)
}

struct Traffic: Equatable { var down = 0.0, up = 0.0 }   // Mbps in use right now

/// Speed between two counter readings. Nil when a counter went backwards, which happens after a reconnect.
func rate(from a: (UInt64, UInt64), to b: (UInt64, UInt64), seconds: Double) -> Traffic? {
    guard seconds > 0, b.0 >= a.0, b.1 >= a.1 else { return nil }
    return Traffic(down: Double(b.0 - a.0) * 8 / seconds / 1e6, up: Double(b.1 - a.1) * 8 / seconds / 1e6)
}

func mbps(_ v: Double) -> String { v >= 10 ? String(Int(v.rounded())) : String(format: "%.1f", v) }
