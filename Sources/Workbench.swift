@MainActor private let workbenchDefaults: UserDefaults = CommandLine.arguments.contains("--verify-window")
    ? UserDefaults(suiteName: "com.pmeir99.filter-only.verify." + UUID().uuidString)! : .standard

import AppKit
import AVKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor final class Workbench: ObservableObject {
    @Published var results = [ResultFile]()
    @Published var gallery = [GalleryItem]()
    let classifier = ClassifierLibrary()
    let galleryID = UUID()
    @Published var activeMovie: MovieProgress?
    @Published var selected: UUID?
    @Published var busy = false { didSet { if !busy { prepare() } } }
    @Published var progress = ""
    @Published var settings: Settings { didSet { if let d = try? JSONEncoder().encode(settings) { workbenchDefaults.set(d,forKey:"filter.settings") } } }
    @Published var message: String?
    @Published var release: GitRelease?
    @Published var updating = false
    @Published var bench = [BenchRow]()
    @Published var comparisons = [UUID: WorkflowComparison]()
    @Published var autoConfig = workbenchDefaults.bool(forKey:"filter.autoConfig") {
        didSet { workbenchDefaults.set(autoConfig,forKey:"filter.autoConfig") }
    }
    @Published var warming = false
    private(set) var warmup: Task<Void,Never>?
    private(set) var openPanel: NSOpenPanel?
    @Published private(set) var warmFailures = [String]()
    private var pendingWarmup: [WorkflowModel]?
    func prepare() {
        if pendingWarmup == nil {
            var seen = Set<WorkflowModel>()
            let priority: [WorkflowModel] = [.people(settings.profile), .adult, .exposedSkin]
            pendingWarmup = (priority + WorkflowModel.groups.flatMap { $0.1 }).filter { seen.insert($0).inserted }
        }
        guard !busy, FilePanels.active == 0, openPanel == nil, warmup == nil, let next = pendingWarmup?.first else { return }
        pendingWarmup?.removeFirst()
        warming = true
        let work = Task.detached(priority: .utility) { () -> String? in
            do { try autoreleasepool { try warmModel(next) }; return nil }
            catch { return next.label + ": " + error.localizedDescription }
        }
        warmup = Task {
            if let issue = await work.value { warmFailures.append(issue) }
            warmup = nil
            warming = false
            prepare()
        }
    }
    var pasteMonitor: Any?
    @Published var diagnosticsEnabled = workbenchDefaults.bool(forKey: "filter.diagnostics") {
        didSet {
            workbenchDefaults.set(diagnosticsEnabled, forKey: "filter.diagnostics")
            ResourceLog.shared.setEnabled(diagnosticsEnabled)
            if let issue = ResourceLog.shared.lastError { message = issue }
        }
    }
    func exportDiagnostics() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Filter-Only-diagnostics.jsonl"
        FilePanels.present(panel) { [self] response in
        guard response == .OK, let url = panel.url else { return }
        Task {
            do { try await Task.detached(priority: .utility) { try ResourceLog.shared.export(to: url) }.value }
            catch { message = error.localizedDescription }
        }
    }
    }
    var task: Task<Void,Never>?
    private var standaloneResults = [UUID]()

    func adjacentGalleryResult(_ offset: Int) -> UUID? {
        guard offset == -1 || offset == 1, let selected else { return nil }
        let ids: [UUID]
        if gallery.contains(where: { $0.result?.id == selected }) {
            ids = gallery.compactMap { item in
                guard let result = item.result, result.preview != nil, result.output != nil else { return nil }
                return result.id
            }
        } else {
            ids = standaloneResults
        }
        guard let current = ids.firstIndex(of: selected), ids.indices.contains(current + offset) else { return nil }
        return ids[current + offset]
    }

    func stepGallery(_ offset: Int) {
        if let destination = adjacentGalleryResult(offset) { selected = destination }
    }

    var current: ResultFile? { results.first { $0.id == selected } }
    private lazy var referenceSamples = (try? Sample.all()) ?? []
    func referenceSample(for result: ResultFile) -> Sample? {
        guard result.summary.expected != nil else { return nil }
        return referenceSamples.first { $0.file == result.summary.file }
    }
    init() {
        settings = workbenchDefaults.data(forKey:"filter.settings").flatMap { try? JSONDecoder().decode(Settings.self,from:$0) } ?? Settings()
        ResourceLog.shared.setEnabled(diagnosticsEnabled)
    }
    func verifyWindow(report: URL) async {
        do {
            guard let sample = try Sample.all().first(where:{ $0.file == "portrait.jpg" }) else { throw ScanFailure.unsupported }
            run([(sample.url,"Masked")])
            for _ in 0..<600 where busy || NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain && !($0 is NSPanel) }) == nil {
                try await Task.sleep(nanoseconds:100_000_000)
            }
            guard let window = NSApp.windows.first(where:{ $0.isVisible && $0.canBecomeMain && !($0 is NSPanel) }),
                  window.contentView != nil, let r = current, r.summary.decision == "Masked", r.preview != nil else {
                throw FilterError.message("Workbench did not display the imported portrait.")
            }
            try pretty(["window":window.title,"file":r.summary.file,"decision":r.summary.decision]).write(to:report,atomically:true,encoding:.utf8)
            try await verifyGalleryAndProgress(window: window, directory: report.deletingLastPathComponent())
            NSApp.terminate(nil)
        } catch { FileHandle.standardError.write(Data(error.localizedDescription.utf8)); exit(1) }
    }
    func open() {
        guard openPanel == nil, !busy else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        openPanel = panel
        let complete: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self else { return }
            self.openPanel = nil
            if response == .OK { self.run(panel.urls.map { ($0, nil) }) }
            self.prepare()
        }
        FilePanels.present(panel,completion:complete)
    }
    func samples(compare: Bool = false) {
        do {
            let samples = try Sample.all()
            if compare { compareProfiles(samples); return }
            runGallery(samples, warmup: warmup)
        } catch { message = error.localizedDescription }
    }
    func add(_ result: ResultFile) {
        results.append(result); selected = result.id
    }
    func run(_ list: [(URL,String?)], recordStandalone: Bool = true) {
        if list.count > 1 {
            runGallery(list.map { GalleryItem(url: $0.0, sample: nil, expected: $0.1) }, warmup: warmup)
            return
        }
        guard !busy, !list.isEmpty else { return }
        selected = nil
        scan(list.map { (url: $0.0, expected: $0.1, settings: settings) }, recordStandalone: recordStandalone)
    }
    func compareVideo(_ result: ResultFile) {
        var source = settings
        source.fastVideoFiltration = false
        var fast = source
        fast.fastVideoFiltration = true
        let sample = referenceSample(for: result)
        let expected = sample?.expected(settings)
        scan([(result.input, expected, source), (result.input, expected, fast)])
    }
    private func scan(_ list: [(url: URL, expected: String?, settings: Settings)], recordStandalone: Bool = false) {
        guard !busy, !list.isEmpty else { return }
        busy = true; progress = "Preparing files…"
        task = Task {
            defer { activeMovie = nil; busy = false; progress = ""; task = nil }
            do {
                let policy = try Policy.current()
                for (i,item) in list.enumerated() {
                    try Task.checkCancellation()
                    progress = "\(i+1) of \(list.count) · \(item.url.lastPathComponent)"
                    let movie = isMovieInput(item.url) ? MovieProgress() : nil
                    activeMovie = movie
                    let result = try await pipeline(item.url, settings: item.settings, policy: policy,
                                                    expected: item.expected, warmup: warmup, movieProgress: movie)
                    try Task.checkCancellation()
                    if recordStandalone, result.preview != nil, result.output != nil { standaloneResults.append(result.id) }
                    add(result)
                }
            } catch is CancellationError {} catch { message = error.localizedDescription }
        }
    }
    func compareProfiles(_ samples: [Sample]) {
        guard !busy else { return }
        // Two passes over independent stills keep video encode time out of photo percentiles.
        let photos = samples.filter { ["portrait.jpg","jemison.webp","palm.png","coffee.tiff","rocket.bmp","two-people.jpg","thumbnail.png","alpha.png"].contains($0.file) }
        let chosen = settings
        busy = true; bench = []
        task = Task {
            defer { busy = false; progress = ""; task = nil }
            do {
                let policy = try Policy.current()
                for profile in (chosen.target == .skin ? [chosen.profile] : Profile.allCases) {
                    var config = chosen; config.automaticRouting = false; config.profile = profile
                    for pass in ["First pass","Repeat"] {
                        var summaries = [Summary]()
                        for (i,sample) in photos.enumerated() {
                            try Task.checkCancellation()
                            progress = "\(profile.rawValue) · \(pass) · \(i+1)/\(photos.count)"
                            let result = try await pipeline(sample.url,settings:config,policy:policy,expected:sample.expected(config),warmup:warmup)
                            summaries.append(result.summary); add(result)
                        }
                        bench.append(benchmarkRow(profile:profile,pass:pass,results:summaries))
                    }
                }
            } catch is CancellationError {} catch { message = error.localizedDescription }
        }
    }
    func export(_ result: ResultFile, report: Bool) {
        let p = NSSavePanel()
        let stem = URL(fileURLWithPath:result.summary.file).deletingPathExtension().lastPathComponent
        guard report || result.output != nil else { return }
        p.nameFieldStringValue = stem + (report ? "-report.json" : "-filtered." + (result.output?.pathExtension ?? "png"))
        FilePanels.present(p) { [self] response in
            guard response == .OK, let url = p.url else { return }
            do {
                if report { try result.exportReport(to:url) }
                else if let source = result.output {
                    let tmp = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
                    defer { try? FileManager.default.removeItem(at:tmp) }
                    try FileManager.default.copyItem(at:source,to:tmp)
                    if FileManager.default.fileExists(atPath:url.path) { _ = try FileManager.default.replaceItemAt(url,withItemAt:tmp) }
                    else { try FileManager.default.moveItem(at:tmp,to:url) }
                }
            } catch { message = error.localizedDescription }
        }
    }
    func rescan(_ result: ResultFile) {
        let sample = referenceSample(for: result)
        run([(result.input,sample?.expected(settings))], recordStandalone: false)
    }
    @Published var configurationStatus = ""
    @Published var versionStatus = ""
    func checkConfig(quiet: Bool = false, inline: Bool = false) {
        if inline { configurationStatus = "Checking…" }
        Task { do { let status = try await Policy.refresh(); if inline { configurationStatus = status } else if !quiet { message = status } }
               catch { if inline { configurationStatus = error.localizedDescription } else if !quiet { message = error.localizedDescription } } }
    }
    func checkApp(inline: Bool = false) {
        if inline { versionStatus = "Checking…" }
        updating = true
        Task { defer { updating = false }
            do { release = try await Updates.check(); if release == nil { if inline { versionStatus = "Filter Only is up to date." } else { message = "Filter Only is up to date." } } else if inline { versionStatus = "Update available." } }
            catch { if inline { versionStatus = error.localizedDescription } else { message = error.localizedDescription } }
        }
    }
    func install(_ candidate: GitRelease) {
        release = nil; updating = true
        Task { defer { updating = false }; do { try await Updates.install(candidate) } catch { message = error.localizedDescription } }
    }
}

private func elapsed(_ ms: Double) -> String { ms.formatted(.number.precision(.fractionLength(1))) + " ms" }
private enum StudioSection: String, CaseIterable { case filter = "Filter", classify = "Classify", diagnose = "Diagnose", settings = "Settings" }
struct Studio: View {
    @ObservedObject var model: Workbench
    @State private var section = StudioSection.filter
    @StateObject private var diagnosis = Diagnosis()
    @State private var showBench = false
    @State private var dragging = false
    @State private var columns: NavigationSplitViewVisibility = .detailOnly
    var body: some View {
        VStack(spacing: 0) {
            SettingsTabs(items: StudioSection.allCases, selection: $section, accessibilityTitle: "Workbench sections")
                .frame(maxWidth: 540).padding(8)
            Divider()
            switch section {
            case .filter: filterWorkspace
            case .classify: ClassifierView(library: model.classifier)
            case .diagnose: DiagnosisView(run: diagnosis, settings: model.settings)
            case .settings: Preferences(model: model, embedded: true)
            }
        }.frame(minWidth: 870, minHeight: 590)
        .onReceive(NotificationCenter.default.publisher(for:FilePanels.closed)) { _ in model.prepare() }
        .sheet(isPresented:$showBench) { Comparison(model:model) }
        .alert("Filter Only",isPresented:Binding(get:{model.message != nil},set:{if !$0 { model.message = nil }})) { Button("OK") {} } message:{Text(model.message ?? "")}
        .alert("Install \(model.release?.tag_name ?? "")?",isPresented:Binding(get:{model.release != nil},set:{if !$0 { model.release = nil }}),presenting:model.release) { candidate in
            Button("Download and restart") { model.install(candidate) }; Button("Cancel",role:.cancel) {}
        } message:{ _ in Text("The verified GitHub build will replace this copy and reopen Filter Only.") }
    }
    private var filterWorkspace: some View {
        NavigationSplitView(columnVisibility: $columns) {
            List(selection:$model.selected) {
                if !model.gallery.isEmpty {
                    Label(model.galleryTitle, systemImage: "square.grid.2x2").tag(model.galleryID)
                }
                ForEach(model.results) { result in
                    VStack(alignment:.leading,spacing:4) {
                        Text(result.summary.file).lineLimit(1)
                        if result.summary.video != nil {
                            Text(result.summary.settings.fastVideoFiltration ? "Fast video" : "Full frame rate")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        HStack { Text(result.summary.decision); Spacer(); Text(elapsed(result.summary.totalMS)).monospacedDigit() }
                            .font(.caption).foregroundStyle(.secondary)
                    }.tag(result.id).padding(.vertical,3)
                }
            }.navigationTitle("Results").navigationSplitViewColumnWidth(min:175,ideal:210,max:300)
        } detail: {
            VStack(spacing:0) {
                if model.selected == model.galleryID {
                    SampleGallery(model: model)
                } else if let result = model.current {
                    ResultWorkspace(source: result, model: model).id(result.id)
                } else if model.busy {
                    ProgressView(model.progress).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing:18) {
                        Image(systemName:"photo.on.rectangle.angled").font(.system(size:52,weight:.light)).foregroundStyle(.teal)
                        Text("Filter a photo or video").font(.system(size:26,weight:.semibold))
                        Text("Drop files here, or try the built-in sample set.").foregroundStyle(.secondary)
                        HStack { Button("Open files…") { model.open() }.buttonStyle(.borderedProminent)
                            Button("Run samples") { model.samples() } }.disabled(model.busy)
                    }.frame(maxWidth:.infinity,maxHeight:.infinity)
                }
                Divider()
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        if model.busy {
                            if model.activeMovie == nil { ProgressView().controlSize(.small) }
                            Text(model.progress).lineLimit(1)
                            Spacer()
                            Button("Cancel") { model.task?.cancel() }
                        } else {
                            if model.warming { ProgressView().controlSize(.small); Text("Warming models…") }
                            if !model.warmFailures.isEmpty { Image(systemName: "exclamationmark.triangle").help(model.warmFailures.joined(separator: "\n")) }
                            Text(model.settings.target.label); Text("·")
                            Text(model.settings.target == .skin ? "MediaPipe skin" : (model.settings.automaticRouting ? "Automatic photo routing" : model.settings.profile.rawValue))
                            Spacer(); Text("\(model.results.count) results")
                        }
                    }
                    if let video = model.activeMovie { MovieProgressBar(tracker: video) }
                }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.vertical, 7)
            }
        }
        .frame(minWidth:870,minHeight:530)
        .onDrop(of:[UTType.fileURL],isTargeted:$dragging) { providers in
            guard !model.busy else { return false }
            Task { @MainActor in
                var urls = [URL]()
                for provider in providers {
                    if let data = try? await withCheckedThrowingContinuation({ (c: CheckedContinuation<Data, Error>) in
                        provider.loadDataRepresentation(forTypeIdentifier:UTType.fileURL.identifier) { d,e in
                            if let d { c.resume(returning:d) } else { c.resume(throwing:e ?? ScanFailure.unsupported) }
                        }
                    }), let url = URL(dataRepresentation:data,relativeTo:nil), url.isFileURL { urls.append(url) }
                }
                model.run(urls.map { ($0,nil) })
            }; return true
        }.overlay { if dragging { RoundedRectangle(cornerRadius:10).stroke(.teal,lineWidth:3).allowsHitTesting(false) } }
        .toolbar {
            if model.selected != model.galleryID && !model.gallery.isEmpty {
                Button { model.selected = model.galleryID } label: { Label(model.galleryTitle, systemImage: "square.grid.2x2") }
            }
            Button { model.open() } label: { Label("Open files",systemImage:"plus") }.disabled(model.busy).keyboardShortcut("o")
            Menu { Button("Run all samples") { model.samples() }.disabled(model.busy)
                Button("Compare filters on samples") { model.samples(compare:true); showBench = true }.disabled(model.busy)
                if !model.bench.isEmpty { Button("View comparison") { showBench = true } }
            } label: { Label("Sample tests",systemImage:"square.stack.3d.up") }
        }
    }
}

struct Inspector: View {
    let result: ResultFile; @ObservedObject var model: Workbench
    @State private var showTrace = false
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:15) {
                Text(result.summary.decision).font(.title2.bold()).foregroundStyle(result.summary.decision == "Failed" ? Color.orange : Color.primary)
                if let metadata = result.summary.inputMetadata {
                    DisclosureGroup("Original image metadata") {
                        if let record = metadata.classification { Text(record.finderLabels.joined(separator:" · ")).textSelection(.enabled) }
                        ScrollView { Text(pretty(metadata)).font(.caption.monospaced()).textSelection(.enabled) }.frame(maxHeight:180)
                    }
                }
                Text(result.summary.reason).font(.callout).textSelection(.enabled)
                if let expected = result.summary.expected { Text("Expected \(expected) · " + (expected == result.summary.decision ? "Match" : "Mismatch")).font(.callout.bold()) }
                if let sample = model.referenceSample(for: result) {
                    Text(sample.note).font(.caption).foregroundStyle(.secondary)
                    if let reference = sample.personReference {
                        LabeledContent("Expected person labels", value: reference).font(.caption)
                    }
                }
                if let misses = result.summary.mismatchedFrames {
                    Text("\(result.summary.frames-misses.count) of \(result.summary.frames) inspected frame labels matched").font(.caption)
                }
                Divider()
                LabeledContent("Input to output",value:elapsed(result.summary.totalMS)).font(.headline)
                if let parts = result.summary.wallBreakdown {
                    ForEach(parts.indices, id: \.self) { i in
                        LabeledContent(parts[i].stage, value: parts[i].ms.formatted(.number.precision(.fractionLength(3))) + " ms")
                            .font(.caption.monospacedDigit())
                    }
                }
                LabeledContent("Mask coverage", value: result.summary.settings.coverageLabel)
                if let blocked = result.summary.fullyBlockedFrames {
                    LabeledContent("NSFW Block", value: "\(blocked) of \(result.summary.frames) fully covered")
                } else { LabeledContent("NSFW Block", value: "Off") }
                if let assessment = result.firstFrame?.adult {
                    LabeledContent("Preview adult score", value: assessment.score.formatted(.number.precision(.fractionLength(3))))
                    LabeledContent("Adult check", value: elapsed(assessment.ms))
                }
                if result.summary.settings.estimatesPeople, result.preview != nil, let frame = result.firstFrame {
                    PersonDetailsPanel(frame: frame)
                }
                LabeledContent("Configured treatment", value: result.summary.settings.style.rawValue)
                LabeledContent("Format",value:result.summary.inputType)
                if let video = result.summary.video {
                    LabeledContent("Video frames", value: "\(result.summary.frames) of \(video.sourceFrames) inspected")
                    LabeledContent("Frame rate", value: video.limitedTo30FPS ? "30 fps cap" : "Source timing")
                    if video.droppedFrames > 0 { LabeledContent("Dropped before analysis", value: "\(video.droppedFrames)") }
                } else { LabeledContent("Frames / pages",value:"\(result.summary.frames)") }
                if let f = result.firstFrame { Text("Preview · Frame \(f.index) · \(f.width) × \(f.height)").font(.caption).foregroundStyle(.secondary) }
                if !result.summary.models.isEmpty { DisclosureGroup("Model operations") {
                    ForEach(result.summary.models.keys.sorted(),id:\.self) { key in
                        LabeledContent(key,value:elapsed(result.summary.models[key] ?? 0)).font(.caption)
                    }
                } }
                if !result.summary.stages.isEmpty { DisclosureGroup("File stages") {
                    LabeledContent("Configuration",value:"r\(result.summary.policy.revision)").font(.caption)
                    ForEach(result.summary.stages.indices,id:\.self) { i in LabeledContent(result.summary.stages[i].stage,value:elapsed(result.summary.stages[i].ms)).font(.caption) }
                } }
                Button("Inspect frame trace…") { showTrace = true }.disabled(result.summary.frames == 0)
                Button("Run again with current settings") { model.rescan(result) }.disabled(model.busy)
                if result.summary.video != nil {
                    Button("Compare full rate and fast") { model.compareVideo(result) }.disabled(model.busy)
                        .help("Run the same movie twice with your current filter settings. Both results appear in the sidebar.")
                }
                Button("Save filtered copy…") { model.export(result,report:false) }.disabled(result.output == nil)
                Button("Export full JSON report…") { model.export(result,report:true) }
            }.padding(16).frame(maxWidth:.infinity,alignment:.leading)
        }.background(Color(nsColor:.controlBackgroundColor))
            .sheet(isPresented:$showTrace) { TraceView(result:result) }
    }
}
struct Preferences: View {
    @ObservedObject var model: Workbench; @Environment(\.dismiss) var dismiss
    var embedded = false
    private enum Pane: String, CaseIterable { case filters = "Filters", video = "Video Filters (Beta)", updates = "Updates", diagnostics = "Diagnostics" }
    @State private var pane = Pane.filters
    @State private var credential = ""
    @State private var credentialStatus = ""
    var body: some View {
        VStack(alignment:.leading) {
            Text("Filter settings").font(.title2.bold()).padding([.horizontal,.top])
            SettingsTabs(items: Pane.allCases, selection: $pane).padding(.horizontal)
            Form {
                switch pane {
                case .filters:
                    FilterControls(settings: $model.settings)
                case .video:
                    VideoControls(settings: $model.settings)
                case .diagnostics:
                    Section("Resource logging") {
                        Toggle("Record detailed diagnostics", isOn: $model.diagnosticsEnabled)
                        Text("Samples Filter Only and its active helpers once per second. Keeps up to 1 GB on this Mac. Export includes process counters, network transfers and filter timings.").font(.callout)
                        Button("Export logs…") { model.exportDiagnostics() }
                    }
                case .updates:
                Section("GitHub updates") {
                    SecureField("Fine-grained GitHub token", text: $credential)
                    Text("Grant Contents read access for pmeir99/Filter-Only. The token is stored in your Mac Keychain.").font(.caption)
                    HStack {
                        Button("Save access") {
                            do { try PrivateRelease.save(credential); credential = ""; credentialStatus = "Saved to Keychain." }
                            catch { credentialStatus = error.localizedDescription }
                        }.disabled(credential.isEmpty)
                        Button("Remove access") {
                            do { try PrivateRelease.forget(); credential = ""; credentialStatus = "Access removed." }
                            catch { credentialStatus = error.localizedDescription }
                        }
                    }
                    if !credentialStatus.isEmpty { Text(credentialStatus).font(.caption) }
                    if !model.configurationStatus.isEmpty { LabeledContent("Configuration",value:model.configurationStatus) }
                    if !model.versionStatus.isEmpty { LabeledContent("App version",value:model.versionStatus) }
                    Toggle("Check configuration at launch",isOn:$model.autoConfig)
                    HStack { Button("Refresh configuration") { model.checkConfig(inline:true) }; Button("Check app version…") { model.checkApp(inline:true) }.disabled(model.updating || model.busy) }
                }
                }
            }.formStyle(.grouped)
            if !embedded { HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }.padding([.horizontal,.bottom]) }
        }.onChange(of: model.release?.tag_name) { _, tag in if !embedded && tag != nil { dismiss() } }
        .frame(minWidth:520, maxWidth: embedded ? .infinity : 520, minHeight:500, maxHeight: embedded ? .infinity : 550).onDisappear { model.prepare() }
    }
}
struct FilterControls: View {
    @Binding var settings: Settings
    var body: some View {
        Section("Recognition") {
            Toggle("Automatically choose photo models", isOn: $settings.automaticRouting)
                .onChange(of: settings.automaticRouting) { _, enabled in if enabled { settings.profile = .fast } }
                .help("Matches each photo to on-device style prompts and selects a detector. Individual model workflows stay fixed.")
            Toggle("Recognize illustrations and textured portraits", isOn: $settings.artworkRecovery)
            Toggle("NSFW Block", isOn: $settings.nsfwBlock)
                .help("Cover a flagged image or video frame with solid black.")
            Picker("Mask coverage", selection: $settings.skinOnly) {
                Text("Skin only").tag(true)
                Text("Entire person").tag(false)
            }.pickerStyle(.segmented)
            if !settings.skinOnly {
                Toggle("Also mask isolated skin", isOn: Binding(
                    get: { settings.includeIsolatedSkin },
                    set: { settings.target = $0 ? .both : .people }))
                if !settings.automaticRouting { Picker("People model",selection:$settings.profile) {
                    ForEach([Profile.fast, .detail], id: \.self) { Text($0.rawValue).tag($0) }
                    Section("Higher quality") {
                        ForEach([Profile.medium, .large, .extraLarge], id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Section("Other people detectors") {
                        ForEach([Profile.vision, .reference], id: \.self) { Text($0.rawValue).tag($0) }
                    }
                }.pickerStyle(.menu).help("Larger YOLO26 models use more memory and processing time.") }
            }
        }
        Section("Person details (Beta)") {
            Toggle("Estimate age group and appearance", isOn: $settings.personDetails)
                .accessibilityIdentifier("personDetails")
            Text("Shows child/adult and male/female appearance estimates for detected people. Either estimate can be Unknown. Masking uses your usual settings.")
                .font(.callout).foregroundStyle(.secondary)
        }
        MaskControls(settings: $settings)
    }
}

struct MaskControls: View {
    @Binding var settings: Settings
    private var skin: Bool { settings.workflowModel.map { $0 == .exposedSkin } ?? settings.skinOnly }
    var body: some View {
        Section("Mask") {
            Picker("Treatment",selection:$settings.style) { ForEach(Style.allCases,id:\.self) { Text($0.rawValue) } }
            if !skin && settings.workflowModel?.boxes != true {
                Picker("Geometry",selection:$settings.shape) { ForEach(Shape.allCases,id:\.self) { Text($0.rawValue) } }
            }
            if settings.style == .solid {
                ColorPicker("Paint color",selection:Binding(get:{
                    let hex = UInt32(settings.color,radix:16) ?? 0x222222
                    return Color(red:Double(hex>>16&255)/255,green:Double(hex>>8&255)/255,blue:Double(hex&255)/255)
                },set:{ color in
                    if let c = NSColor(color).usingColorSpace(.sRGB) { settings.color = String(format:"%02x%02x%02x",Int((c.redComponent*255).rounded()),Int((c.greenComponent*255).rounded()),Int((c.blueComponent*255).rounded())) }
                }),supportsOpacity:false)
            } else if settings.style == .blur { Slider(value:$settings.strength,in:0.05...1) { Text("Blur strength") } }
            else { Slider(value:$settings.pixelSize,in:0.05...1) { Text("Block size") } }
            if !skin {
                Slider(value:$settings.margin,in:0...0.2) { Text("Extra margin · \(Int(settings.margin*100))%") }
            }
        }
    }
}

struct VideoControls: View {
    @Binding var settings: Settings
    var body: some View {
        Section {
            Toggle("Fast video filtration", isOn: $settings.fastVideoFiltration)
                .accessibilityIdentifier("fastVideoFiltration")
            Text("Limit high-frame-rate movies to 30 fps before analysis and export. Every frame you see in the result is inspected.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}
struct Comparison: View {
    @ObservedObject var model: Workbench; @Environment(\.dismiss) var dismiss
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Text("Sample comparison").font(.title2.bold())
            Text("Eight still images per pass. Times include opening the file, filtering and producing the result.").foregroundStyle(.secondary)
            Grid(alignment:.leading,horizontalSpacing:16,verticalSpacing:8) {
                GridRow { Text("Model / pass"); Text("Match"); Text("Miss"); Text("False mask"); Text("Error"); Text("Median"); Text("p95") }.font(.caption.bold())
                ForEach(model.bench.indices,id:\.self) { i in let r = model.bench[i]
                    GridRow { Text(r.profile+" · "+r.pass); Text("\(r.expectedMatches)/\(r.files)"); Text("\(r.missed)"); Text("\(r.falseMasks)"); Text("\(r.errors)"); Text(elapsed(r.medianMS)); Text(elapsed(r.p95MS)) }.font(.callout)
                }
            }
            if model.busy { Text(model.progress).font(.caption) }
            HStack { if !model.busy, let best = model.bench.filter({ $0.pass == "Repeat" && $0.errors == 0 }).sorted(by: { a,b in
                if a.expectedMatches != b.expectedMatches { return a.expectedMatches > b.expectedMatches }
                if a.missed != b.missed { return a.missed < b.missed }
                return a.medianMS < b.medianMS
            }).first, let profile = Profile(rawValue:best.profile), model.settings.target != .skin {
                Button("Use "+profile.rawValue) { model.settings.automaticRouting = false; model.settings.profile = profile; dismiss() }
            }
            if !model.bench.isEmpty { Button("Save comparison…") {
                let p = NSSavePanel(); p.nameFieldStringValue = "filter-comparison.json"
                FilePanels.present(p) { response in guard response == .OK, let u = p.url else { return }; do { try pretty(model.bench).write(to:u,atomically:true,encoding:.utf8) } catch { model.message = error.localizedDescription } }
            } }; Spacer(); Button("Done") { dismiss() } }
        }.padding(24).frame(minWidth:650)
    }
}

struct TraceView: View {
    let result: ResultFile
    @Environment(\.dismiss) private var dismiss
    @State private var index = 1
    @State private var details = ""
    @State private var loadedFrame: FrameRecord?
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("Frame trace").font(.title2.bold()); Spacer()
                Stepper("Frame \(index) of \(result.summary.frames)",value:$index,in:1...max(1,result.summary.frames))
            }
            if result.summary.settings.estimatesPeople, let frame = loadedFrame, frame.index == index {
                ScrollView { PersonDetailsPanel(frame: frame) }.frame(maxHeight: 135)
                Divider()
            }
            ScrollView([.vertical,.horizontal]) {
                Text(details).font(.system(.caption,design:.monospaced)).textSelection(.enabled)
                    .frame(maxWidth:.infinity,alignment:.leading)
            }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            HStack { Button("Export full report…") {
                let p = NSSavePanel(); p.nameFieldStringValue = result.summary.file + "-report.json"
                FilePanels.present(p) { response in guard response == .OK, let u = p.url else { return }; do { try result.exportReport(to:u) } catch { details = error.localizedDescription } }
            }; Spacer(); Button("Done") { dismiss() } }
        }.padding(20).frame(width:650,height:510)
        .task(id:index) {
            let i = index
            let result = self.result
            let content = await Task.detached(priority:.userInitiated) { () -> (FrameRecord?, String) in
                do {
                    let frame = try result.frame(at: i)
                    return (frame, pretty(frame))
                } catch { return (nil, error.localizedDescription) }
            }.value
            if !Task.isCancelled {
                loadedFrame = content.0
                details = content.1
            }
        }
    }
}
