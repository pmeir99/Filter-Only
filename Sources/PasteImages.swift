import AppKit
import ImageIO
import UniformTypeIdentifiers

extension Workbench {
    func installPasteShortcut() {
        guard pasteMonitor == nil else { return }
        pasteMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .function, .numericPad])
            guard event.charactersIgnoringModifiers?.lowercased() == "v", mods == .command || mods == .control,
                  let self, self.canPasteIntoWorkspace, self.pasteImages(from: .general) else { return event }
            return nil
        }
    }
    var canPasteIntoWorkspace: Bool {
        guard !busy, let window = NSApp.keyWindow, window.sheetParent == nil, window.attachedSheet == nil,
              !(window is NSPanel), !(window.firstResponder is NSTextView) else { return false }
        return true
    }
    @discardableResult func pasteImages(from board: NSPasteboard) -> Bool {
        guard !busy else { return false }
        var inputs: [(URL,String?)] = []
        let folder = workRoot.appendingPathComponent(UUID().uuidString)
        do {
            for (i,item) in (board.pasteboardItems ?? []).enumerated() {
                if let value = item.string(forType: .fileURL), let url = URL(string: value), url.isFileURL {
                    inputs.append((url,nil)); continue
                }
                for type in item.types {
                    guard let ut = UTType(type.rawValue), ut.conforms(to: .image), let data = item.data(forType: type) else { continue }
                    guard let actual = CGImageSourceCreateWithData(data as CFData,nil).flatMap(CGImageSourceGetType),
                          let ext = UTType(actual as String)?.preferredFilenameExtension else { continue }
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let file = folder.appendingPathComponent("Pasted image \(i+1)."+ext)
                    try data.write(to: file); inputs.append((file,nil)); break
                }
            }
            guard !inputs.isEmpty else { return false }
            run(inputs); return true
        } catch { message = error.localizedDescription; return true }
    }
}
