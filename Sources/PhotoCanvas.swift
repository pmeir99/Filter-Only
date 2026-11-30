import AppKit
import SwiftUI

struct PhotoCanvas: View {
    let result: ResultFile
    @State private var showingOriginal = false
    @Environment(\.controlActiveState) private var windowState

    var body: some View {
        VStack(spacing: 10) {
            Text(result.summary.file).font(.headline).lineLimit(1)
            Group {
                if let url = showingOriginal ? result.originalPreview : result.preview,
                   let image = NSImage(contentsOf: url) {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                        .accessibilityLabel(showingOriginal ? "Original preview" : "Filtered preview")
                        .overlay {
                            if !showingOriginal, let people = result.firstFrame?.personDetails, people.count > 1 {
                                PersonMarkers(people: people)
                            }
                        }
                } else {
                    ContentUnavailableView("Preview unavailable", systemImage: "photo.badge.exclamationmark")
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack {
                if result.originalPreview != nil {
                    comparisonControl
                }
                if let output = result.output, result.summary.inputType.hasPrefix("Video") || result.summary.frames > 1 {
                    Button("Open filtered file") { NSWorkspace.shared.open(output) }
                }
            }
        }
        .padding(20)
        .onChange(of: windowState) { _, state in
            if state == .inactive { showingOriginal = false }
        }
        .onDisappear { showingOriginal = false }
    }

    private var compare: some View {
        Button {
            showingOriginal.toggle()
        } label: {
            Label(showingOriginal ? "Show filtered" : "Show original",
                  systemImage: showingOriginal ? "eye.slash" : "eye")
        }
        .keyboardShortcut("o", modifiers: [.option])
        .help("Compare the original and filtered frame (Option-O)")
    }

    @ViewBuilder private var comparisonControl: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            compare.buttonStyle(.glass)
        } else {
            compare.buttonStyle(.bordered)
        }
        #else
        compare.buttonStyle(.bordered)
        #endif
    }
}
