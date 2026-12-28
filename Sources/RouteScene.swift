import SwiftUI
import SceneKit

enum Stop: Int, CaseIterable, Identifiable { case mac, router, internet
    var id: Int { rawValue }
    var name: String { ["This Mac", "Router", "Internet"][rawValue] } }

struct RouteState: Equatable {
    var routerMs: Double?, netMs: Double?
    var traffic = Traffic()
    var recent: [Double] = []
    var selected = Stop.router
    var still = false
}

func ns(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a) }

func bitmap(_ w: CGFloat, _ h: CGFloat, scale: CGFloat = 3, _ draw: () -> Void) -> NSImage {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(w * scale), pixelsHigh: Int(h * scale), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: w, height: h)
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    draw(); NSGraphicsContext.restoreGraphicsState()
    let i = NSImage(size: rep.size); i.addRepresentation(rep); return i
}

/// The 3D model of the route: Mac, router and internet, joined by a download lane and an upload lane.
final class RouteScene: NSObject, SCNSceneRendererDelegate {
    let scene = SCNScene(), rig = SCNNode(), camera = SCNNode()
    private var stops: [SCNNode] = [], rims: [SCNMaterial] = [], lanes: [[SCNMaterial]] = [[], []]
    private var legLabels: [SCNNode] = [], packets: [[SCNNode]] = [[], []]
    private let globe = SCNNode(), screen = SCNMaterial(), pulse = SCNNode()
    private var shown: RouteState?, hovered: Stop?
    private let lock = NSLock()
    private var target = Traffic(), still = false          // read on the render thread
    private var travel = [0.0, 0.0], pace = [0.1, 0.1], lastTime = 0.0
    private let order = [0, 6, 3, 9, 1, 7, 4, 10, 2, 8, 5, 11]
    private static let xs = [-4.7, 0.0, 4.7]

    override init() {
        super.init()
        scene.background.contents = ns(0x01183B)
        scene.lightingEnvironment.contents = bitmap(256, 128, scale: 1) {
            NSGradient(colors: [ns(0x01183B), ns(0x3C7FE5), ns(0xEAF1FF)])!.draw(in: NSRect(x: 0, y: 0, width: 256, height: 128), angle: 90)
            NSColor.white.setFill(); NSRect(x: 30, y: 84, width: 60, height: 26).fill(); NSRect(x: 160, y: 90, width: 40, height: 20).fill() }
        scene.lightingEnvironment.intensity = 1.1

        let cam = SCNCamera(); cam.projectionDirection = .horizontal; cam.fieldOfView = 46; cam.zFar = 60
        camera.camera = cam; camera.position = SCNVector3(0, 5.0, 15.4); camera.look(at: SCNVector3(0, 0.75, 0))
        rig.addChildNode(camera); scene.rootNode.addChildNode(rig)
        let key = SCNLight(); key.type = .directional; key.intensity = 900; key.castsShadow = true; key.shadowRadius = 8; key.shadowColor = NSColor.black.withAlphaComponent(0.5)
        let k = SCNNode(); k.light = key; k.eulerAngles = SCNVector3(-0.95, 0.5, 0); scene.rootNode.addChildNode(k)

        let floor = SCNFloor(); floor.reflectivity = 0.06; floor.reflectionFalloffEnd = 1.8; floor.reflectionCategoryBitMask = 1
        let fm = SCNMaterial(); fm.lightingModel = .constant; fm.diffuse.contents = ns(0x01183B); floor.materials = [fm]
        scene.rootNode.addChildNode(SCNNode(geometry: floor))

        for s in Stop.allCases { addStop(s) }
        buildMac(stops[0]); buildRouter(stops[1]); buildGlobe(stops[2])
        for leg in 0..<2 { for lane in 0..<2 { addLane(leg, lane) }
            let l = SCNNode(); l.position = SCNVector3((Self.xs[leg] + Self.xs[leg + 1]) / 2, 2.35, 0); l.constraints = [SCNBillboardConstraint()]
            scene.rootNode.addChildNode(l); legLabels.append(l) }
        addPackets()

        let ring = SCNTorus(ringRadius: 1.5, pipeRadius: 0.02); ring.firstMaterial = glow(ns(0x3C7FE5))
        pulse.geometry = ring; pulse.position = SCNVector3(0, 0.03, 0); pulse.opacity = 0; scene.rootNode.addChildNode(pulse)
    }

    // MARK: Models
    private func pbr(_ c: NSColor, metal: CGFloat = 0.1, rough: CGFloat = 0.35) -> SCNMaterial {
        let m = SCNMaterial(); m.lightingModel = .physicallyBased; m.diffuse.contents = c; m.metalness.contents = metal; m.roughness.contents = rough; return m }
    private func glow(_ c: NSColor) -> SCNMaterial { let m = SCNMaterial(); m.lightingModel = .constant; m.diffuse.contents = c; return m }
    private func box(_ w: CGFloat, _ h: CGFloat, _ l: CGFloat, _ r: CGFloat, _ m: SCNMaterial) -> SCNNode {
        let b = SCNBox(width: w, height: h, length: l, chamferRadius: r); b.chamferSegmentCount = 6; b.materials = [m]; return SCNNode(geometry: b) }

    private func addStop(_ s: Stop) {
        let base = SCNNode(); base.name = "stop\(s.rawValue)"; base.position = SCNVector3(Self.xs[s.rawValue], 0, 0)
        let disc = SCNCylinder(radius: 1.45, height: 0.16); disc.radialSegmentCount = 72; disc.materials = [pbr(ns(0x0A2C66), metal: 0.3, rough: 0.3)]
        let d = SCNNode(geometry: disc); d.position.y = 0.08; base.addChildNode(d)
        let rim = SCNTorus(ringRadius: 1.45, pipeRadius: 0.035); rim.ringSegmentCount = 96
        let rm = glow(ns(0x3C7FE5)); rim.materials = [rm]; rims.append(rm)
        let r = SCNNode(geometry: rim); r.position.y = 0.16; base.addChildNode(r)
        let model = SCNNode(); model.name = "model"; model.position.y = 0.16; base.addChildNode(model)
        let l = SCNNode(); setLabel(l, big: s.name, small: nil, height: 0.36); l.position = SCNVector3(-0.11 * Self.xs[s.rawValue], -0.02, 2.75); l.constraints = [SCNBillboardConstraint()]
        base.addChildNode(l); scene.rootNode.addChildNode(base); stops.append(base)
    }
    private func model(_ n: SCNNode) -> SCNNode { n.childNode(withName: "model", recursively: false)! }

    private func buildMac(_ n: SCNNode) {
        let m = model(n), metal = pbr(ns(0xC9D6EA), metal: 0.85, rough: 0.3)
        let deck = box(1.9, 0.09, 1.25, 0.04, metal); deck.position = SCNVector3(0, 0.05, 0.2); m.addChildNode(deck)
        let keys = box(1.6, 0.02, 0.55, 0.01, pbr(ns(0x01183B), rough: 0.6)); keys.position = SCNVector3(0, 0.1, 0.05); m.addChildNode(keys)
        let hinge = SCNNode(); hinge.position = SCNVector3(0, 0.08, -0.42); hinge.eulerAngles.x = -0.28
        let lid = box(1.9, 1.24, 0.06, 0.03, metal); lid.position = SCNVector3(0, 0.62, 0); hinge.addChildNode(lid)
        screen.lightingModel = .constant; screen.diffuse.contents = ns(0x01183B)
        let p = SCNPlane(width: 1.76, height: 1.1); p.cornerRadius = 0.04; p.materials = [screen]
        let f = SCNNode(geometry: p); f.position = SCNVector3(0, 0.62, 0.034); hinge.addChildNode(f)
        m.addChildNode(hinge)
    }
    private func buildRouter(_ n: SCNNode) {
        let m = model(n), shell = pbr(ns(0xEAF1FF), rough: 0.25), dark = pbr(ns(0x01183B), metal: 0.4, rough: 0.3)
        let b = box(1.8, 0.34, 1.1, 0.12, shell); b.position.y = 0.22; m.addChildNode(b)
        let face = box(1.5, 0.12, 0.02, 0.01, dark); face.position = SCNVector3(0, 0.2, 0.555); m.addChildNode(face)
        for i in 0..<5 { let led = SCNNode(geometry: SCNSphere(radius: 0.028)); led.geometry!.materials = [glow(i == 0 ? .white : ns(0x3C7FE5))]
            led.position = SCNVector3(-0.5 + Double(i) * 0.25, 0.2, 0.57); m.addChildNode(led)
            if i > 0 { led.runAction(.repeatForever(.sequence([.wait(duration: 0.4 + Double(i) * 0.37), .fadeOpacity(to: 0.25, duration: 0.1), .fadeOpacity(to: 1, duration: 0.15)]))) } }
        for side in [-1.0, 1.0] { let a = SCNCapsule(capRadius: 0.055, height: 1.25); a.materials = [pbr(ns(0xA9C8FA), metal: 0.3, rough: 0.3)]
            let an = SCNNode(geometry: a); an.position = SCNVector3(side * 0.78, 0.85, -0.42); an.eulerAngles.z = CGFloat(-side * 0.16); m.addChildNode(an) }
    }
    private func buildGlobe(_ n: SCNNode) {
        let tex = bitmap(1024, 512, scale: 1) {
            ns(0x0A3A8C).setFill(); NSRect(x: 0, y: 0, width: 1024, height: 512).fill()
            for row in 1..<22 { let y = CGFloat(row) / 22 * 512
                for col in 0..<44 { let x = (CGFloat(col) + (row % 2 == 0 ? 0 : 0.5)) / 44 * 1024
                    let land = sin(Double(col) * 0.55 + Double(row) * 0.3) + cos(Double(row) * 0.62 - Double(col) * 0.27) > 0.25
                    (land ? NSColor.white : ns(0x3C7FE5)).setFill(); let r: CGFloat = land ? 6 : 2.5
                    NSBezierPath(ovalIn: NSRect(x: x - r, y: y - r, width: r * 2, height: r * 2)).fill() } } }
        let s = SCNSphere(radius: 0.86); s.segmentCount = 72
        let m = pbr(.white, metal: 0.1, rough: 0.35); m.diffuse.contents = tex; m.emission.contents = tex; m.emission.intensity = 0.35; s.materials = [m]
        globe.geometry = s; globe.position.y = 1.0
        let holder = model(n); holder.addChildNode(globe)
        let ring = SCNTorus(ringRadius: 1.16, pipeRadius: 0.014); ring.ringSegmentCount = 96; ring.materials = [glow(ns(0xEAF1FF, 0.75))]
        let rn = SCNNode(geometry: ring); rn.position.y = 1.0; rn.eulerAngles = SCNVector3(0.35, 0, 0.38); holder.addChildNode(rn)
        let sat = SCNNode(geometry: SCNSphere(radius: 0.06)); sat.geometry!.materials = [glow(.white)]; sat.position.x = 1.16
        let spin = SCNNode(); spin.name = "orbit"; spin.addChildNode(sat); rn.addChildNode(spin)
    }

    // MARK: Lanes and moving data
    private func point(_ leg: Int, _ lane: Int, _ t: Double) -> SCNVector3 {
        let a = Self.xs[leg] + 1.2, b = Self.xs[leg + 1] - 1.2
        return SCNVector3(a + (b - a) * t, 0.3 + 1.15 * 4 * t * (1 - t), lane == 0 ? 0.24 : -0.24) }

    private func addLane(_ leg: Int, _ lane: Int) {
        let n = 40, sides = 12, r = 0.05
        var v: [SCNVector3] = [], no: [SCNVector3] = [], idx: [Int32] = []
        for i in 0...n { let t = Double(i) / Double(n), p = point(leg, lane, t), q = point(leg, lane, t + 0.001)
            let dx = Double(q.x - p.x), dy = Double(q.y - p.y), l = (dx * dx + dy * dy).squareRoot(), nx = -dy / l, ny = dx / l
            for s in 0..<sides { let a = Double(s) / Double(sides) * 2 * .pi, c = cos(a), d = sin(a)
                no.append(SCNVector3(nx * c, ny * c, d)); v.append(SCNVector3(Double(p.x) + nx * c * r, Double(p.y) + ny * c * r, Double(p.z) + d * r)) } }
        for i in 0..<n { for s in 0..<sides { let a = Int32(i * sides + s), b = Int32(i * sides + (s + 1) % sides), c = a + Int32(sides), d = b + Int32(sides)
            idx += [a, b, c, b, d, c] } }
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: v), SCNGeometrySource(normals: no)], elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
        let m = pbr(ns(0x3C7FE5), metal: 0.2, rough: 0.2); m.isDoubleSided = true; m.emission.contents = ns(0x3C7FE5); m.emission.intensity = 0.35; m.transparency = 0.8
        g.materials = [m]; lanes[leg].append(m); scene.rootNode.addChildNode(SCNNode(geometry: g))
    }

    private func addPackets() {
        for lane in 0..<2 {
            let c = lane == 0 ? NSColor.white : ns(0xA9C8FA)
            let mid = c.blended(withFraction: 0.45, of: .black)!, halo = bitmap(64, 64, scale: 2) { NSColor.black.setFill(); NSRect(x: 0, y: 0, width: 64, height: 64).fill()   // black adds nothing
                NSGradient(colors: [mid, c.blended(withFraction: 0.85, of: .black)!, .black], atLocations: [0, 0.45, 1], colorSpace: .sRGB)!.draw(in: NSBezierPath(ovalIn: NSRect(x: 0, y: 0, width: 64, height: 64)), relativeCenterPosition: .zero) }
            for _ in order { let ball = SCNNode(geometry: SCNSphere(radius: 0.085)); ball.geometry!.materials = [glow(c)]
                let p = SCNPlane(width: 0.62, height: 0.62), pm = glow(c); pm.diffuse.contents = halo; pm.blendMode = .add; pm.writesToDepthBuffer = false; p.materials = [pm]
                let h = SCNNode(geometry: p); h.constraints = [SCNBillboardConstraint()]; h.castsShadow = false; h.categoryBitMask = 2; ball.addChildNode(h)
                scene.rootNode.addChildNode(ball); packets[lane].append(ball) } }
        place()
    }
    private lazy var orbit = globe.parent?.childNode(withName: "orbit", recursively: true)
    static func visibleCount(_ mbps: Double) -> Int { min(12, 1 + Int((mbps / 5).rounded(.up))) }
    private func place() {
        lock.lock(); let t = target; lock.unlock()
        for lane in 0..<2 {
            let count = Self.visibleCount(lane == 0 ? t.down : t.up)
            for (i, node) in packets[lane].enumerated() {
                let hide = order[i] >= count; if node.isHidden != hide { node.isHidden = hide }
                if hide { continue }
                var u = (travel[lane] + Double(i) / Double(order.count)).truncatingRemainder(dividingBy: 1)
                if lane == 0 { u = 1 - u }                       // downloads travel towards the Mac
                let leg = u < 0.5 ? 0 : 1, f = min(1, max(0, u * 2 - Double(leg)))
                node.position = point(leg, lane, f)
                let k = min(1, sin(.pi * f) * 4); node.scale = SCNVector3(k, k, k) } }
    }
    func renderer(_ r: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        let dt = min(0.1, lastTime == 0 ? 0 : time - lastTime); lastTime = time
        lock.lock(); let t = target, s = still; lock.unlock()
        guard !s, !frozen else { return }                // moving nothing lets SceneKit stop drawing
        for (lane, v) in [t.down, t.up].enumerated() {
            let want = 0.07 + 0.33 * min(1, log10(1 + v) / 2)
            pace[lane] += (want - pace[lane]) * min(1, dt * 3); travel[lane] = (travel[lane] + pace[lane] * dt).truncatingRemainder(dividingBy: 1) }
        globe.eulerAngles.y += CGFloat(dt * 0.25)
        orbit?.eulerAngles.y += CGFloat(dt * 0.9)
        place()
    }

    // MARK: Updates
    private func setLabel(_ n: SCNNode, big: String, small: String?, height: CGFloat) {
        let f1 = NSFont.systemFont(ofSize: 44, weight: .heavy, width: .expanded), f2 = NSFont.systemFont(ofSize: 25, weight: .semibold)
        let a = NSAttributedString(string: big, attributes: [.font: f1, .foregroundColor: NSColor.white])
        let b = small.map { NSAttributedString(string: $0, attributes: [.font: f2, .foregroundColor: ns(0xD6E4FC)]) }
        let sa = a.size(), sb = b?.size() ?? .zero, w = ceil(max(sa.width, sb.width)) + 8, h = ceil(sa.height + sb.height)
        let img = bitmap(w, h, scale: 2) { a.draw(at: NSPoint(x: (w - sa.width) / 2, y: sb.height)); b?.draw(at: NSPoint(x: (w - sb.width) / 2, y: 0)) }
        let p = SCNPlane(width: height * w / h, height: height), m = glow(.white); m.diffuse.contents = img; m.readsFromDepthBuffer = false; m.writesToDepthBuffer = false
        p.materials = [m]; n.geometry = p; n.renderingOrder = 50; n.castsShadow = false; n.categoryBitMask = 2
    }

    /// Holds the picture still while Hop isn't the app in use. Numbers still change.
    var frozen = false { didSet { scene.isPaused = frozen; if frozen { pulse.removeAllActions(); pulse.opacity = 0 }; lastTime = 0 } }
    func update(_ s: RouteState) {
        lock.lock(); target = s.traffic; still = s.still; lock.unlock()
        let old = shown; shown = s
        for (leg, pair) in [(s.routerMs, 50.0, "Wi-Fi"), (s.netMs, 150.0, "Internet")].enumerated() {
            let was = leg == 0 ? old?.routerMs : old?.netMs, slow = (pair.0 ?? 0) > pair.1
            // Speed is the main number: download on the first arc, upload on the second. Lag sits below.
            let speed = { (t: Traffic) in leg == 0 ? "↓ \(mbps(t.down)) Mbps" : "↑ \(mbps(t.up)) Mbps" }
            if old == nil || old.map({ speed($0.traffic) }) != speed(s.traffic) || was.map({ Int($0.rounded()) }) != pair.0.map({ Int($0.rounded()) }) {
                setLabel(legLabels[leg], big: speed(s.traffic), small: "\(pair.2) \(pair.0.map { "\(Int($0.rounded())) ms" } ?? "– ms")\(slow ? ", slow" : "")", height: 0.86)
                for m in lanes[leg] { m.diffuse.contents = ns(slow ? 0xED1F7E : 0x3C7FE5); m.emission.contents = m.diffuse.contents } } }
        if old?.recent != s.recent { screen.diffuse.contents = screenImage(s) }
        if old?.selected != s.selected { style(animated: old != nil && !s.still) }
        if s.still || frozen { place() }
        if !s.still, !frozen, old?.recent != s.recent, s.routerMs != nil {      // a ring spreads from the router with each reading
            pulse.removeAllActions(); pulse.scale = SCNVector3(1, 1, 1); pulse.opacity = 0.9
            pulse.runAction(.group([.scale(to: 1.7, duration: 1.4), .fadeOut(duration: 1.4)])) }
    }
    func hover(_ s: Stop?) { if s != hovered { hovered = s; style(animated: true) } }
    private func style(animated: Bool) {
        SCNTransaction.begin(); SCNTransaction.animationDuration = animated ? 0.3 : 0
        for s in Stop.allCases { let sel = shown?.selected == s, hov = hovered == s, m = model(stops[s.rawValue])
            rims[s.rawValue].diffuse.contents = sel || hov ? NSColor.white : ns(0x3C7FE5)
            m.position.y = sel ? 0.34 : 0.16; let k = hov ? 1.07 : 1.0; m.scale = SCNVector3(k, k, k) }
        SCNTransaction.commit()
    }
    /// The laptop's screen draws the real recent download speed.
    private func screenImage(_ s: RouteState) -> NSImage {
        bitmap(352, 220, scale: 1.5) {
            NSGradient(starting: ns(0x01183B), ending: ns(0x0B357C))!.draw(in: NSRect(x: 0, y: 0, width: 352, height: 220), angle: 90)
            NSAttributedString(string: "↓ \(mbps(s.traffic.down)) Mbps", attributes: [.font: NSFont.systemFont(ofSize: 34, weight: .heavy, width: .expanded), .foregroundColor: NSColor.white]).draw(at: NSPoint(x: 22, y: 160))
            let v = Array(s.recent.suffix(20)), top = max(5, v.max() ?? 5)
            for (i, x) in v.enumerated() { let h = max(4, CGFloat(x / top) * 120)
                (i == v.count - 1 ? NSColor.white : ns(0x3C7FE5)).setFill()
                NSBezierPath(roundedRect: NSRect(x: 22 + CGFloat(i) * 15.6, y: 22, width: 10.5, height: h), xRadius: 3, yRadius: 3).fill() } }
    }
}

final class StageView: SCNView {
    var route: RouteScene!, onSelect: ((Stop) -> Void)?, still = false
    static let calm = 15, smooth = 30                 // frames a second: smooth only while the pointer is on the scene
    private var yaw = 0.0, pitch = 0.0, lean = CGPoint.zero, moved = false
    override var mouseDownCanMoveWindow: Bool { false }
    override func scrollWheel(with e: NSEvent) { nextResponder?.scrollWheel(with: e) }
    override func updateTrackingAreas() { trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)); super.updateTrackingAreas() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow()
        let c = NotificationCenter.default; c.removeObserver(self)
        if let w = window { c.addObserver(self, selector: #selector(visibility), name: NSWindow.didChangeOcclusionStateNotification, object: w) }
        for n in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] { c.addObserver(self, selector: #selector(visibility), name: n, object: nil) }
        if let clip = enclosingScrollView?.contentView { clip.postsBoundsChangedNotifications = true; c.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: clip) }
        visibility() }
    private var seen = true
    @objc private func scrolled() { let v = visibleRect.height > 60; if v != seen { seen = v; visibility() } }
    /// Moves only while Hop is the app in use and its window can be seen. Otherwise the 3D scene costs almost nothing.
    @objc private func visibility() {
        let on = NSApp.isActive && window?.occlusionState.contains(.visible) == true && !still && seen
        route.frozen = !on; isPlaying = on; rendersContinuously = on }
    func setStill(_ s: Bool) { if s != still { still = s; visibility() } }

    private func stop(at e: NSEvent) -> Stop? {
        for h in hitTest(convert(e.locationInWindow, from: nil), options: [.searchMode: SCNHitTestSearchMode.all.rawValue]) {
            var n: SCNNode? = h.node
            while let x = n { if let s = x.name, s.hasPrefix("stop"), let i = Int(s.dropFirst(4)) { return Stop(rawValue: i) }; n = x.parent } }
        return nil }
    private func aim(_ time: Double) {
        SCNTransaction.begin(); SCNTransaction.animationDuration = still ? 0 : time; SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeOut)
        route.rig.eulerAngles = SCNVector3(-pitch - Double(lean.y) * 0.05, -yaw - Double(lean.x) * 0.12, 0); SCNTransaction.commit() }
    private var lastLook = 0.0
    override func mouseMoved(with e: NSEvent) {
        guard e.timestamp - lastLook > 0.1 else { return }; lastLook = e.timestamp      // finding what is under the pointer is slow
        let p = convert(e.locationInWindow, from: nil), s = stop(at: e)
        route.hover(s); (s == nil ? NSCursor.openHand : NSCursor.pointingHand).set()
        if !still { lean = CGPoint(x: p.x / max(1, bounds.width) * 2 - 1, y: p.y / max(1, bounds.height) * 2 - 1); aim(0.35) } }
    override func mouseEntered(with e: NSEvent) { preferredFramesPerSecond = Self.smooth }
    override func mouseExited(with e: NSEvent) { preferredFramesPerSecond = Self.calm; route.hover(nil); NSCursor.arrow.set(); lean = .zero; aim(0.6) }
    override func mouseDown(with e: NSEvent) { moved = false; if e.clickCount == 2, stop(at: e) == nil { yaw = 0; pitch = 0; aim(0.6) } }
    override func mouseDragged(with e: NSEvent) { moved = moved || abs(e.deltaX) + abs(e.deltaY) > 1; NSCursor.closedHand.set()
        yaw = min(1.1, max(-1.1, yaw + Double(e.deltaX) * 0.006)); pitch = min(0.6, max(-0.2, pitch + Double(e.deltaY) * 0.005)); aim(0.08) }
    override func mouseUp(with e: NSEvent) { if !moved, let s = stop(at: e) { onSelect?(s) } }
}

struct RouteView: NSViewRepresentable {
    let state: RouteState
    let select: (Stop) -> Void
    func makeCoordinator() -> RouteScene { RouteScene() }
    func makeNSView(context: Context) -> StageView {
        let v = StageView(); v.route = context.coordinator; v.scene = v.route.scene; v.pointOfView = v.route.camera; v.delegate = v.route
        v.antialiasingMode = .multisampling4X; v.preferredFramesPerSecond = StageView.calm; v.backgroundColor = ns(0x01183B)
        return v }
    func updateNSView(_ v: StageView, context: Context) { v.onSelect = select; v.setStill(state.still); v.route.update(state) }
}
