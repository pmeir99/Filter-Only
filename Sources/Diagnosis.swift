import SwiftUI
import UniformTypeIdentifiers
import ImageIO

private struct Trial {
    let name: String
    let settings: Settings

    static func matrix(_ base: Settings) -> [Trial] {
        var tests = [Trial]()
        func appendTreatments(_ settings: Settings, _ prefix: String, shapes: [Shape]) {
            for shape in shapes {
                for style in Style.allCases {
                    var trial = settings
                    trial.shape = shape
                    trial.style = style
                    tests.append(Trial(name: [prefix, shape.rawValue, style.rawValue].joined(separator: " · "), settings: trial))
                }
            }
        }
        for model in WorkflowModel.groups.flatMap({ $0.1 }) {
            var settings = base
            settings.workflowModel = model
            settings.automaticRouting = false
            if model == .adult {
                tests.append(Trial(name: model.label, settings: settings))
            } else {
                let shapes: [Shape] = model.boxes ? [.rectangle] : (model == .exposedSkin ? [.silhouette] : Shape.allCases)
                appendTreatments(settings, model.label, shapes: shapes)
            }
        }
        for automatic in [false, true] {
            for profile in (automatic ? [.fast] : Profile.allCases) {
                for target in Target.allCases {
                    for recovery in [false, true] {
                        for block in [false, true] {
                            var settings = base
                            settings.workflowModel = nil
                            settings.profile = profile
                            settings.automaticRouting = automatic
                            settings.target = target
                            settings.artworkRecovery = recovery
                            settings.nsfwBlock = block
                            settings.personDetails = true
                            let prefix = [automatic ? "Auto" : profile.rawValue, target.rawValue,
                                          recovery ? "Artwork on" : "Artwork off",
                                          block ? "NSFW on" : "NSFW off"].joined(separator: " · ")
                            appendTreatments(settings, prefix, shapes: target == .skin ? [.silhouette] : Shape.allCases)
                        }
                    }
                }
            }
        }
        return tests
    }
}

private struct TrialReport: Encodable {
    let configuration: String
    let settings: Settings
    let summary: Summary
    let frame: FrameRecord?
    let agreement: [String:Bool]

    init(_ trial: Trial, _ result: ResultFile, _ reference: ClassifierRecord) {
        configuration = trial.name
        settings = trial.settings
        summary = result.summary
        frame = result.firstFrame
        var scores = [String:Bool]()
        if let frame, summary.decision != "Failed" {
            if let adult = frame.adult { scores["NSFW"] = adult.blocksFrame == reference.nsfw }
            if frame.adult?.blocksFrame != true {
                if let people = frame.personDetails, frame.personDetailsError == nil {
                    scores["Person count"] = people.count == reference.personCount
                    // Match people by normalized position before comparing their labels.
                    func box(_ person: PersonDetail) -> CGRect {
                        let v = person.box
                        guard v.count == 4 else { return .null }
                        return CGRect(x: v[0], y: v[1], width: v[2], height: v[3])
                    }
                    var available = people
                    var matched = [PersonDetail?]()
                    for expected in reference.people {
                        let area = box(expected)
                        func overlap(_ person: PersonDetail) -> Double {
                            let other = box(person)
                            let common = area.intersection(other)
                            guard !common.isNull, !common.isEmpty else { return 0 }
                            let intersection = common.width * common.height
                            return intersection / (area.width * area.height + other.width * other.height - intersection)
                        }
                        if let best = available.indices.max(by: { overlap(available[$0]) < overlap(available[$1]) }),
                           overlap(available[best]) >= 0.5 {
                            matched.append(available.remove(at: best))
                        } else {
                            matched.append(nil)
                        }
                    }
                    for (key,field) in [("Age groups",\PersonDetail.ageGroup),("Presentations",\PersonDetail.presentation)] {
                        let labeled = reference.people.indices.filter { reference.people[$0][keyPath:field] != "Unknown" }
                        if !labeled.isEmpty {
                            scores[key] = labeled.allSatisfy { matched[$0]?[keyPath:field] == reference.people[$0][keyPath:field] }
                        }
                    }
                }
                switch trial.settings.workflowModel {
                case .people(_), .deepLab, .visionBodies, .objectBoxes:
                    scores["Person presence"] = (summary.maskedFrames > 0) == (reference.personCount > 0)
                default: break
                }
            }
        }
        agreement = scores
    }
}

private struct TrialTotals: Codable {
    var completed = 0, failed = 0, totalMS = 0.0
    var agreements = [String:Int](), comparisons = [String:Int]()
    mutating func add(_ result: TrialReport) {
        if result.summary.decision == "Failed" { failed += 1; return }
        completed += 1
        totalMS += result.summary.totalMS
        for (field, match) in result.agreement {
            comparisons[field,default:0] += 1
            agreements[field,default:0] += match ? 1 : 0
        }
    }
}

@MainActor final class Diagnosis: ObservableObject {
    @Published var files = [URL]()
    @Published var progress = ""
    @Published var output: URL?
    @Published var busy = false
    private var worker: Task<Void,Never>?
    func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        FilePanels.present(panel) { response in
            if response == .OK { self.files = panel.urls; self.progress = ""; self.output = nil }
        }
    }
    func cancel() { worker?.cancel() }
    func start(_ settings: Settings) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Save reports here"
        FilePanels.present(panel) { response in
            guard response == .OK, let parent = panel.url else { return }
            let folder = parent.appendingPathComponent("Filter Only Diagnosis " + UUID().uuidString)
            let files = self.files
            self.busy = true
            self.progress = "Preparing reports…"
            self.worker = Task {
                defer { self.busy = false; self.worker = nil }
                do {
                    let issues = try await Self.measure(files, settings, folder) { status in
                        await MainActor.run { self.progress = status; self.output = folder }
                    }
                    self.progress = "Finished · \(files.count) images · \(issues) issues"
                } catch is CancellationError { self.progress = "Canceled · completed reports saved" }
                catch { self.progress = error.localizedDescription }
            }
        }
    }

    nonisolated static func verify(reference: URL, output: URL) async throws {
        let before = try Data(contentsOf: reference)
        let issues = try await measure([reference], Settings(), output) { _ in }
        let report = output.appendingPathComponent("comparison-by-image-type.json")
        let totals = try JSONDecoder().decode([String:[String:TrialTotals]].self, from: Data(contentsOf: report))
        let expected = Trial.matrix(Settings()).count
        guard issues == 0, totals.count == 1, totals.values.first?.count == expected,
              totals.values.first?.values.allSatisfy({ $0.completed == 1 && $0.totalMS > 0 }) == true,
              try Data(contentsOf: reference) == before else {
            throw FilterError.message("Diagnosis regression: " + String(issues) + " issues across " + String(expected) + " configurations.")
        }
    }

    private nonisolated static func measure(_ files: [URL], _ settings: Settings, _ output: URL,
                                    status: @Sendable (String) async -> Void) async throws -> Int {
        let fm = FileManager.default, policy = try Policy.current(), tests = Trial.matrix(settings)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        func save<T:Encodable>(_ value: T, _ file: URL) throws {
            try encoder.encode(value).write(to: file, options: .atomic)
        }
        try fm.createDirectory(at: output, withIntermediateDirectories: false)
        var totals = [String:[String:TrialTotals]](), issues = 0
        for (index,url) in files.enumerated() {
            try Task.checkCancellation()
            let folder = output.appendingPathComponent("\(index+1)-" + url.lastPathComponent)
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            await status("Reading " + url.lastPathComponent)
            let reference: ClassifierRecord
            do { reference = try PhotoMetadata.read(url).record }
            catch {
                try save(["input":url.lastPathComponent,"error":error.localizedDescription],folder.appendingPathComponent("error.json"))
                issues += 1
                continue
            }
            try save(reference,folder.appendingPathComponent("classification.json"))
            // Keep the embedded reference immutable and measure fresh classifier output separately.
            if let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
                do {
                    let start = clockMS()
                    let observed = try ClassifierAnalysis.analyze(source)
                    let elapsed = clockMS() - start
                    try save(observed, folder.appendingPathComponent("classifier-observed.json"))
                    try save(["Classifier analysis": elapsed], folder.appendingPathComponent("classifier-timing-ms.json"))
                    try save(["Image type": observed.style == reference.style,
                              "Person count": observed.personCount == reference.personCount,
                              "NSFW": observed.nsfw == reference.nsfw], folder.appendingPathComponent("classifier-agreement.json"))
                } catch {
                    try save(["error": error.localizedDescription], folder.appendingPathComponent("classifier-error.json"))
                    issues += 1
                }
            }
            for (i,test) in tests.enumerated() {
                try Task.checkCancellation()
                await status("\(index+1)/\(files.count) · \(url.lastPathComponent) · \(i+1)/\(tests.count) · " + test.name)
                let file = folder.appendingPathComponent(String(format:"test-%03d.json",i+1))
                let result: ResultFile
                do { result = try await pipeline(url,settings:test.settings,policy:policy) }
                catch is CancellationError { throw CancellationError() }
                catch {
                    try save(["configuration":test.name,"error":error.localizedDescription], file)
                    totals[reference.style,default:[:]][test.name,default:TrialTotals()].failed += 1
                    issues += 1
                    continue
                }
                defer { try? fm.removeItem(at:result.log.deletingLastPathComponent()) }
                let report = TrialReport(test,result,reference)
                try save(report,file)
                totals[reference.style,default:[:]][test.name,default:TrialTotals()].add(report)
                if result.summary.decision == "Failed" { issues += 1 }
            }
            try save(totals,output.appendingPathComponent("comparison-by-image-type.json"))
        }
        var rows = ["image_type,configuration,completed,failed,mean_ms,metric,matches,compared"]
        func quote(_ value: String) -> String { "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        for style in totals.keys.sorted() {
            for (name, row) in (totals[style] ?? [:]).sorted(by: { $0.key < $1.key }) {
                let metrics = row.comparisons.isEmpty ? [""] : row.comparisons.keys.sorted()
                for metric in metrics {
                    let mean = row.completed == 0 ? "" : String(row.totalMS / Double(row.completed))
                    rows.append([quote(style),quote(name),String(row.completed),String(row.failed),mean,
                                 quote(metric),String(row.agreements[metric,default:0]),String(row.comparisons[metric,default:0])].joined(separator: ","))
                }
            }
        }
        try rows.joined(separator: "\n").write(to: output.appendingPathComponent("comparison.csv"), atomically: true, encoding: .utf8)
        return issues
    }
}

struct DiagnosisView: View {
    @ObservedObject var run: Diagnosis
    let settings: Settings
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Diagnose").font(.largeTitle.bold())
            Text("Compare every detector and mask treatment against the classification stored in each photo.")
            HStack {
                Button("Choose images…") { run.choose() }.disabled(run.busy)
                Text("\(run.files.count) selected · \(Trial.matrix(settings).count) configurations per image").foregroundStyle(.secondary)
            }
            List(run.files,id:\.self) { Text($0.lastPathComponent) }
            HStack {
                if run.busy { ProgressView().controlSize(.small); Button("Cancel") { run.cancel() } }
                else { Button("Run and save reports…") { run.start(settings) }.buttonStyle(.borderedProminent).disabled(run.files.isEmpty) }
                if let output = run.output { Button("Show reports in Finder") { NSWorkspace.shared.open(output) } }
            }
            Text(run.progress).font(.callout).textSelection(.enabled)
        }.padding(24)
    }
}
