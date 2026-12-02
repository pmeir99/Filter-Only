import Foundation

/// Serializes small JSON records directly to bounded segments. Export reads the
/// captured prefixes in blocks, allowing sampling to continue during a large export.
final class ResourceLog: @unchecked Sendable {
    static let shared = ResourceLog()
    private let lock = NSLock()
    private let folder: URL
    private let segmentBytes: Int, segmentCount: Int
    private var timer: DispatchSourceTimer?
    private var writer: FileHandle?
    private var parts = [URL]()
    private var length = 0
    private var helpers = [Int32: String]()
    private var previous = [Int32: (UInt64, Double)]()
    private var failure: String?
    var isEnabled: Bool { lock.withLock { writer != nil } }
    var lastError: String? { lock.withLock { failure } }
    init(folder: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Filter Only/Diagnostics"), segmentBytes: Int = 10_000_000, segmentCount: Int = 100) {
        self.folder = folder; self.segmentBytes = segmentBytes; self.segmentCount = segmentCount
    }
    func setEnabled(_ enabled: Bool) {
        lock.withLock {
            timer?.cancel(); timer = nil
            try? writer?.close(); writer = nil; previous.removeAll()
            guard enabled else { return }
            do {
                failure = nil
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                parts = try segments()
                try rotate()
                let clock = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
                clock.schedule(deadline: .now(), repeating: .seconds(1), leeway: .milliseconds(100))
                clock.setEventHandler { [weak self] in self?.sample() }
                timer = clock; clock.resume()
            } catch { failure = error.localizedDescription }
        }
    }
    private func segments() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "jsonl" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    private func rotate() throws {
        try writer?.close(); writer = nil
        while parts.count >= segmentCount {
            try FileManager.default.removeItem(at: parts[0]); parts.removeFirst()
        }
        let next = (parts.last.flatMap { UInt64($0.deletingPathExtension().lastPathComponent) } ?? 0) + 1
        let url = folder.appendingPathComponent(String(format: "%020llu.jsonl", next))
        try Data().write(to: url, options: .withoutOverwriting)
        parts.append(url); writer = try FileHandle(forWritingTo: url); length = 0
    }
    private func append(_ kind: String, _ fields: [String: Any]) {
        guard writer != nil else { return }
        do {
            var row = fields
            row["event"] = kind; row["unixSeconds"] = Date().timeIntervalSince1970
            row["monotonicMS"] = clockMS(); row["appPID"] = getpid()
            var data = try JSONSerialization.data(withJSONObject: row)
            data.append(10)
            guard data.count <= segmentBytes else { return }
            if data.count + length > segmentBytes { try rotate() }
            try writer?.write(contentsOf: data); length += data.count
        } catch {
            failure = error.localizedDescription
            try? writer?.close(); writer = nil; timer?.cancel(); timer = nil
        }
    }
    func event(_ kind: String, _ fields: @autoclosure () -> [String: Any]) {
        lock.withLock { if writer != nil { append(kind, fields()) } }
    }
    func launch(_ p: Process) throws {
        try p.run()
        let pid = p.processIdentifier, name = p.executableURL?.lastPathComponent ?? "helper"
        lock.withLock { helpers[pid] = name; append("helper-start", ["pid":pid,"name":name]) }
    }
    func finished(_ p: Process) {
        lock.withLock {
            let pid = p.processIdentifier
            helpers.removeValue(forKey: pid); previous.removeValue(forKey: pid)
            if !p.isRunning { append("helper-exit", ["pid":pid,"status":p.terminationStatus]) }
        }
    }
    private func sample() {
        lock.withLock {
            guard writer != nil else { return }
            var processes = helpers
            processes[getpid()] = "FilterOnly"
            for (pid, name) in processes {
                var c = FilterCounters()
                guard filterCounters(pid, &c) != 0 else { continue }
                let now = clockMS(), cpu = c.userNs + c.systemNs
                var fields: [String: Any] = ["pid":pid,"process":name,"userNS":c.userNs,"systemNS":c.systemNs,
                    "residentBytes":c.resident,"physicalFootprintBytes":c.footprint,"peakFootprintBytes":c.peak,
                    "wiredBytes":c.wired,"diskReadBytes":c.reads,"diskWrittenBytes":c.writes,"logicalWritesBytes":c.logicalWrites,
                    "pageIns":c.pageins,"interruptWakeups":c.wakes,"instructions":c.instructions,"cycles":c.cycles,
                    "threads":c.threads,"faults":c.faults,"contextSwitches":c.switches]
                if let (last, time) = previous[pid], cpu >= last, now > time {
                    fields["cpuPercentOneCore"] = Double(cpu-last) / ((now-time)*10_000)
                }
                if c.gpuAvailable != 0 { fields["kernelTaskGPUUtilisationRaw"] = c.gpuRaw }
                previous[pid] = (cpu, now)
                append("resources", fields)
            }
        }
    }
    func export(to url: URL) throws {
        let sources: [(FileHandle, UInt64)] = try lock.withLock {
            try writer?.synchronize()
            return try segments().map {
                let f = try FileHandle(forReadingFrom: $0)
                let size = try f.seekToEnd(); try f.seek(toOffset: 0)
                return (f,size)
            }
        }
        defer { for (f,_) in sources { try? f.close() } }
        guard !sources.isEmpty else { throw FilterError.message("No diagnostic records yet.") }
        let stage = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: stage) }
        try Data().write(to: stage)
        let out = try FileHandle(forWritingTo: stage)
        defer { try? out.close() }
        for (input,size) in sources {
            var left = size
            while left > 0 {
                guard let data = try input.read(upToCount: Int(min(65536,left))), !data.isEmpty else { throw ScanFailure.unsupported }
                try out.write(contentsOf: data); left -= UInt64(data.count)
            }
        }
        try out.synchronize()
        if FileManager.default.fileExists(atPath: url.path) { _ = try FileManager.default.replaceItemAt(url, withItemAt: stage) }
        else { try FileManager.default.moveItem(at: stage, to: url) }
    }
}

final class TransferMetrics: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = TransferMetrics()
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard request.url?.scheme == "https" else { completionHandler(nil); return }
        var redirected = request
        if request.url?.host != "api.github.com" { redirected.setValue(nil, forHTTPHeaderField: "Authorization") }
        completionHandler(redirected)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        for t in metrics.transactionMetrics {
            ResourceLog.shared.event("network", ["host":t.request.url?.host ?? "", "method":t.request.httpMethod ?? "",
                "protocol":t.networkProtocolName ?? "", "fetchType":t.resourceFetchType.rawValue,
                "sentHeaders":t.countOfRequestHeaderBytesSent,"sentBody":t.countOfRequestBodyBytesSent,
                "receivedHeaders":t.countOfResponseHeaderBytesReceived,"receivedBody":t.countOfResponseBodyBytesReceived])
        }
    }
}

func verifyDiagnosticLog(_ directory: URL) async throws {
    let folder = workRoot.appendingPathComponent("diagnostic-test")
    let log = ResourceLog(folder: folder, segmentBytes: 2048, segmentCount: 3)
    log.setEnabled(true)
    for i in 0..<120 { log.event("rotation-test", ["index":i,"padding":String(repeating:"a",count:96)]) }
    try await Task.sleep(nanoseconds: 1_200_000_000)
    log.setEnabled(false)
    log.event("disabled-marker", [:])
    let url = directory.appendingPathComponent("resource-log-test.jsonl")
    try log.export(to: url)
    let data = try Data(contentsOf: url)
    let text = String(decoding: data, as: UTF8.self)
    guard data.count <= 6144, !text.contains("disabled-marker"), text.contains("resources"), text.contains("physicalFootprintBytes") else {
        throw FilterError.message("Resource log sampling, size cap or toggle failed")
    }
    for line in text.split(separator: "\n") { _ = try JSONSerialization.jsonObject(with: Data(line.utf8)) }
}
