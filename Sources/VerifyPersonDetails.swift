import CoreImage
import CoreVideo
import Foundation

private struct DetailLatency: Codable {
    let count: Int
    let medianMS, p95MS: Double

    init(_ values: [Double]) {
        let sorted = values.sorted()
        count = sorted.count
        medianMS = sorted[(sorted.count - 1) / 2]
        p95MS = sorted[Int(ceil(Double(sorted.count) * 0.95)) - 1]
    }
}

private struct DetailObservation: Codable {
    let control: String
    let expectedAge, expectedPresentation, ageGroup, presentation: String
    let box: [Double]
    let faceBox: [Double]?
}

private struct DetailsBenchmark: Codable {
    let hardware, os: String
    let observations: [DetailObservation]
    let age, appearance: DetailAccuracy
    let timings: [String: DetailLatency]
}

private struct DetailAccuracy: Codable {
    let matched, unknown, wrong: Int

    init(_ observations: [DetailObservation], prediction: KeyPath<DetailObservation, String>,
         expected: KeyPath<DetailObservation, String>) {
        matched = observations.filter { $0[keyPath: prediction] == $0[keyPath: expected] }.count
        unknown = observations.filter { $0[keyPath: prediction] == "Unknown" }.count
        wrong = observations.count - matched - unknown
    }
}

private func checkDetails(_ condition: Bool, _ message: String) throws {
    if !condition { throw FilterError.message(message) }
}

private func attributeCalls(_ frame: FrameRecord) -> [Measurement] {
    frame.models.filter { $0.stage == "FaceAttributes inference" }
}

// Test opposing directions of ambiguity. Neither an overlapping body nor a second
// face inside one body is enough evidence for transferring a label between people.
private func verifyFaceAssignments() throws {
    let left = CGRect(x: 0, y: 0, width: 0.4, height: 1)
    let right = left.offsetBy(dx: 0.6, dy: 0)
    let overlap = left.offsetBy(dx: 0.1, dy: 0)
    let a = CGRect(x: 0.2, y: 0.7, width: 0.1, height: 0.15)
    let b = a.offsetBy(dx: 0.6, dy: 0)
    try checkDetails(assignPersonFaces(bodies: [left, right], faces: [b, a]) == [1, 0], "Face association crossed two people")
    try checkDetails(assignPersonFaces(bodies: [left, right], faces: [b]) == [nil, 0], "Assigned a face to a faceless person")
    try checkDetails(assignPersonFaces(bodies: [left, overlap], faces: [a]) == [nil, nil], "Ambiguous body association accepted")
    try checkDetails(assignPersonFaces(bodies: [left], faces: [a, a.offsetBy(dx: -0.13, dy: 0)]) == [nil], "Competing faces assigned to one body")
}

// Simulate repeated movie crops, a changed crop, and a return to the first.
private func verifyAttributeCache() throws {
    let cache = FaceAttributeCache()
    var buffer: CVPixelBuffer?
    guard CVPixelBufferCreate(nil, 128, 128, kCVPixelFormatType_32BGRA, nil, &buffer) == kCVReturnSuccess,
          let buffer else { throw ScanFailure.unsupported }
    func fill(_ color: UInt8) throws {
        guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { throw ScanFailure.unsupported }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { throw ScanFailure.unsupported }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        memset(base, 0, 128 * stride)
        base.storeBytes(of: color, as: UInt8.self)
    }
    var calls = 0
    func lookup() -> String {
        cache.resolve(buffer) {
            calls += 1
            return (ageBand: String(calls), appearance: "Unknown")
        }.ageBand
    }
    try fill(11)
    try checkDetails(lookup() == "1" && lookup() == "1", "An identical face crop missed the cache")
    try fill(12)
    try checkDetails(lookup() == "2", "A different crop received a stale cached estimate")
    try fill(11)
    try checkDetails(lookup() == "1" && calls == 2, "Repeated crops lost their original estimates")
}

private func verifyAttributeBoundaries(_ policy: Policy) throws {
    // Age-group and appearance confidence are independent. A near-boundary or
    // weak estimate for either field must not discard the other field.
    let borderlineOffset = min(1, policy.attributeAgeMargin / 2)
    let clearlyYoung = 17 - policy.attributeAgeMargin
    for (age, under18, female, ageBand, appearance) in [
        (18 - borderlineOffset, 0.99, 0.99, "Unknown", "Female"),
        (18 + borderlineOffset, 0.01, 0.01, "Unknown", "Male"),
        (clearlyYoung, policy.attributeAgeConfidence - 0.01, 0.01, "Unknown", "Male"),
        (35.0, 0.01, 0.52, "Adult", "Unknown"),
        (clearlyYoung, 0.99, 0.52, "Child", "Unknown")
    ] {
        let labels = try faceAttributeLabels(age: age, under18: under18, female: female, male: 1 - female, policy: policy)
        try checkDetails(labels.ageBand == ageBand && labels.appearance == appearance,
                         "Confidence or age boundary changed the independent labels")
    }
}

private func sameTreatment(_ first: ResultFile, _ second: ResultFile) throws {
    guard let a = first.output, let b = second.output,
          let imageA = CIImage(contentsOf: a), let imageB = CIImage(contentsOf: b),
          first.summary.decision == second.summary.decision, imageA.extent == imageB.extent else {
        throw FilterError.message("Enabling person details changed the decision or output dimensions.")
    }
    let firstPixels = verificationPixels(imageA, topRect: unit)
    let secondPixels = verificationPixels(imageB, topRect: unit)
    try checkDetails(!firstPixels.isEmpty && firstPixels == secondPixels,
                     "Enabling person details changed exported pixels in " + first.summary.file)
}

func verifyPersonDetails(_ samples: [Sample], policy: Policy, fixtures: URL, report: URL) async throws {
    try verifyFaceAssignments()
    try verifyAttributeBoundaries(policy)
    try verifyAttributeCache()
    func sample(_ file: String) throws -> URL {
        guard let found = samples.first(where: { $0.file == file }) else { throw FilterError.message("Missing " + file) }
        return found.url
    }

    let woman = try sample("portrait.jpg")
    let jemison = try sample("jemison.webp")
    let child = fixtures.appendingPathComponent("qa-child.jpg")
    let man = fixtures.appendingPathComponent("qa-adult.jpg")
    let boy = fixtures.appendingPathComponent("qa-young-einstein.jpg")
    let clear = try sample("coffee.tiff")
    let controls = [(woman, "Eileen Collins", "Adult", "Female"), (jemison, "Mae Jemison", "Adult", "Female"),
                    (man, "Buzz Aldrin", "Adult", "Male"),
                    (child, "Shirley Temple, 1937", "Child", "Female"), (boy, "Albert Einstein, age 5", "Child", "Male"),
                    (clear, "Coffee", "", "")]
    var timings = [String: [Double]]()
    var observations = [DetailObservation]()
    var machine = "", system = ""
    let modelStage = "FaceAttributes inference"
    var settings = Settings()
    settings.target = .people
    // Alternate ordering and exclude the entire first pass from warm timings.
    for pass in 0...5 {
        for (url, name, expectedAge, expectedPresentation) in controls {
            let hasFace = url != clear
            let prefix = hasFace ? "face" : "clear"
            var comparison: ResultFile?
            for enabled in (pass.isMultiple(of: 2) ? [false, true] : [true, false]) {
                settings.personDetails = enabled
                let r = try await pipeline(url, settings: settings, policy: policy)
                guard r.output != nil, let f = r.firstFrame else {
                    throw FilterError.message("Person details could not process " + name + ": " + r.summary.reason)
                }
                try checkDetails(r.summary.settings.personDetails == enabled, "Incorrect saved details setting")
                let calls = attributeCalls(f)
                if !enabled {
                    try checkDetails(f.personDetails == nil && calls.isEmpty &&
                                     !f.models.contains { $0.stage == "Load FaceAttributes" },
                                     "Disabled setting performed an attribute lookup")
                } else if hasFace {
                    guard let details = f.personDetails, details.count == 1, let detail = details.first else {
                        throw FilterError.message("Expected one inspected person in " + name + " · " + r.summary.reason + " · observations " + String(describing: f.personDetails))
                    }
                    try checkDetails(calls.count == 1 && detail.faceBox != nil && detail.index == 1,
                                     "Expected one face model call for " + name)
                    if pass == 0 {
                        // These named public control portraits are the only inputs recorded by the test.
                        let stem = url.deletingPathExtension().lastPathComponent
                        try r.exportReport(to: report.deletingLastPathComponent().appendingPathComponent("attribute-" + stem + ".json"))
                        observations.append(DetailObservation(control: name, expectedAge: expectedAge,
                            expectedPresentation: expectedPresentation, ageGroup: detail.ageGroup, presentation: detail.presentation,
                            box: detail.box, faceBox: detail.faceBox))
                    }
                } else {
                    try checkDetails(f.personDetails?.isEmpty == true && calls.isEmpty, "Clear control ran attribute inference")
                }
                if pass == 0 {
                    if let first = comparison { try sameTreatment(first, r) } else { comparison = r }
                    machine = r.summary.hardware
                    system = r.summary.os
                } else {
                    timings[prefix + (enabled ? "On" : "Off"), default: []].append(r.summary.totalMS)
                    for call in calls { timings["inference", default: []].append(call.ms) }
                    if enabled && hasFace, let analysis = f.stages.first(where: { $0.stage == "Person details" }) {
                        timings["analysis", default: []].append(analysis.ms)
                    }
                }
            }
        }
    }
    let age = DetailAccuracy(observations, prediction: \.ageGroup, expected: \.expectedAge)
    let appearance = DetailAccuracy(observations, prediction: \.presentation, expected: \.expectedPresentation)
    let benchmark = DetailsBenchmark(hardware: machine, os: system, observations: observations,
                                    age: age, appearance: appearance, timings: timings.mapValues(DetailLatency.init))
    try pretty(benchmark).write(to: report, atomically: true, encoding: .utf8)
    let timedFaces = observations.count * 5
    try checkDetails(timings["analysis"]?.count == timedFaces && timings["inference"]?.count == timedFaces,
                     "Timing report omitted face analysis")

    // The gallery composite contains two independently positioned portraits.
    settings.personDetails = true
    let pair = try await pipeline(sample("two-people.jpg"), settings: settings, policy: policy)
    guard let paired = pair.firstFrame, let rows = paired.personDetails, rows.count == 2 else {
        throw FilterError.message("Missing an individual result on the two-person control")
    }
    let boxes = rows.compactMap(\.faceBox)
    try checkDetails(attributeCalls(paired).count == 2 && rows.map(\.index) == [1, 2] && boxes.count == 2 &&
                     boxes.allSatisfy { $0.count == 4 } && boxes[0][0] < 0.5 && boxes[1][0] > 0.5,
                     "The two portraits did not retain separate face crops")

    let tiny = try await pipeline(sample("thumbnail.png"), settings: settings, policy: policy)
    guard let low = tiny.firstFrame, let small = low.personDetails?.first else {
        throw FilterError.message("Missing detected person in thumbnail")
    }
    try checkDetails(attributeCalls(low).isEmpty && small.ageGroup == "Unknown" && small.presentation == "Unknown",
                     "A small face received a confident assessment")

    // Skin-only paint is checked separately because its detector can finish
    // without having needed a full-person matte.
    settings.skinOnly = true
    settings.personDetails = false
    let skinOff = try await pipeline(woman, settings: settings, policy: policy)
    settings.personDetails = true
    let skinOn = try await pipeline(woman, settings: settings, policy: policy)
    try sameTreatment(skinOff, skinOn)
    try checkDetails(skinOn.firstFrame?.personDetails?.count == 1, "Skin-only portrait omitted person details")

    settings.skinOnly = false
    let movie = try await pipeline(fixtures.appendingPathComponent("qa-mixed.mp4"), settings: settings, policy: policy)
    try checkDetails(movie.output != nil && movie.summary.frames == 6 && movie.summary.fullyBlockedFrames == 2,
                     "Expected two protected movie frames")
    for index in 1...movie.summary.frames {
        let f = try movie.frame(at: index)
        if index == 3 || index == 4 {
            try checkDetails(f.personDetails == nil && attributeCalls(f).isEmpty, "Fully blocked frame ran attribute inference")
        } else if index == 5 {
            try checkDetails(f.personDetails?.count == 1, "Unblocked portrait frame omitted its observation")
        } else {
            try checkDetails(f.personDetails?.isEmpty == true && attributeCalls(f).isEmpty, "Clear movie frame acquired a person")
        }
    }
    try checkDetails(movie.summary.models[modelStage] != nil, "Missing model timing on the unblocked portrait frame")
    // An abstention is its own outcome for every person. A release must still
    // demonstrate each requested label on at least one independently labeled face.
    for result in observations {
        let ageValid = result.ageGroup == result.expectedAge || result.ageGroup == "Unknown"
        let appearanceValid = result.presentation == result.expectedPresentation || result.presentation == "Unknown"
        try checkDetails(ageValid && appearanceValid,
                         "Historical control " + result.control + " produced " + result.ageGroup + ", " + result.presentation +
                         " using face " + String(describing: result.faceBox))
    }
    for label in ["Child", "Adult"] {
        try checkDetails(observations.contains { $0.ageGroup == label && $0.expectedAge == label },
                         "Age benchmark lacked a correct " + label + " observation")
    }
    for label in ["Female", "Male"] {
        try checkDetails(observations.contains { $0.presentation == label && $0.expectedPresentation == label },
                         "Appearance benchmark lacked a correct " + label + " observation")
    }
}
