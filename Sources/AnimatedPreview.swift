import ImageIO
import SwiftUI
import UniformTypeIdentifiers

actor AnimationReader {
    let count, passes: Int
    private let source: CGImageSource
    private let edge: Int

    static func supports(_ result: ResultFile) -> Bool {
        guard let output = result.output, output.isFileURL, result.summary.frames > 1,
              result.summary.video == nil, result.summary.decision == "Clear" || result.summary.decision == "Masked" else { return false }
        let type = result.summary.inputType
        return output.pathExtension.lowercased() == "apng" || type == UTType.gif.identifier ||
            type == UTType.png.identifier || type == UTType.webP.identifier || type.lowercased().contains("heics")
    }

    static func open(_ result: ResultFile, edge: Int) async throws -> AnimationReader {
        guard supports(result), let output = result.output,
              let src = CGImageSourceCreateWithURL(output as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(src) == result.summary.frames else {
            throw FilterError.message("Unable to open the completed filtered animation.")
        }
        let props = CGImageSourceCopyProperties(src, nil) as? [String: Any] ?? [:]
        return AnimationReader(src, count: result.summary.frames, passes: animationPasses(props), edge: edge)
    }

    private init(_ src: CGImageSource, count: Int, passes: Int, edge: Int) {
        source = src
        self.count = count
        self.passes = passes
        self.edge = min(2048, max(1, edge))
    }

    func frame(_ index: Int) throws -> (image: CGImage, delay: Double) {
        try Task.checkCancellation()
        return try autoreleasepool {
            guard (0..<count).contains(index),
                  let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any],
                  let image = CGImageSourceCreateThumbnailAtIndex(source, index, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: edge,
                    kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
                  CGImageSourceGetStatusAtIndex(source, index) == .statusComplete else {
                throw FilterError.message("Unreadable filtered animation frame \(index + 1).")
            }
            // Zero-delay frames still yield to the display rather than spinning.
            let delay = min(65535, max(1.0 / 120.0, animationFrameDelay(props)))
            return (image, delay)
        }
    }
}

@MainActor final class AnimationPlayback: ObservableObject {
    @Published private(set) var image: CGImage?
    @Published private(set) var playing = false
    @Published private(set) var issue: String?
    private(set) var index = 0, pass = 1
    private var completed = false
    private var reader: AnimationReader?
    private var task: Task<Void, Never>?
    private var remaining = Duration.zero
    private var deadline: ContinuousClock.Instant?

    func pause() {
        if let deadline { remaining = max(.zero, ContinuousClock.now.duration(to: deadline)) }
        deadline = nil
        task?.cancel()
        task = nil
        playing = false
    }

    func reset() {
        pause()
        image = nil
        reader = nil
        index = 0
        pass = 1
        completed = false
        issue = nil
        remaining = .zero
    }

    func play(_ result: ResultFile, edge: Int) {
        guard !playing else { return }
        if completed || issue != nil { reset() }
        playing = true
        task = Task {
            do {
                let stream: AnimationReader
                if let reader { stream = reader } else { stream = try await AnimationReader.open(result, edge: edge) }
                try Task.checkCancellation()
                reader = stream
                if image == nil {
                    let first = try await stream.frame(index)
                    try Task.checkCancellation()
                    image = first.image
                    remaining = .seconds(first.delay)
                }
                var due = ContinuousClock.now.advanced(by: remaining)
                while true {
                    try Task.checkCancellation()
                    deadline = due
                    let wrap = index + 1 == stream.count
                    if wrap && stream.passes > 0 && pass >= stream.passes {
                        try await ContinuousClock().sleep(until: due)
                        try Task.checkCancellation()
                        completed = true
                        playing = false
                        deadline = nil
                        task = nil
                        return
                    }
                    let next = wrap ? 0 : index + 1
                    // Decode one frame ahead; storage is independent of animation length.
                    let frame = try await stream.frame(next)
                    try await ContinuousClock().sleep(until: due)
                    try Task.checkCancellation()
                    if wrap, stream.passes > 0 { pass += 1 }
                    index = next
                    image = frame.image
                    due = max(due, ContinuousClock.now).advanced(by: .seconds(frame.delay))
                }
            } catch {
                if Task.isCancelled { return }
                reset()
                issue = error.localizedDescription
            }
        }
    }
}

struct AnimatedPreview<Poster: View>: View {
    let result: ResultFile
    @ViewBuilder let poster: () -> Poster
    @StateObject private var playback = AnimationPlayback()
    @Environment(\.displayScale) private var scale
    @Environment(\.controlActiveState) private var windowState

    var body: some View {
        GeometryReader { canvas in
            ZStack {
                if let image = playback.image {
                    Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFit()
                        .accessibilityLabel("Filtered animation")
                } else { poster() }
                if playback.playing {
                    if playback.image == nil { ProgressView("Preparing playback") }
                    VStack { Spacer(); HStack { Spacer()
                        Button { playback.pause() } label: { Image(systemName: "pause.fill").padding(7) }
                            .accessibilityLabel("Pause filtered animation").help("Pause filtered animation")
                            .padding(8)
                    } }
                } else {
                    VStack {
                        if let issue = playback.issue { Text(issue).font(.callout).padding(6).background(.regularMaterial) }
                        InlinePlayButton(label: "Play filtered animation", identifier: "playFilteredAnimation") {
                            playback.play(result, edge: Int(max(canvas.size.width, canvas.size.height) * scale))
                        }
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: windowState) { _, state in if state == .inactive { playback.pause() } }
        .onChange(of: result.id) { _, _ in playback.reset() }
        .onDisappear { playback.reset() }
    }
}
