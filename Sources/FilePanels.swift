import AppKit

struct PanelCPUReading {
    let time: Double
    let samples: [PanelProcessCPU]
    init() {
        time = clockMS()
        var rows = [PanelProcessCPU](repeating:PanelProcessCPU(),count:128)
        let count = rows.withUnsafeMutableBufferPointer { filterPanelProcesses($0.baseAddress,Int32($0.count)) }
        samples = Array(rows.prefix(Int(count)))
    }
    func changes() -> [String:Double] {
        let end = PanelCPUReading(), duration = max(1,end.time-time)
        var result = [String:Double]()
        for row in end.samples {
            guard let old = samples.first(where:{ $0.pid == row.pid && $0.category == row.category }), row.cpuNs >= old.cpuNs else { continue }
            let name = row.category == 1 ? "panelServices" : "thumbnailServices"
            result[name,default:0] += Double(row.cpuNs-old.cpuNs) / (duration*10000)
        }
        return result
    }
}

@MainActor enum FilePanels {
    private(set) static var active = 0
    static let closed = Notification.Name("FilterOnlyFilePanelClosed")
    private static func started(_ panel: NSSavePanel) -> (Double,clock_t,PanelCPUReading?) {
        active += 1
        ResourceLog.shared.event("file-panel-open",["kind":panel is NSOpenPanel ? "open" : "save"])
        return (clockMS(),clock(),ResourceLog.shared.isEnabled ? PanelCPUReading() : nil)
    }
    private static func ended(_ panel: NSSavePanel,_ start:(Double,clock_t,PanelCPUReading?)) {
        active -= 1
        let wall = max(0.001,clockMS()-start.0)
        ResourceLog.shared.event("file-panel-close",["kind":panel is NSOpenPanel ? "open" : "save","durationMS":wall,"systemServiceCPUPercent":start.2?.changes() ?? [:],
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
