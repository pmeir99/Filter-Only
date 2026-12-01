import Foundation

private struct RoutingSample: Codable {
    let file, decision, expected, route: String
    let totalMS, routingMS: Double
}
private struct RoutingBatch: Codable {
    let automatic: Bool, concurrency: Int, wallMS: Double, photosPerSecond: Double
    let samples: [RoutingSample]
}

func verifyRouting(_ photos: [Sample], policy: Policy, output: URL) async throws {
    var batches = [RoutingBatch]()
    for width in [1, 4] {
        for automatic in [false, true] {
            var settings = Settings()
            settings.automaticRouting = automatic
            let config = settings, started = clockMS()
            var rows = [RoutingSample]()
            try await withThrowingTaskGroup(of: RoutingSample.self) { group in
                func submit(_ sample: Sample) {
                    group.addTask {
                        let result = try await pipeline(sample.url, settings: config, policy: policy, overlapDetectors: width == 1)
                        let summary = result.summary
                        let duration = summary.wallBreakdown?.first(where: { $0.stage == "Choose photo route" })?.ms ?? 0
                        guard summary.decision != "Failed", !summary.reason.contains("Router unavailable") else {
                            throw FilterError.message(summary.reason)
                        }
                        return RoutingSample(file: sample.file, decision: summary.decision, expected: sample.expected(config),
                                             route: summary.reason, totalMS: summary.totalMS, routingMS: duration)
                    }
                }
                var pending = photos.makeIterator()
                for _ in 0..<width { if let next = pending.next() { submit(next) } }
                while let row = try await group.next() {
                    rows.append(row)
                    if let next = pending.next() { submit(next) }
                }
            }
            let wall = clockMS() - started
            batches.append(RoutingBatch(automatic: automatic, concurrency: width, wallMS: wall,
                                        photosPerSecond: Double(rows.count)*1000/wall, samples: rows.sorted { $0.file < $1.file }))
        }
    }
    try pretty(batches).write(to: output, atomically: true, encoding: .utf8)
}
