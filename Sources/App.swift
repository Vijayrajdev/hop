import SwiftUI

@main struct HopApp: App {
    @NSApplicationDelegateAdaptor(KeepOpen.self) private var keepOpen
    @StateObject private var m = Monitor()
    var body: some Scene {
        Window("Hop", id: "main") { ContentView(m: m) }.defaultSize(width: 1040, height: 900).windowStyle(.hiddenTitleBar)
        MenuBarExtra { MenuPanel(m: m) } label: {
            Image(nsImage: menuImage(log: m.trafficLog, now: m.traffic, warn: m.phase == .idle && m.verdict.level == .warn))
        }.menuBarExtraStyle(.window)
    }
}
