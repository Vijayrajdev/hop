import Foundation
import CoreWLAN
import SystemConfiguration

/// One ICMP echo on an unprivileged socket. Blocking, up to one second.
func ping(_ host: String, timeoutMs: Int = 1000) -> PingResult {
    let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP)
    guard fd >= 0 else { return .blocked }
    defer { close(fd) }
    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); addr.sin_family = sa_family_t(AF_INET)
    guard inet_pton(AF_INET, host, &addr.sin_addr) == 1 else { return .timeout }
    var pkt = [UInt8](repeating: 0, count: 40)
    pkt[0] = 8
    for i in 4..<24 { pkt[i] = UInt8.random(in: 0...255) }   // id, sequence and a random tag
    var sum: UInt32 = 0
    for i in stride(from: 0, to: pkt.count, by: 2) { sum += UInt32(pkt[i]) << 8 | UInt32(pkt[i + 1]) }
    while sum >> 16 != 0 { sum = (sum & 0xffff) + (sum >> 16) }
    let ck = ~UInt16(sum); pkt[2] = UInt8(ck >> 8); pkt[3] = UInt8(ck & 0xff)
    let start = DispatchTime.now().uptimeNanoseconds
    let sent = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        sendto(fd, pkt, pkt.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
    if sent < 0 { return [EHOSTUNREACH, EPERM, EPIPE, EACCES].contains(errno) ? .blocked : .timeout }
    var buf = [UInt8](repeating: 0, count: 512)
    while true {
        let elapsed = Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
        guard elapsed < timeoutMs else { return .timeout }
        var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        guard poll(&p, 1, Int32(timeoutMs - elapsed)) > 0 else { return .timeout }
        let n = recv(fd, &buf, buf.count, 0)
        guard n > 0 else { return .timeout }
        let h = buf[0] >> 4 == 4 ? Int(buf[0] & 15) * 4 : 0
        if n >= h + 24, buf[h] == 0, Array(buf[(h + 8)..<(h + 24)]) == Array(pkt[8..<24]) {
            return .ms(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
        }
    }
}

/// The router in use now. Its hardware address tells two routers apart when both use the same network address.
func currentRouter() -> (ip: String, mac: String?)? {
    guard let s = SCDynamicStoreCreate(nil, "Hop" as CFString, nil, nil),
          let g = SCDynamicStoreCopyValue(s, "State:/Network/Global/IPv4" as CFString) as? [String: Any], let ip = g["Router"] as? String else { return nil }
    let v = (g["PrimaryService"] as? String).flatMap { SCDynamicStoreCopyValue(s, "State:/Network/Service/\($0)/IPv4" as CFString) as? [String: Any] }
    return (ip, v?["ARPResolvedIPAddress"] as? String == ip ? tidyMAC(v?["ARPResolvedHardwareAddress"] as? String) : nil)
}

/// Typical time to look up a website's address, using this Mac's own DNS servers.
func lookupTime() -> Double? {
    let sites = ["wikipedia.org", "github.com", "apple.com", "bbc.co.uk", "amazon.com", "netflix.com"]
    return median(sites.compactMap { site in
        guard let d = run("/usr/bin/dig", ["+tries=1", "+time=2", site]), let s = String(data: d, encoding: .utf8),
              let r = s.range(of: "Query time: [0-9]+", options: .regularExpression) else { return nil }
        return Double(s[r].dropFirst(12)) })
}

/// Total bytes received and sent on the interface that carries internet traffic, from the system's 64-bit counters.
func trafficCounters() -> (name: String, received: UInt64, sent: UInt64)? {
    guard let s = SCDynamicStoreCreate(nil, "Hop" as CFString, nil, nil),
          let d = SCDynamicStoreCopyValue(s, "State:/Network/Global/IPv4" as CFString) as? [String: Any],
          let name = d["PrimaryInterface"] as? String else { return nil }
    let index = if_nametoindex(name)
    guard index != 0 else { return nil }
    var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, Int32(index)]
    var len = 0
    guard sysctl(&mib, 6, nil, &len, nil, 0) == 0, len > 0 else { return nil }
    var buf = [UInt8](repeating: 0, count: len)
    guard sysctl(&mib, 6, &buf, &len, nil, 0) == 0 else { return nil }
    return buf.withUnsafeBytes { raw in
        var at = 0
        while at + 4 <= len {
            let size = Int(raw.loadUnaligned(fromByteOffset: at, as: UInt16.self))
            guard size > 0 else { break }
            if raw[at + 3] == UInt8(RTM_IFINFO2), at + MemoryLayout<if_msghdr2>.size <= len {
                let h = raw.loadUnaligned(fromByteOffset: at, as: if_msghdr2.self)
                if UInt32(h.ifm_index) == index { return (name, h.ifm_data.ifi_ibytes, h.ifm_data.ifi_obytes) }
            }
            at += size
        }
        return nil
    }
}

/// Asks the router to describe itself. Nil when it doesn't answer, because many routers have this turned off.
func identify(_ ip: String) -> RouterIdentity? {
    let fd = socket(AF_INET, SOCK_DGRAM, 0)
    guard fd >= 0 else { return nil }
    defer { close(fd) }
    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); addr.sin_family = sa_family_t(AF_INET); addr.sin_port = UInt16(1900).bigEndian
    guard inet_pton(AF_INET, ip, &addr.sin_addr) == 1 else { return nil }
    let msg = Array("M-SEARCH * HTTP/1.1\r\nHOST: \(ip):1900\r\nMAN: \"ssdp:discover\"\r\nMX: 1\r\nST: upnp:rootdevice\r\n\r\n".utf8)
    let ok = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
    guard ok == 0, send(fd, msg, msg.count, 0) > 0 else { return nil }
    var found: RouterIdentity?, seen = Set<String>(), buf = [UInt8](repeating: 0, count: 2048)
    let end = Date().addingTimeInterval(2.5)
    while seen.count < 4 {                       // a router can describe more than one device
        let left = Int32(end.timeIntervalSinceNow * 1000)
        var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        guard left > 0, poll(&p, 1, left) > 0 else { break }
        let n = recv(fd, &buf, buf.count, 0)
        guard n > 0 else { break }
        guard let u = descriptionURL(String(decoding: buf[..<n], as: UTF8.self), router: ip), seen.insert(u).inserted,
              let xml = run("/usr/bin/curl", ["-q", "-s", "-f", "-g", "--proto", "=http", "--noproxy", "*", "-m", "3", "--max-filesize", "200000", "--", u]) else { continue }
        let i = parseIdentity(xml)
        found = RouterIdentity(name: found?.name ?? i.name, wps: (found?.wps ?? false) || i.wps)
    }
    return found
}

func readWifi() -> WifiInfo? {
    guard let i = CWWiFiClient.shared().interface(), i.powerOn(), let c = i.wlanChannel() else { return nil }
    var w = WifiInfo()
    w.rssi = i.rssiValue(); w.noise = i.noiseMeasurement(); w.rate = i.transmitRate(); w.channel = c.channelNumber
    guard w.rssi != 0 else { return nil }
    switch c.channelBand { case .band2GHz: w.band = "2.4 GHz"; case .band5GHz: w.band = "5 GHz"; case .band6GHz: w.band = "6 GHz"; default: w.band = "Unknown" }
    switch c.channelWidth { case .width20MHz: w.width = "20 MHz"; case .width40MHz: w.width = "40 MHz"; case .width80MHz: w.width = "80 MHz"; case .width160MHz: w.width = "160 MHz"; default: w.width = "" }
    switch i.activePHYMode().rawValue { case 4: w.standard = "Wi-Fi 4"; case 5: w.standard = "Wi-Fi 5"; case 6: w.standard = "Wi-Fi 6"; case 7: w.standard = "Wi-Fi 7"; default: w.standard = "Older than Wi-Fi 4" }
    switch i.security() {
    case .none: w.security = "Open, no password"
    case .WEP, .dynamicWEP: w.security = "WEP, unsafe"
    case .wpaPersonal: w.security = "WPA, outdated"
    case .wpaPersonalMixed: w.security = "WPA/WPA2 mixed"
    case .wpa2Personal, .personal: w.security = "WPA2"
    case .wpa3Transition: w.security = "WPA2/WPA3"
    case .wpa3Personal: w.security = "WPA3"
    default: w.security = "Other" }
    return w
}

func run(_ path: String, _ args: [String], started: ((Process) -> Void)? = nil) -> Data? {
    let p = Process(), out = Pipe()
    p.executableURL = URL(fileURLWithPath: path); p.arguments = args
    p.standardOutput = out; p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return nil }
    started?(p)
    let d = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return p.terminationStatus == 0 ? d : nil
}
