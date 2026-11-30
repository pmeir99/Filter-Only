import AppKit
import ImageIO
import SwiftUI

struct GalleryItem: Identifiable {
    enum Status {
        case queued, filtering(MovieProgress?), finished(ResultFile, CGImage?), failed(String), cancelled

        var pending: Bool {
            switch self {
            case .queued, .filtering: return true
            default: return false
            }
        }
    }
    let sample: Sample
    var id: String { sample.file }
    var status = Status.queued
    var result: ResultFile? {
        if case let .finished(result, _) = status { return result }
        return nil
    }
}

extension Workbench {
    var galleryFinished: Int {
        gallery.filter {
            switch $0.status {
            case .finished, .failed: return true
            default: return false
            }
        }.count
    }

    func runGallery(_ samples: [Sample], warmup: Task<Void, Never>?) {
        guard !busy, !samples.isEmpty else { return }
        let chosen = settings
        gallery = samples.map { GalleryItem(sample: $0) }
        selected = galleryID
        busy = true
        progress = "Filtering samples"
        task = Task {
            defer {
                for index in gallery.indices where gallery[index].status.pending {
                    gallery[index].status = .cancelled
                }
                busy = false
                progress = ""
                task = nil
            }
            do {
                let policy = try Policy.current()
                await withTaskGroup(of: (Int, GalleryItem.Status).self) { group in
                    // Keep the full manifest on screen. Bound simultaneous decoders,
                    // model inputs and encoders on a 16 GB Mac.
                    var next = 0
                    @MainActor func enqueue(_ group: inout TaskGroup<(Int, GalleryItem.Status)>) {
                        let index = next, sample = samples[next]
                        next += 1
                        let movie = isMovieInput(sample.url) ? MovieProgress() : nil
                        gallery[index].status = .filtering(movie)
                        group.addTask {
                            do {
                                try Task.checkCancellation()
                                // Parallelize across files. Waiting on a second detector task here
                                // can occupy every worker before that detector gets to run.
                                let result = try await pipeline(sample.url, settings: chosen, policy: policy,
                                                                expected: sample.expected(chosen.target),
                                                                warmup: warmup, movieProgress: movie, overlapDetectors: false)
                                try Task.checkCancellation()
                                return (index, .finished(result, galleryThumbnail(result.preview)))
                            } catch is CancellationError {
                                return (index, .cancelled)
                            } catch {
                                return (index, .failed(error.localizedDescription))
                            }
                        }
                    }
                    while next < min(4, samples.count) && !Task.isCancelled { enqueue(&group) }
                    while let (index, status) = await group.next() {
                        gallery[index].status = status
                        if case let .finished(result, _) = status { results.append(result) }
                        progress = "\(galleryFinished) of \(samples.count) samples finished"
                        if next < samples.count && !Task.isCancelled { enqueue(&group) }
                    }
                }
            } catch {
                for index in gallery.indices where gallery[index].status.pending {
                    gallery[index].status = .failed(error.localizedDescription)
                }
                message = error.localizedDescription
            }
        }
    }
}

struct SampleGallery: View {
    @ObservedObject var model: Workbench
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Sample gallery").font(.title2.bold())
                    Text("\(model.galleryFinished) of \(model.gallery.count) finished")
                        .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
                Button("Run again") { model.samples() }.disabled(model.busy)
            }.padding()
            if model.gallery.contains(where: { $0.status.pending }) {
                ProgressView(value: Double(model.galleryFinished), total: Double(model.gallery.count))
                    .progressViewStyle(.linear).padding(.horizontal).padding(.bottom, 10)
                    .accessibilityLabel("Sample batch progress")
            }
            Divider()
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 182, maximum: 300), spacing: 12)],
                          alignment: .leading, spacing: 12) {
                    ForEach(model.gallery) { item in
                        GalleryCard(item: item) {
                            if let result = item.result { model.selected = result.id }
                        }
                    }
                }.padding()
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityIdentifier("sampleGallery")
    }
}

private struct GalleryCard: View {
    let item: GalleryItem
    let open: () -> Void
    private var status: (String, String, Color) {
        switch item.status {
        case .queued: return ("Queued", "clock", .secondary)
        case .filtering: return ("Filtering", "ellipsis.circle", .accentColor)
        case let .finished(result, _):
            switch result.summary.decision {
            case "Masked": return ("Masked", "paintbrush.fill", .indigo)
            case "Clear": return ("Clear", "checkmark.circle.fill", .green)
            default: return ("Failed", "exclamationmark.triangle.fill", .orange)
            }
        case .failed: return ("Failed", "exclamationmark.triangle.fill", .orange)
        case .cancelled: return ("Cancelled", "stop.circle", .secondary)
        }
    }
    var body: some View {
        Group {
            if item.result != nil { Button(action: open) { card }.buttonStyle(.plain) }
            else { card.accessibilityElement(children: .combine) }
        }
        .accessibilityIdentifier("gallery-" + item.sample.file)
        .help(item.result?.summary.reason ?? item.sample.note)
    }
    private var card: some View {
        let label = status
        return VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Color(nsColor: .controlBackgroundColor)
                if case let .finished(_, image?) = item.status {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                } else if case let .filtering(movie?) = item.status {
                    MovieProgressBar(tracker: movie, compact: true).padding(10)
                } else {
                    Image(systemName: isMovieInput(item.sample.url) ? "film" : "photo")
                        .font(.title2).foregroundStyle(.tertiary)
                }
            }.frame(height: 108).clipped()
            VStack(alignment: .leading, spacing: 4) {
                Text(item.sample.name).font(.headline).lineLimit(1)
                Text(item.sample.file).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                HStack {
                    Label(label.0, systemImage: label.1).foregroundStyle(label.2)
                    if let r = item.result, let expected = r.summary.expected,
                       r.summary.decision != expected || !(r.summary.mismatchedFrames ?? []).isEmpty {
                        Text("Mismatch").foregroundStyle(.orange)
                    }
                }.font(.caption.weight(.medium))
                if case let .failed(reason) = item.status {
                    Text(reason).font(.caption).lineLimit(2).foregroundStyle(.secondary)
                }
            }.padding(10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary) }
        .contentShape(Rectangle())
    }
}

/// Decode each finished thumbnail in its scan worker, including offscreen cards.
private func galleryThumbnail(_ url: URL?) -> CGImage? {
    guard let url, let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(source, 0, [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: 448
    ] as CFDictionary)
}

struct MovieProgressBar: View {
    let tracker: MovieProgress
    var compact = false

    private func time(_ seconds: Double) -> String {
        let t = Int(max(0, min(seconds, 315_576_000)) * 10)
        if t < 600 { return String(format: "0:%02d.%d", t / 10, t % 10) }
        if t >= 36_000 { return String(format: "%d:%02d:%02d", t / 36_000, t / 600 % 60, t / 10 % 60) }
        return String(format: "%d:%02d", t / 600, t / 10 % 60)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let state = tracker.snapshot
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(state.stage.rawValue).fontWeight(.medium)
                    Spacer(minLength: 4)
                    if let fraction = state.fraction { Text("\(Int(floor(fraction * 100)))%").monospacedDigit() }
                }
                if let fraction = state.fraction {
                    ProgressView(value: fraction).progressViewStyle(.linear)
                } else {
                    ProgressView().progressViewStyle(.linear)
                }
                if state.stage == .replaying {
                    Text("\(state.replayed) of \(state.replayTotal) clear frames written")
                } else if [.cadence, .decoding, .filtering].contains(state.stage) {
                    let timing = time(state.position) + (state.duration.map { " / " + time($0) } ?? "")
                    let frames = state.stage == .filtering ? "\(state.inspected) inspected" +
                        (state.dropped > 0 ? " · \(state.dropped) dropped" : "") : ""
                    let eta = state.scanSecondsRemaining.map { "≈ " + time($0.rounded(.up)) + " left" }
                    if compact {
                        Text([timing, eta].compactMap { $0 }.joined(separator: " · "))
                        if !frames.isEmpty { Text(frames) }
                    } else {
                        Text(([timing, frames].filter { !$0.isEmpty } + [eta].compactMap { $0 }).joined(separator: " · "))
                    }
                }
            }.font(.caption).monospacedDigit()
        }.accessibilityElement(children: .combine)
    }
}
