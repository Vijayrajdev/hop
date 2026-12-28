import AppKit
import SystemConfiguration

/// Measures for two seconds which apps are using the network. Uses nettop, which is built into macOS and needs no password.
func appTraffic() -> [AppUse]? {
    let seconds = 2.0
    guard let d = run("/usr/bin/nettop", ["-P", "-x", "-L", "2", "-s", "\(Int(seconds))", "-J", "bytes_in,bytes_out", "-t", "external"]) else { return nil }
    var by: [String: AppUse] = [:]
    for x in moved(parseNettop(String(decoding: d, as: UTF8.self))) {
        let a = owner(x.pid, x.name); var u = by[a.id] ?? a
        u.down += x.down * 8 / 1e6 / seconds; u.up += x.up * 8 / 1e6 / seconds; u.total += x.down + x.up; by[a.id] = u }
    return Array(by.values)
}
/// The app a process belongs to, so a browser's helpers count as the browser.
private func owner(_ pid: Int32, _ name: String) -> AppUse {
    var buf = [CChar](repeating: 0, count: 4096)
    if proc_pidpath(pid, &buf, 4096) > 0 {
        let parts = String(cString: buf).split(separator: "/")
        if let i = parts.firstIndex(where: { $0.hasSuffix(".app") }) { let p = "/" + parts[...i].joined(separator: "/")
            return AppUse(id: p, name: String(parts[i].dropLast(4)), path: p) } }
    let known = ["mDNSResponder": "Website lookups", "nsurlsessiond": "Background downloads", "cloudd": "iCloud", "bird": "iCloud Drive", "apsd": "Notifications", "backupd": "Time Machine", "rapportd": "Handoff",
                 "softwareupdated": "Software Update", "netbiosd": "Windows file sharing", "networkQuality": "Speed test", "photolibraryd": "Photos", "com.apple.WebKi": "Safari and web views"]
    return AppUse(id: name, name: known[name] ?? name, path: nil)
}

/// This Mac's address and interface on the current network.
func ownAddress() -> (ip: String, interface: String)? {
    guard let s = SCDynamicStoreCreate(nil, "Hop" as CFString, nil, nil), let g = SCDynamicStoreCopyValue(s, "State:/Network/Global/IPv4" as CFString) as? [String: Any], let name = g["PrimaryInterface"] as? String,
          let v = SCDynamicStoreCopyValue(s, "State:/Network/Interface/\(name)/IPv4" as CFString) as? [String: Any], let ip = (v["Addresses"] as? [String])?.first else { return nil }
    return (ip, name) }

/// Finds devices by greeting each of the 254 addresses around this Mac, then asks each one its name. Takes about 4 seconds.
func scanNetwork(router: String) -> [Found]? {
    guard let me = ownAddress(), let dot = me.ip.lastIndex(of: ".") else { return nil }
    let base = String(me.ip[...dot]), fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP)
    guard router.hasPrefix(base), fd >= 0 else { return nil }
    defer { close(fd) }
    var alive = Set<String>(), buf = [UInt8](repeating: 0, count: 512)
    func listen(_ seconds: Double) {
        let end = Date().addingTimeInterval(seconds)
        while true { let left = Int32(end.timeIntervalSinceNow * 1000); var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            guard left > 0, poll(&p, 1, left) > 0 else { return }
            var from = sockaddr_in(), size = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &from) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &buf, buf.count, 0, $0, &size) } }
            guard n > 0 else { return }
            if let c = inet_ntoa(from.sin_addr) { alive.insert(String(cString: c)) } } }
    let hello: [UInt8] = [8, 0, 0xF7, 0xFF, 0, 0, 0, 0]       // the smallest echo request, checksum included
    for _ in 0..<2 {
        for i in 1...254 where "\(base)\(i)" != me.ip {
            var a = sockaddr_in(); a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); a.sin_family = sa_family_t(AF_INET); inet_pton(AF_INET, "\(base)\(i)", &a.sin_addr)
            _ = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(fd, hello, hello.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
            if i % 32 == 0 { listen(0.02) } }
        listen(1.2) }
    var list = run("/usr/sbin/arp", ["-an"]).map { parseARP(String(decoding: $0, as: UTF8.self), interface: me.interface) }?.filter { $0.ip.hasPrefix(base) } ?? []
    for ip in alive where ip.hasPrefix(base) && ip != me.ip && !list.contains(where: { $0.ip == ip }) { list.append(Found(ip: ip)) }
    list.removeAll { $0.ip == me.ip }
    var names = [String?](repeating: nil, count: list.count); let lock = NSLock(), ips = list.map(\.ip)
    DispatchQueue.concurrentPerform(iterations: ips.count) { i in
        let n = ask(ips[i], at: ips[i], port: 5353) ?? ask(ips[i], at: router, port: 53)
        lock.lock(); names[i] = n; lock.unlock() }
    for i in list.indices { list[i].name = names[i] }
    return list
}
/// Asks a device, or the router, for the name behind an address. The question never leaves the local network.
private func ask(_ ip: String, at server: String, port: UInt16) -> String? {
    let fd = socket(AF_INET, SOCK_DGRAM, 0); guard fd >= 0 else { return nil }; defer { close(fd) }
    var a = sockaddr_in(); a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); a.sin_family = sa_family_t(AF_INET); a.sin_port = port.bigEndian
    guard inet_pton(AF_INET, server, &a.sin_addr) == 1, withUnsafePointer(to: &a, { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }) == 0 else { return nil }
    let q = nameQuestion(ip); guard send(fd, q, q.count, 0) > 0 else { return nil }
    var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0), buf = [UInt8](repeating: 0, count: 1500)
    guard poll(&p, 1, 700) > 0 else { return nil }
    let n = recv(fd, &buf, buf.count, 0); return n > 0 ? nameAnswer(Array(buf[..<n])) : nil
}
