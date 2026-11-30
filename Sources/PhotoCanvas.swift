import AppKit
import SwiftUI

struct PhotoCanvas: View {
    let result: ResultFile
    @ObservedObject var model: Workbench
    @State private var showingOriginal = false

    @Environment(\.controlActiveState) private var windowState
    private var isMovie: Bool { isMovieInput(result.input) }

    private var allowsOriginal: Bool {
        result.output != nil && result.originalPreview != nil && result.firstFrame?.adult?.blocksFrame != true
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                if hasNeighbours { stepButton(-1) }
                Text(result.summary.file).font(.headline).lineLimit(1)
                    .frame(maxWidth: .infinity)
                if hasNeighbours { stepButton(1) }
            }
            Group {
                if isMovie && showingOriginal {
                    InlineMovie(result: result, version: .original) { Color.black }
                } else if showingOriginal && allowsOriginal {
                    poster(url: result.originalPreview, original: true)
                } else if result.output != nil, result.summary.video != nil {
                    InlineMovie(result: result) { poster(url: result.preview, original: false) }
                } else if AnimationReader.supports(result) {
                    AnimatedPreview(result: result) { poster(url: result.preview, original: false) }
                } else {
                    poster(url: result.preview, original: false)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack {
                if isMovie {
                    Button(showingOriginal ? "Show filtered" : "Show original") { showingOriginal.toggle() }
                        .accessibilityIdentifier("toggleOriginalMovie")
                } else if allowsOriginal { HoldOriginal(showing: $showingOriginal).fixedSize() }
                if let output = result.output, result.summary.video != nil || result.summary.frames > 1 {
                    Button("Open filtered file") { NSWorkspace.shared.open(output) }
                }
            }
        }.padding(20)
        .onChange(of: windowState) { _, state in
            if state == .inactive { showingOriginal = false }
        }
        .onDisappear { showingOriginal = false }
    }

    private var hasNeighbours: Bool {
        model.adjacentGalleryResult(-1) != nil || model.adjacentGalleryResult(1) != nil
    }

    private func stepButton(_ offset: Int) -> some View {
        let previous = offset < 0
        let title = previous ? "Previous file" : "Next file"
        return Button {
            model.stepGallery(offset)
        } label: {
            Label(title, systemImage: previous ? "chevron.left" : "chevron.right").labelStyle(.iconOnly)
        }
        .keyboardShortcut(previous ? .leftArrow : .rightArrow, modifiers: [])
        .disabled(model.adjacentGalleryResult(offset) == nil)
        .accessibilityIdentifier(previous ? "previousFile" : "nextFile")
        .help(title)
    }

    @ViewBuilder private func poster(url: URL?, original: Bool) -> some View {
        if let url, let image = NSImage(contentsOf: url) {
            Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                .accessibilityLabel(original ? "Original preview" : "Filtered preview")
                .overlay {
                    if !original, let people = result.firstFrame?.personDetails, people.count > 1 {
                        PersonMarkers(people: people)
                    }
                }
        } else {
            ContentUnavailableView("Preview unavailable", systemImage: "photo.badge.exclamationmark")
        }
    }
}
