import Foundation
var fails = 0
func check(_ n: String, _ ok: Bool) { print(ok ? "ok   " : "FAIL ", n); if !ok { fails += 1 } }
func s(_ r: PingResult, _ n: PingResult, _ c: Int = 15) -> [Sample] { (0..<c).map { _ in Sample(time: Date(), router: r, net: n) } }
var w = WifiInfo(); w.rssi = -45
func t(_ x: [Sample], _ wi: WifiInfo? = w, on: Bool = true) -> String { liveVerdict(online: on, wifi: wi, recent: x).title }
check("healthy", t(s(.ms(8), .ms(22))) == "Your connection is healthy")
check("offline", t([], on: false) == "You're offline")
check("checking", t(s(.ms(8), .ms(22), 2)) == "Checking your connection")
check("internet down", t(s(.ms(8), .timeout)) == "The internet isn't responding")
check("all down", t(s(.timeout, .timeout)) == "Nothing is responding")
check("wifi slow", t(s(.ms(80), .ms(100))) == "Your Wi-Fi is slow to respond")
check("provider lag", t(s(.ms(8), .ms(260))) == "The internet is lagging")
check("loss", t(s(.ms(8), .ms(22), 11) + s(.ms(8), .timeout, 4)) == "Your connection is dropping data")
var weak = w; weak.rssi = -80
check("weak", t(s(.ms(8), .ms(22)), weak) == "Your Wi-Fi signal is weak")
check("permission denied is not a fault", t(s(.blocked, .ms(22))) == "Your connection is healthy")
check("median", median([3, 1, 2]) == 2 && median([4, 1, 2, 3]) == 2.5 && median([]) == nil)
let r = SpeedResult(date: Date(), down: 52, up: 67, idleRouter: 8, idleNet: 22, downRouter: 8, downNet: 212, upRouter: 11, upNet: 25, megabytes: 200)
check("explains past-router delay", explain(r, plan: 100).contains("only 52%") && explain(r, plan: 100).contains("past your router"))
var up = r; up.upRouter = 247; up.upNet = 262
check("upload lag blamed on Wi-Fi", explain(up, plan: 0).contains("crowd your Wi-Fi"))
check("live speed", rate(from: (0, 0), to: (2_500_000, 250_000), seconds: 2) == Traffic(down: 10, up: 1))
check("counter reset", rate(from: (9, 9), to: (1, 1), seconds: 2) == nil)
check("real ping, loopback", ping("127.0.0.1").value != nil)
check("real ping, unused address", ping("192.0.2.1", timeoutMs: 400).value == nil)
var full = r; full.down = 60; full.up = 40; full.downNet = 60; full.upNet = 60; full.deep = Deep(jitter: 3, loss: 0, dns: 30, bothDown: 40, bothUp: 20, bothNet: 80)
check("ratings, good line", ratings(full).allSatisfy { $0.grade == .good } && ratings(full).count == 4)
var bad = full; bad.down = 2; bad.up = 1; bad.idleNet = 300; bad.deep!.loss = 12
check("ratings, bad line", ratings(bad).allSatisfy { $0.grade == .poor })
check("ratings need the ultimate test", ratings(r).isEmpty)
check("jitter", jitter([10, 14, 10]) == 4 && jitter([1]) == nil)
check("data estimate doubles", expectedMB(ultimate: true, last: r) > expectedMB(ultimate: false, last: r))
let lines = csv([full, r]).split(separator: "\n")
check("csv columns line up", lines.count == 3 && Set(lines.map { $0.split(separator: ",", omittingEmptySubsequences: false).count }).count == 1)
check("dial top", dialTop(51) == 100 && dialTop(0) == 10 && dialTop(99) == 200)
let oldJSON = "[{\"id\":\"10B84A75-2DD6-4FE3-82A2-3D13FA5365ED\",\"date\":0,\"down\":50,\"up\":51,\"megabytes\":195}]"
check("old history still loads", (try? JSONDecoder().decode([SpeedResult].self, from: Data(oldJSON.utf8)))?.first?.deep == nil && (try? JSONDecoder().decode([SpeedResult].self, from: Data(oldJSON.utf8)))?.count == 1)
let t0 = Date(timeIntervalSince1970: 1_800_000_000); func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }
var k = OutageTracker()
_ = k.note(nil, at: at(0)); _ = k.note(Outage.internet, at: at(3)); _ = k.note(Outage.internet, at: at(6))
let opened = k.note(Outage.internet, at: at(9)), closed = k.note(nil, at: at(30 - 9))
check("outage opens on the third miss, from the first", opened?.start == at(3) && opened?.end == nil)
check("outage closes on reply", closed?.id == opened?.id && closed?.seconds == 18)
var z = OutageTracker(); _ = z.note(nil, at: at(0))
check("waking from sleep isn't an outage", z.note(Outage.wifi, at: at(4000)) == nil && z.note(Outage.wifi, at: at(4003)) == nil && z.note(Outage.wifi, at: at(4006)) == nil && z.note(Outage.wifi, at: at(4009)) == nil)
var one = OutageTracker(); _ = one.note(Outage.internet, at: at(0)); check("one miss isn't an outage", one.note(nil, at: at(3)) == nil)
var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
let h8 = cal.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 20, minute: 5))!
check("daily test once a day", dailyDue(now: h8, hour: 20, last: nil, cal: cal) && !dailyDue(now: h8, hour: 20, last: h8, cal: cal) && !dailyDue(now: h8, hour: 9, last: nil, cal: cal) && dailyDue(now: h8, hour: 20, last: h8.addingTimeInterval(-86400), cal: cal))
var ev = r; ev.date = h8; check("time of day", byDaypart([ev], cal: cal).map(\.name) == ["Evening"])
let rep = providerReport(history: [ev], outages: [Outage(start: h8, end: h8.addingTimeInterval(75), cause: Outage.internet), Outage(start: h8, end: h8, cause: Outage.wifi)], plan: 100, router: "R", now: h8.addingTimeInterval(60))
check("report counts only provider outages", rep.contains("still answering: 1") && rep.contains("1 min 15 sec") && rep.contains("Plan speed: 100"))
check("signal scale", signalShare(-40) == 1 && signalShare(-95) == 0 && signalWord(-53) == "Excellent")
let mine = "74:61:d1:00:00:01"
check("maker alone never picks a model", RouterProfile.options(mac: mine).count > 1 && RouterProfile.chosen(nil, mac: mine) == nil)
check("chosen model gives specs", RouterProfile.chosen("SY-GPON-1110-WDONT", mac: mine)?.facts.isEmpty == false)
check("other makers get no specs", RouterProfile.options(mac: "aa:61:d1:00:00:01").isEmpty && RouterProfile.chosen("SY-GPON-1110-WDONT", mac: "aa:61:d1:00:00:01") == nil && RouterProfile.options(mac: nil).isEmpty)
check("tidy address", tidyMAC("74:61:D1:0:a:1") == "74:61:d1:00:0a:01" && tidyMAC("nope") == nil)
func xml(_ a: String, _ b: String, _ c: String = "x") -> Data { Data("<?xml version=\"1.0\"?><root xmlns=\"u\"><device><friendlyName>F</friendlyName><manufacturer>\(a)</manufacturer><modelName>\(b)</modelName><serviceList><service><serviceType>\(c)</serviceType></service></serviceList><deviceList><device><modelName>Inner</modelName></device></deviceList></device></root>".utf8) }
check("reads another brand", parseIdentity(xml("TP-Link", "Archer AX55")).name == "TP-Link Archer AX55")
check("doesn't repeat the brand", parseIdentity(xml("NETGEAR, Inc.", "NETGEAR R7000")).name == "NETGEAR R7000" || parseIdentity(xml("ASUS", "ASUS RT-AX58U")).name == "ASUS RT-AX58U")
check("chip names aren't models", parseIdentity(Data("<root><device><friendlyName>RTK_GW</friendlyName><manufacturer>Realtek Semiconductor Corp.</manufacturer><modelName>RTL8xxx</modelName></device></root>".utf8)).name == nil)
check("finds WPS", parseIdentity(xml("A", "B", "urn:schemas-wifialliance-org:service:WFAWLANConfig:1")).wps && !parseIdentity(xml("A", "B")).wps)
check("bad description is harmless", parseIdentity(Data("not xml <".utf8)) == RouterIdentity())
check("only reads from the router", descriptionURL("HTTP/1.1 200 OK\r\nLocation: http://192.168.1.1:52881/a.xml\r\n", router: "192.168.1.1") != nil
    && descriptionURL("LOCATION: http://evil.example/a.xml\r\n", router: "192.168.1.1") == nil && descriptionURL("Location: file:///etc/hosts\r\n", router: "192.168.1.1") == nil && descriptionURL("Location: http://192.168.1.1@evil.example/\r\n", router: "192.168.1.1") == nil)
exit(fails == 0 ? 0 : 1)
