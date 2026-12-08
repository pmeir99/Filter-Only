import CoreGraphics
import Foundation

func clockMS() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000 }
struct Measurement: Codable, Sendable { let stage: String; let ms: Double }
struct Finding: Codable, Sendable {
    let source: String
    let score: Double?
    let box: [Double]
    init(_ source: String, _ score: Double?, _ rect: CGRect) {
        self.source = source; self.score = score
        box = [rect.minX, rect.minY, rect.width, rect.height]
    }
}
struct FrameRecord: Codable, Sendable {
    let index: Int, width: Int, height: Int
    let timestampSeconds: Double?
    let decision, reason: String
    let ms: Double
    let stages, models: [Measurement]
    let findings: [Finding]
    var expected: String? = nil
    var expectedFullyBlocked: Bool?
    var sourceFrame: Int?
    var outputTimestampSeconds: Double?
    var adult: AdultScreening?
    var personDetails: [PersonDetail]?
    var personDetailsError: String?
}

struct AdultScreening: Codable, Sendable {
    let illustrated, explicit, suggestive, score, threshold, ms, primaryScore: Double
    var artworkReviewed: Bool?
    let views: Int
    var blocksFrame: Bool { score >= threshold }
}

struct VideoMetrics: Codable, Sendable {
    let nominalFPS: Double?
    let durationSeconds: Double
    var limitedTo30FPS = false
    var sourceFrames = 0
    var droppedFrames = 0
    var clearFramesReplayed = 0
}

final class ScanTimings {
    private var started = clockMS()
    private(set) var phase = "analysis input"
    var stages = [Measurement](), models = [Measurement](), findings = [Finding]()
    var recognition: String?
    var collectPersonDetails = false
    var detailFaceAnchors: [PersonAnchor]?
    var referenceBodies, referenceStandaloneFaces: [CGRect]?
    var personDetails: [PersonDetail]?
    var personDetailsError: String?
    func next(_ name: String) {
        let now = clockMS()
        stages.append(Measurement(stage: phase, ms: now - started))
        started = now; phase = name
    }
    // Reference routines share this synchronous invocation; a frame never spans
    // an await while its model calls are attached to the thread's recorder.
    static func recording<T>(_ trace: ScanTimings, _ work: () throws -> T) rethrows -> T {
        let dict = Thread.current.threadDictionary
        let key = "FilterOnly.Trace"; let previous = dict[key]; dict[key] = trace
        defer { if let previous { dict[key] = previous } else { dict.removeObject(forKey: key) } }
        return try work()
    }
    static func measure<T>(_ name: String, _ work: () throws -> T) rethrows -> T {
        let start = clockMS()
        defer { (Thread.current.threadDictionary["FilterOnly.Trace"] as? ScanTimings)?.models.append(Measurement(stage: name, ms: clockMS() - start)) }
        return try work()
    }
}
struct Summary: Codable, Sendable {
    var file: String, settings: Settings, policy: Policy
    var build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "local"
    var os = ProcessInfo.processInfo.operatingSystemVersionString
    var hardware = machineModel()
    var compute = "Core ML .all; Vision uses system scheduling"
    var inputType = "", outputType = "", decision = "Failed", reason = ""
    var frames = 0, maskedFrames = 0
    var fullyBlockedFrames: Int?
    var inputMetadata: InputMetadata?
    var video: VideoMetrics?
    var stages = [Measurement](), models = [String: Double]()
    var wallBreakdown: [Measurement]?
    var totalMS = 0.0
    var expected: String?
    var expectedFrames: [String]?
    var expectedFullBlocks: [Bool]?
    var mismatchedFrames: [Int]?
}
private func machineModel() -> String {
    var size = 0
    guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 else { return "Mac" }
    var bytes = [CChar](repeating: 0, count: size)
    return sysctlbyname("machdep.cpu.brand_string", &bytes, &size, nil, 0) == 0 ? String(cString: bytes) : "Mac"
}

let json = JSONEncoder()
func pretty<T: Encodable>(_ value: T) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return (try? String(decoding: encoder.encode(value), as: UTF8.self)) ?? ""
}
