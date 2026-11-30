import Foundation
struct Sample: Codable {
    let name, file: String
    let people, skin: Bool
    let note: String
    let expectedFrames: [String]?
    var url: URL { Bundle.main.resourceURL!.appendingPathComponent("Samples/" + file) }
    func expected(_ target: Target) -> String {
        let hit = target == .both ? people || skin : (target == .people ? people : skin)
        return hit ? "Masked" : "Clear"
    }
    static func all() throws -> [Sample] {
        try JSONDecoder().decode([Sample].self,from:Data(contentsOf:Bundle.main.resourceURL!.appendingPathComponent("Samples/index.json")))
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
