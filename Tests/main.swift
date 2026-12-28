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
func call(_ d: Double, _ u: Double, _ l: Double?, _ j: Double? = 3, _ x: Double = 0, _ ul: Double? = nil) -> CallCheck { callCheck(down: d, up: u, lag: l, jitter: j, loss: x, uploadLag: ul) }
check("call check grades", call(33, 32, 20).grade == .good && call(33, 2, 20).grade == .fair && call(33, 0.5, 20).grade == .poor && call(33, 32, 400).grade == .poor && call(33, 32, 20, 3, 8).grade == .fair && call(33, 32, 20, 3, 25).grade == .poor)
check("call check without replies isn't ready", call(33, 32, nil).grade == .poor)
check("call check warns about uploads", call(33, 32, 20, 3, 0, 391).why.contains("Pause uploads") && !call(33, 32, 20, 3, 0, 40).why.contains("Pause"))
var o1 = r; o1.date = h8.addingTimeInterval(-3600); o1.down = 40; var o2 = r; o2.date = h8.addingTimeInterval(-12 * 3600); o2.down = 60; var o3 = r; o3.date = h8.addingTimeInterval(-9 * 86400); o3.down = 100
let cut = Outage(start: h8.addingTimeInterval(-7200), end: h8.addingTimeInterval(-7110), cause: Outage.internet)
let wk = week(endingAt: h8, history: [o1, o2, o3], outages: [cut], cal: cal), wb = week(endingAt: h8.addingTimeInterval(-7 * 86400), history: [o1, o2, o3], outages: [cut], cal: cal)
check("weekly numbers", wk.tests == 2 && wk.down == 50 && wk.outages == 1 && wk.downtime == 90 && wk.slowest == "Evening" && wb.tests == 1 && wb.outages == 0)
check("weekly comparison", change(wk.down, wb.down) == "50% slower than the week before" && change(52, 50) == "About the same as the week before" && change(50, nil) == nil && weekText(wk, before: wb).contains("1 outage, 1 min 30 sec"))
check("data limit", limitStage(used: 79, limit: 100) == 0 && limitStage(used: 80, limit: 100) == 80 && limitStage(used: 100, limit: 100) == 100 && limitStage(used: 5, limit: 0) == 0)
let nt = parseNettop(",bytes_in,bytes_out,\nA, b.c.12,100,50,\nold.9,900,10,\n,bytes_in,bytes_out,\nA, b.c.12,1100,70,\nold.9,100,10,\nfresh.7,5000,5000,\n"), mv = moved(nt)
check("app traffic", nt.count == 2 && mv.count == 1 && mv[0].name == "A, b.c" && mv[0].pid == 12 && mv[0].down == 1000 && mv[0].up == 20)
check("app traffic, odd input", moved(parseNettop("junk\n1,2\n")).isEmpty && moved(parseNettop("")).isEmpty)
let arp = parseARP("? (192.168.1.1) at 74:61:d1:0:a:1 on en0 ifscope [ethernet]\n? (192.168.1.9) at (incomplete) on en0 ifscope [ethernet]\n? (224.0.0.251) at 1:0:5e:0:0:fb on en0 ifscope permanent [ethernet]\n? (192.168.1.255) at ff:ff:ff:ff:ff:ff on en0 ifscope [ethernet]\n? (10.0.0.2) at 2:0:0:0:0:1 on en5 ifscope [ethernet]\n", interface: "en0")
check("reads the device table", arp == [Found(ip: "192.168.1.1", mac: "74:61:d1:00:0a:01", name: nil)])
let m1 = merge([], arp, network: "N", now: h8), joined = Found(ip: "192.168.1.5", mac: "62:00:00:00:00:05", name: "Phone")
let m2 = merge(m1.all, arp + [joined], network: "N", now: at(9)), m3 = merge(m2.all, [Found(ip: "192.168.1.8", mac: "62:00:00:00:00:05", name: nil)], network: "N", now: at(10))
check("first scan raises no alert", m1.all.count == 1 && m1.new.isEmpty)
check("a newcomer is noticed once", m2.new.map(\.title) == ["Phone"] && m3.new.isEmpty && m3.all.count == 2 && m3.all.last?.ip == "192.168.1.8" && m3.all.last?.hidesAddress == true)
check("a stranger beside a moved device is new", merge(m2.all, [Found(ip: "192.168.1.5", mac: nil, name: nil), Found(ip: "192.168.1.8", mac: "62:00:00:00:00:05", name: nil)], network: "N", now: at(10)).new.map(\.ip) == ["192.168.1.5"])
check("networks are kept apart", merge(m2.all, [joined], network: "Other", now: h8).new.isEmpty)
func f(_ ip: String, _ n: String?) -> Found { Found(ip: ip, mac: nil, name: n) }
let b1 = merge([], [f("1", "iPhone"), f("2", "iPhone"), f("3", "Android 2"), f("4", nil)], network: "N", now: h8).all
check("two devices can share a name", b1.count == 4 && merge(b1, [f("2", "iPhone"), f("1", "iPhone")], network: "N", now: h8).new.isEmpty)
check("a known device can change address", merge(b1, [f("9", "Android 2")], network: "N", now: h8).new.isEmpty)
check("a stranger on an old address is new", merge(b1, [f("3", "Galaxy")], network: "N", now: h8).new.map(\.ip) == ["3"])
check("a third device with a shared name is new", merge(b1, [f("1", "iPhone"), f("2", "iPhone"), f("7", "iPhone")], network: "N", now: h8).new.map(\.ip) == ["7"])
check("a renumbered or late name isn't new", merge(b1, [f("3", "Android 3"), f("4", "TV")], network: "N", now: h8).new.isEmpty)
func dns(_ l: [UInt8]) -> [UInt8] { var q = nameQuestion("192.168.1.5"); q[2] = 0x84; q[7] = 1; return q + [0xC0, 12, 0, 12, 0, 1, 0, 0, 0, 9, 0, UInt8(l.count)] + l }
check("reads a device name", nameAnswer(dns([9] + Array("My-iPhone".utf8) + [5] + Array("local".utf8) + [0])) == "My iPhone")
check("bad name replies are harmless", nameAnswer([]) == nil && nameAnswer(dns([63, 1, 2])) == nil && nameAnswer(dns([0xC0, 57])) == nil && nameAnswer(nameQuestion("192.168.1.5")) == nil && (0..<200).allSatisfy { k in _ = nameAnswer(Array(dns([3, 97, 98, 99, 0]).prefix(k % 60))); return true })
exit(fails == 0 ? 0 : 1)
