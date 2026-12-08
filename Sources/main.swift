import CryptoKit
import AppKit
import SwiftUI
import AVFoundation
import ImageIO

final class StudioDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps:true)
        DispatchQueue.global(qos: .utility).async { SessionStorage.cleanLegacyUpdates() }
        let a = CommandLine.arguments
        if a.count == 3, a[1] == "--updated", let id = UUID(uuidString:a[2]),
           (try? Policy.current()) != nil, (try? Sample.all()) != nil {
            try? Data().write(to:FileManager.default.temporaryDirectory.appendingPathComponent("FilterOnly-ready-"+id.uuidString),options:.atomic)
        }
    }
    func applicationWillTerminate(_ notification: Notification) { try? FileManager.default.removeItem(at:workRoot) }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
struct FilterStudio: App {
    @NSApplicationDelegateAdaptor(StudioDelegate.self) var delegate
    @StateObject var model = Workbench()
    var body: some Scene {
        Window("Filter Only",id:"studio") { Studio(model:model).task {
            model.installPasteShortcut(); model.prepare(); if model.autoConfig { model.checkConfig(quiet:true) }
            let args = CommandLine.arguments
            if args.count == 3 && args[1] == "--verify-window" {
                await model.verifyWindow(report:URL(fileURLWithPath:args[2]))
            }
        } }
            .defaultSize(width:1100,height:690)
            .commands {
                CommandGroup(after: .pasteboard) {
                    Button("Paste image or file") { _ = model.pasteImages(from: .general) }.disabled(model.busy)
                }
                CommandGroup(after:.appInfo) { Button("Check for app updates…") { model.checkApp() }.disabled(model.busy || model.updating)
                    Button("Refresh filter configuration") { model.checkConfig() } }
            }
    }
}

func verifyBundle(_ output: URL) async throws {
    try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
    defer { try? FileManager.default.removeItem(at:workRoot) }
    try await verifyDiagnosticLog(output)
    let all = try Sample.all(), policy = try Policy.current()
    try verifyPhotoMetadata(all)
    try await Diagnosis.verify(reference: workRoot.appendingPathComponent("metadata-check/portrait.jpg"), output: output.appendingPathComponent("diagnosis-check"))
    var reports = [Summary](), comparisons = [BenchRow](), faults = [String]()
    for s in all {
        let r = try await pipeline(s.url,settings:Settings(),policy:policy,expected:s.expected(Settings()))
        reports.append(r.summary)
        try r.exportReport(to:output.appendingPathComponent(s.file+".json"))
        print(s.file,r.summary.decision,r.summary.totalMS,r.summary.reason)
        if let labels = s.expectedFrames(for: Settings()), labels.count != r.summary.frames || r.summary.mismatchedFrames != [] {
            faults.append("Frame-level mismatch: " + s.file + " " + String(describing:r.summary.mismatchedFrames))
        }
        if r.summary.decision == "Failed" { faults.append(s.file + ": " + r.summary.reason) }
        if r.summary.expected != r.summary.decision { faults.append("Unexpected decision for " + s.file) }
        if r.summary.decision == "Clear", let dest = r.output,
           try Data(contentsOf:dest) != Data(contentsOf:s.url) { faults.append("Clear bytes changed: " + s.file) }
        if ["sequence.gif","sequence.apng","sequence.tiff","pages.pdf","with-audio.mp4","mixed.webm"].contains(s.file) {
            let expected = s.file == "pages.pdf" ? 2 : 3
            if r.summary.frames != expected || r.summary.maskedFrames < 1 { faults.append("Missing page/frame: " + s.file) }
            if let url = r.output, s.file.hasPrefix("sequence"), let src = CGImageSourceCreateWithURL(url as CFURL,nil), CGImageSourceGetCount(src) != expected {
                faults.append("Output frame count: " + s.file)
            }
            if let url = r.output, ["with-audio.mp4","mixed.webm"].contains(s.file) {
                let asset = AVURLAsset(url:url)
                if try await asset.loadTracks(withMediaType:.audio).count != 1 { faults.append("Video lost audio.") }
                let duration = try await asset.load(.duration)
                if abs(duration.seconds-1.0)>0.1 { faults.append("Video duration changed.") }
            }
        }
    }
    let chosen = all.filter { ["portrait.jpg","jemison.webp","palm.png","coffee.tiff","rocket.bmp","two-people.jpg","thumbnail.png","alpha.png"].contains($0.file) }
    try await verifyRouting(chosen, policy: policy, output: output.appendingPathComponent("photo-routing.json"))
    for profile in Profile.allCases {
        var settings = Settings(); settings.automaticRouting = false; settings.profile = profile
        for pass in ["First pass","Repeat"] {
            var result = [Summary]()
            for s in chosen {
                let r = try await pipeline(s.url,settings:settings,policy:policy,expected:s.expected(settings))
                result.append(r.summary)
                if r.summary.decision == "Failed" { faults.append(profile.rawValue + " · " + s.file + " · " + r.summary.reason) }
            }
            comparisons.append(benchmarkRow(profile:profile,pass:pass,results:result))
        }
    }
    let invalid = output.appendingPathComponent("broken.png"); try Data([0,1,2,3]).write(to:invalid)
    let failed = try await pipeline(invalid,settings:Settings(),policy:policy)
    if failed.summary.decision != "Failed" || failed.output != nil { faults.append("Invalid input was cleared.") }
    try pretty(reports).write(to:output.appendingPathComponent("samples.json"),atomically:true,encoding:.utf8)
    try pretty(comparisons).write(to:output.appendingPathComponent("benchmark.json"),atomically:true,encoding:.utf8)
    try FileManager.default.removeItem(at:invalid)
    do { try await verifyTreatments(all,policy:policy) }
    catch { faults.append("Regional painting · " + error.localizedDescription) }
    do { try await verifyVideos(all, policy: policy, into: output) }
    catch { faults.append("Video · " + error.localizedDescription) }
    do { try await verifyInlinePlayback(all, policy: policy, directory: output) }
    catch { faults.append("Inline playback · " + error.localizedDescription) }
    do { try await verifyGalleryProtection(all, policy: policy, into: output) }
    catch { faults.append("Gallery protection · " + error.localizedDescription) }
    do { try await verifyThumbnailModels(all, policy: policy, directory: output) }
    catch { faults.append("Thumbnail workflows · " + error.localizedDescription) }
    let environment = ProcessInfo.processInfo.environment
    if let fixtures = environment["FILTER_TEST_FIXTURES"] {
        do {
            try await verifyProtection(all, policy: policy, fixtures: URL(fileURLWithPath: fixtures),
                                       report: output.appendingPathComponent("protection-benchmark.json"))
        } catch { faults.append("Frame protection · " + error.localizedDescription) }
        do {
            try await verifyPersonDetails(all, policy: policy, fixtures: URL(fileURLWithPath: fixtures),
                                          report: output.appendingPathComponent("person-details-benchmark.json"))
        } catch { faults.append("Person details · " + error.localizedDescription) }
    }
    if !faults.isEmpty { throw FilterError.message(faults.joined(separator:"\n")) }
    let metadata = environment["FILTER_TEST_RELEASE_METADATA"].map { URL(fileURLWithPath: $0) }
    if environment["FILTER_TEST_UPDATES"] == "1", let previous = try await Updates.latest(metadataOnRateLimit: metadata) {
        let stage = workRoot.appendingPathComponent("signed-release")
        try FileManager.default.createDirectory(at:stage,withIntermediateDirectories:true)
        let verified = try await Updates.stageVerified(previous,in:stage)
        guard FileManager.default.fileExists(atPath:verified.path) else { throw ScanFailure.unsupported }
        let status = try await Policy.refresh()
        try pretty(["verifiedRelease":previous.tag_name,"configuration":status]).write(to:output.appendingPathComponent("updates.json"),atomically:true,encoding:.utf8)
    }
}
let args = CommandLine.arguments
if args == [args[0], "--audit-update-cleanup"] {
    let directory = FileManager.default.temporaryDirectory
    func candidates() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("FilterOnly-") && UUID(uuidString: String($0.lastPathComponent.dropFirst(11))) != nil }
    }
    do {
        let before = try candidates()
        SessionStorage.cleanLegacyUpdates()
        let after = try candidates()
        print("Temporary directory: " + directory.resolvingSymlinksInPath().path)
        print("Removed: " + Set(before).subtracting(after).map(\.lastPathComponent).sorted().joined(separator: ", "))
        print("Remaining: " + after.map(\.lastPathComponent).sorted().joined(separator: ", "))
    } catch { print(error.localizedDescription); exit(1) }
} else if args.count == 3 && args[1] == "--verify-released" {
    Task {
        do {
            defer { try? FileManager.default.removeItem(at: workRoot) }
            guard let release = try await Updates.latest(), release.tag_name == args[2] else { throw FilterError.message("Unexpected latest private release.") }
            try FileManager.default.createDirectory(at: workRoot, withIntermediateDirectories: true)
            _ = try await Updates.stageVerified(release, in: workRoot)
        } catch { FileHandle.standardError.write(Data(error.localizedDescription.utf8)); exit(1) }
        exit(0)
    }
    dispatchMain()
} else if args.count == 5 && args[1] == "--verify-local-update" {
    do {
        let hash = SHA256.hash(data: try Data(contentsOf: URL(fileURLWithPath: args[3]), options: .mappedIfSafe))
        let digest = "sha256:" + hash.map { String(format: "%02x", $0) }.joined()
        try Updates.verifySignature(tag: args[2], digest: digest, signature: URL(fileURLWithPath: args[4]))
    } catch { print(error.localizedDescription); exit(1) }
} else if args.count == 3 && args[1] == "--verify" {
    Task {
        do { try await verifyBundle(URL(fileURLWithPath:args[2])); exit(0) }
        catch { FileHandle.standardError.write(Data((error.localizedDescription+"\n").utf8)); exit(1) }
    }
    dispatchMain()
} else {
    FilterStudio.main()
}
