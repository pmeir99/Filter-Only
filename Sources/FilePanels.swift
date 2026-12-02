import AppKit

@MainActor enum FilePanels {
    private(set) static var active = 0
    static let closed = Notification.Name("FilterOnlyFilePanelClosed")
    private static func started(_ panel: NSSavePanel) -> (Double,clock_t) {
        active += 1
        ResourceLog.shared.event("file-panel-open",["kind":panel is NSOpenPanel ? "open" : "save"])
        return (clockMS(),clock())
    }
    private static func ended(_ panel: NSSavePanel,_ start:(Double,clock_t)) {
        active -= 1
        let wall = max(0.001,clockMS()-start.0)
        ResourceLog.shared.event("file-panel-close",["kind":panel is NSOpenPanel ? "open" : "save","durationMS":wall,
            "appCPUPercent":100000*Double(clock()-start.1)/Double(CLOCKS_PER_SEC)/wall])
        NotificationCenter.default.post(name:closed,object:nil)
    }
    static func present(_ panel:NSSavePanel, completion:@escaping (NSApplication.ModalResponse)->Void) {
        let start = started(panel)
        let done: (NSApplication.ModalResponse)->Void = { response in
            completion(response)
            ended(panel,start)
        }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for:window,completionHandler:done) }
        else { panel.begin(completionHandler:done) }
    }
}
