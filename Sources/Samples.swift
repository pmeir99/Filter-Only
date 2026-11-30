import Foundation
struct Sample: Codable {
    let name, file: String
    let people, skin: Bool
    let note: String
    let expectedFrames: [String]?
    var protectedFrameLabels: [Bool]? = nil
    var expectedAgeGroup: String? = nil
    var expectedPresentation: String? = nil
    var personReference: String? {
        guard let age = expectedAgeGroup, let appearance = expectedPresentation else { return nil }
        return age + " · " + appearance
    }
    var url: URL { Bundle.main.resourceURL!.appendingPathComponent("Samples/" + file) }
    func expected(_ target: Target) -> String {
        let hit = target == .both ? people || skin : (target == .people ? people : skin)
        return hit ? "Masked" : "Clear"
    }
    func expected(_ settings: Settings) -> String {
        if settings.nsfwBlock && protectedFrameLabels?.contains(true) == true { return "Masked" }
        return expected(settings.target)
    }
    func expectedFullBlocks(for settings: Settings) -> [Bool]? {
        protectedFrameLabels?.map { settings.nsfwBlock && $0 }
    }
    func expectedFrames(for settings: Settings) -> [String]? {
        guard let expectedFrames else { return nil }
        let blocks = expectedFullBlocks(for: settings)
        return expectedFrames.enumerated().map { index, regional in
            if blocks?[index] == true { return "Masked" }
            return regional == "Masked" ? expected(settings.target) : regional
        }
    }
    func allowsGalleryPreview(_ result: ResultFile) -> Bool {
        guard protectedFrameLabels?.contains(true) == true else { return true }
        return result.summary.settings.nsfwBlock && result.firstFrame?.adult?.blocksFrame == true &&
               result.firstFrame?.decision == "Masked" && result.originalPreview == nil && result.output != nil
    }
    static func all() throws -> [Sample] {
        let items = try JSONDecoder().decode([Sample].self, from: Data(contentsOf: Bundle.main.resourceURL!.appendingPathComponent("Samples/index.json")))
        for item in items {
            if let labels = item.protectedFrameLabels, labels.count != item.expectedFrames?.count || labels.isEmpty {
                throw FilterError.message("Invalid sample frame labels for " + item.file)
            }
        }
        return items
    }
}
struct BenchRow: Codable {
    let profile, pass: String
    let files, expectedMatches, falseMasks, missed, errors: Int
    let medianMS, p95MS: Double
}
func benchmarkRow(profile: Profile, pass: String, results: [Summary]) -> BenchRow {
    let times = results.filter { $0.decision != "Failed" }.map(\.totalMS).sorted()
    func quantile(_ q: Double) -> Double { times.isEmpty ? 0 : times[max(0,Int(ceil(Double(times.count)*q))-1)] }
    return BenchRow(profile:profile.rawValue,pass:pass,files:results.count,
                    expectedMatches:results.filter { $0.decision == $0.expected }.count,
                    falseMasks:results.filter { $0.decision == "Masked" && $0.expected == "Clear" }.count,
                    missed:results.filter { $0.decision == "Clear" && $0.expected == "Masked" }.count,
                    errors:results.filter { $0.decision == "Failed" }.count,medianMS:quantile(0.5),p95MS:quantile(0.95))
}
