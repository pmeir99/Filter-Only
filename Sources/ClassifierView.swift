import SwiftUI
import UniformTypeIdentifiers

@MainActor final class ClassifierLibrary: ObservableObject {
    struct Row: Identifiable {
        let id: URL
        var status = "Ready"
        var record: ClassifierRecord?
    }
    @Published var rows = [Row]()
    @Published var busy = false
    @Published var message = ""
    @Published var selected: URL?
    private var worker: Task<Void,Never>?
    private let bookmarkKey = "classifier.authorizedFolders"
    func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image,.folder]
        panel.prompt = "Add to classifier"
        panel.message = "Select images or folders. Classify and Save writes results to the originals."
        FilePanels.present(panel) { response in
            guard response == .OK else { return }
            self.load(panel.urls, remember: true)
        }
    }
    var hasFolders: Bool { !(UserDefaults.standard.array(forKey: bookmarkKey) ?? []).isEmpty }
    func loadFolders() {
        var urls = [URL]()
        for bookmark in UserDefaults.standard.array(forKey: bookmarkKey) as? [Data] ?? [] {
            var stale = false
            if let url = (try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope,.withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale)) ?? (try? URL(resolvingBookmarkData:bookmark,options:.withoutUI,relativeTo:nil,bookmarkDataIsStale:&stale)) { urls.append(url) }
        }
        if urls.isEmpty { message = "Select the folder again to renew access." } else { load(urls, remember: true) }
    }
    private var scopes = [URL]()
    private func load(_ urls: [URL], remember: Bool) {
        guard !busy else { return }
        busy = true; message = "Finding images…"
        for url in urls where url.startAccessingSecurityScopedResource() { scopes.append(url) }
        worker = Task {
            let scan = Task.detached(priority:.utility) { () -> ([URL],[URL],[String]) in
                var images = Set<URL>(), folders = [URL](), errors = [String]()
                func add(_ url: URL) {
                    guard let v = try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.contentTypeKey]),
                          v.isRegularFile == true, v.isSymbolicLink != true, v.contentType?.conforms(to:.image) == true else { return }
                    images.insert(url.standardizedFileURL)
                }
                for url in urls {
                    if (try? url.resourceValues(forKeys:[.isDirectoryKey]).isDirectory) == true {
                        folders.append(url)
                        let files = FileManager.default.enumerator(at:url,includingPropertiesForKeys:[.contentTypeKey,.isRegularFileKey,.isSymbolicLinkKey],
                            options:[.skipsHiddenFiles,.skipsPackageDescendants],errorHandler:{ failed,error in
                                errors.append(failed.lastPathComponent + " · " + error.localizedDescription); return true
                            })
                        while let file = files?.nextObject() as? URL { if Task.isCancelled { break }; add(file) }
                    } else { add(url) }
                }
                return (images.sorted { $0.path < $1.path },folders,errors)
            }
            let (files,folders,errors) = await withTaskCancellationHandler(operation:{ await scan.value },onCancel:{scan.cancel()})
            if remember && !folders.isEmpty {
                let data = folders.compactMap { (try? $0.bookmarkData(options:.withSecurityScope,includingResourceValuesForKeys:nil,relativeTo:nil)) ?? (try? $0.bookmarkData()) }
                if !data.isEmpty { UserDefaults.standard.set(data,forKey:bookmarkKey) }
            }
            let existing = Set(rows.map(\.id))
            rows += files.filter { !existing.contains($0) }.map { Row(id:$0) }
            selected = selected ?? rows.first?.id
            message = errors.first ?? "\(rows.count) images selected"
            busy = false; worker = nil
        }
    }
    func clear() {
        guard !busy else { return }
        scopes.forEach { $0.stopAccessingSecurityScopedResource() }; scopes.removeAll()
        rows.removeAll(); selected = nil; message = ""
    }
    func readSelected() {
        guard let selected, let i = rows.firstIndex(where:{ $0.id == selected }) else { return }
        do {
            let saved = try PhotoMetadata.read(selected)
            rows[i].record = saved.record; rows[i].status = saved.location
        } catch { message = error.localizedDescription }
    }
    func cancel() { worker?.cancel() }
    func run(useSaved: Bool = false) {
        guard !busy else { return }
        busy = true
        worker = Task {
            var saved = 0, failed = 0
            for i in rows.indices {
                if Task.isCancelled { break }
                let url = rows[i].id
                message = "\(i+1) of \(rows.count) · \(url.lastPathComponent)"
                rows[i].status = "Analyzing…"
                let analysis = Task.detached(priority:.utility) { try autoreleasepool { try PhotoMetadata.classify(url,useSaved:useSaved) } }
                do {
                    let result = try await withTaskCancellationHandler(operation:{ try await analysis.value },onCancel:{ analysis.cancel() })
                    rows[i].status = result.location; rows[i].record = result.record; saved += 1
                } catch is CancellationError { rows[i].status = "Cancelled"; break }
                catch { rows[i].status = error.localizedDescription; failed += 1 }
            }
            message = (Task.isCancelled ? "Stopped · " : "") + "\(saved) saved · \(failed) skipped or failed"
            busy = false; worker = nil
        }
    }
}

struct ClassifierView: View {
    @ObservedObject var library: ClassifierLibrary
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Image Classifier").font(.largeTitle.bold())
            Text("Write style, people estimates, and NSFW results to the original files.").foregroundStyle(.secondary)
            HStack {
                Button("Add images or folders…") { library.choose() }.disabled(library.busy)
                if library.hasFolders { Button("Open saved folders") { library.loadFolders() }.disabled(library.busy) }
                Button("Read saved result") { library.readSelected() }.disabled(library.selected == nil || library.busy)
                Button("Clear list") { library.clear() }.disabled(library.busy || library.rows.isEmpty)
                Spacer()
                if library.busy { Button("Cancel") { library.cancel() } }
                else { Button("Classify and Save") { library.run() }.buttonStyle(.borderedProminent).disabled(library.rows.isEmpty) }
            }
            Button("Add Finder and Preview labels from saved results") { library.run(useSaved:true) }.disabled(library.busy || library.rows.isEmpty)
            Text(library.message).font(.caption).foregroundStyle(.secondary)
            List(library.rows,selection:$library.selected) { row in
                HStack { VStack(alignment:.leading) {
                    Text(row.id.lastPathComponent)
                    Text(row.id.deletingLastPathComponent().path).font(.caption).foregroundStyle(.secondary)
                }; Spacer(); Text(row.status).font(.caption) }.tag(row.id)
            }
            if let row = library.rows.first(where:{ $0.id == library.selected }), let record = row.record {
                Text("\(record.style) · \(record.personCount) people detected · \(record.nsfw ? "NSFW" : "Below NSFW threshold")").font(.headline)
                Text(record.alternatives.map(\.name).joined(separator:"  ·  ")).font(.caption).foregroundStyle(.secondary)
                ScrollView { VStack(alignment:.leading) {
                    ForEach(record.people.indices,id:\.self) { i in
                        let person = record.people[i]
                        Text("Person \(i+1) · \(person.ageGroup) · \(person.presentation)").help(person.reason ?? "Model estimates")
                    }
                }.frame(maxWidth:.infinity,alignment:.leading) }.frame(maxHeight:100)
            }
        }.padding(20).frame(minWidth:680,minHeight:410)
    }
}
