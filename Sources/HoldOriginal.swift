import AppKit
import SwiftUI

/// Native down/up events keep comparison momentary for both pointer and keyboard.
final class HoldOriginalButton: NSButton {
    var setShowing: ((Bool) -> Void)?
    private(set) var showingOriginal = false
    private var keyCode: UInt16?
    private var mouseHeld = false
    private var eventMonitor: Any?
    private var observers = [NSObjectProtocol]()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        title = "Show original"
        image = NSImage(systemSymbolName: "eye", accessibilityDescription: nil)
        imagePosition = .imageLeading
        bezelStyle = .rounded
        setButtonType(.momentaryPushIn)
        identifier = NSUserInterfaceItemIdentifier("holdOriginal")
        setAccessibilityIdentifier("holdOriginal")
        toolTip = "Hold here or hold Option-O to compare. Release to return to the filtered view."
        setAccessibilityHelp(toolTip)
    }

    required init?(coder: NSCoder) { nil }

    override func mouseDown(with event: NSEvent) {
        beginMouseHold(inKeyWindow: window?.isKeyWindow == true)
    }

    func beginMouseHold(inKeyWindow: Bool) {
        guard isEnabled, inKeyWindow else { return }
        mouseHeld = true
        setHighlight()
    }

    override func mouseUp(with event: NSEvent) {
        mouseHeld = false
        setHighlight()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        stopObserving()
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        let center = NotificationCenter.default
        for (name, object) in [(NSWindow.didResignKeyNotification, window as AnyObject),
                               (NSApplication.didResignActiveNotification, NSApp as AnyObject)] {
            observers.append(center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.cancelHold() }
            })
        }
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            let consumed = MainActor.assumeIsolated { self?.consume(event) ?? false }
            return consumed ? nil : event
        }
    }

    private func consume(_ event: NSEvent) -> Bool {
        if event.type == .leftMouseDown, keyCode != nil {
            cancelHold()
        } else if event.type == .leftMouseUp, mouseHeld {
            mouseHeld = false
            setHighlight()
        } else if event.type == .keyUp, event.keyCode == keyCode {
            keyCode = nil
            setHighlight()
            return true
        } else if event.type == .flagsChanged, !event.modifierFlags.contains(.option), keyCode != nil,
                  keyCode != 49 && keyCode != 36 {
            keyCode = nil
            setHighlight()
        } else if event.type == .keyDown, let keyCode, keyCode != event.keyCode {
            cancelHold()
        } else if event.type == .keyDown, window?.isKeyWindow == true, event.window === window, isEnabled {
            let modifiers = event.modifierFlags.intersection([.option, .command, .shift, .control])
            let shortcut = modifiers == .option && event.charactersIgnoringModifiers?.lowercased() == "o"
            let focusedPress = window?.firstResponder === self && modifiers.isEmpty && (event.keyCode == 49 || event.keyCode == 36)
            if shortcut || focusedPress {
                if !event.isARepeat { keyCode = event.keyCode; setHighlight() }
                return true
            }
        }
        return false
    }

    override func resignFirstResponder() -> Bool {
        cancelHold()
        return super.resignFirstResponder()
    }

    private func setHighlight() {
        let active = mouseHeld || keyCode != nil
        let stateValue: NSControl.StateValue = active ? .on : .off
        guard showingOriginal != active else { return }
        showingOriginal = active
        state = stateValue
        highlight(active)
        setShowing?(active)
    }

    func cancelHold() {
        keyCode = nil
        mouseHeld = false
        setHighlight()
    }

    func stopObserving() {
        cancelHold()
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor); self.eventMonitor = nil }
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
    }
}

struct HoldOriginal: NSViewRepresentable {
    @Binding var showing: Bool

    func makeNSView(context: Context) -> HoldOriginalButton { HoldOriginalButton(frame: .zero) }
    func updateNSView(_ button: HoldOriginalButton, context: Context) {
        button.setShowing = { active in showing = active }
    }
    static func dismantleNSView(_ button: HoldOriginalButton, coordinator: ()) {
        button.stopObserving()
        button.setShowing = nil
    }
}
