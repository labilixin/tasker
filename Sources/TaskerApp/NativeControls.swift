import AppKit
import SwiftUI

struct TitleInput: NSViewRepresentable {
    @Binding var text: String
    var focusRequest: Int
    var submit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> TitleField {
        let field = TitleField()
        field.font = .systemFont(ofSize: 15, weight: .semibold)
        field.placeholderString = "输入任务标题"
        field.bezelStyle = .roundedBezel
        field.controlSize = .large
        field.isBezeled = true
        if #available(macOS 26.0, *) { field.borderShape = .roundedRectangle }
        field.setAccessibilityLabel("任务标题")
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: TitleField, context: Context) {
        let coordinator = context.coordinator
        coordinator.input = self
        if field.stringValue != text, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true {
            field.stringValue = text
        }
        if coordinator.lastFocusRequest != focusRequest {
            coordinator.lastFocusRequest = focusRequest
            field.requestFocus()
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var input: TitleInput
        var lastFocusRequest: Int?

        init(_ input: TitleInput) { self.input = input }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField,
                  (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
            input.text = field.stringValue
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            if input.text != field.stringValue { input.text = field.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard command == #selector(NSResponder.insertNewline(_:)), !textView.hasMarkedText() else { return false }
            input.text = textView.string
            if !textView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                input.submit()
            }
            return true
        }
    }
}

final class TitleField: NSTextField {
    private var needsFocus = false

    func requestFocus() {
        needsFocus = true
        DispatchQueue.main.async { [weak self] in self?.focusIfReady() }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: window)
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(windowDidBecomeKey),
                                                   name: NSWindow.didBecomeKeyNotification, object: window)
            DispatchQueue.main.async { [weak self] in self?.focusIfReady() }
        }
    }

    @objc private func windowDidBecomeKey() {
        DispatchQueue.main.async { [weak self] in self?.focusIfReady() }
    }

    private func focusIfReady() {
        guard needsFocus, let window, window.isKeyWindow,
              window.makeFirstResponder(self) else { return }
        needsFocus = false
        if let editor = currentEditor(), (editor as? NSTextView)?.hasMarkedText() != true {
            editor.selectedRange = NSRange(location: (editor.string as NSString).length, length: 0)
        }
    }
}

struct ProgressInput: NSViewRepresentable {
    let progress: Int
    let tint: Color
    let label: String
    var preview: (Int?) -> Void
    var commit: (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> ProgressSlider {
        let slider = ProgressSlider()
        slider.minValue = 0
        slider.maxValue = 100
        slider.numberOfTickMarks = 11
        slider.isContinuous = true
        slider.controlSize = .small
        slider.target = context.coordinator
        slider.action = #selector(Coordinator.changed(_:))
        return slider
    }

    func updateNSView(_ slider: ProgressSlider, context: Context) {
        let coordinator = context.coordinator
        coordinator.input = self
        slider.setAccessibilityLabel("任务进度 · \(label)")
        slider.trackFillColor = NSColor(tint)
        if !slider.isTrackingMouse { slider.integerValue = progress }
        slider.onMouseCommit = { [weak coordinator] value in
            guard let coordinator else { return }
            coordinator.input.preview(nil)
            coordinator.input.commit(value)
        }
    }

    final class Coordinator: NSObject {
        var input: ProgressInput

        init(_ input: ProgressInput) { self.input = input }

        @objc func changed(_ slider: ProgressSlider) {
            let value = Int(slider.doubleValue.rounded())
            if slider.isTrackingMouse {
                input.preview(value)
            } else {
                input.commit(value)
            }
        }
    }
}

final class ProgressSlider: NSSlider {
    private(set) var isTrackingMouse = false
    var onMouseCommit: ((Int) -> Void)?

    override func mouseDown(with event: NSEvent) {
        isTrackingMouse = true
        // Mouse input snaps to the ticks, while saved values and arrow keys retain 1% precision.
        allowsTickMarkValuesOnly = true
        super.mouseDown(with: event)
        allowsTickMarkValuesOnly = false
        isTrackingMouse = false
        onMouseCommit?(Int(doubleValue.rounded()))
    }

    override func keyDown(with event: NSEvent) {
        let delta: Int
        switch event.specialKey {
        case .leftArrow, .downArrow: delta = -1
        case .rightArrow, .upArrow: delta = 1
        default:
            super.keyDown(with: event)
            return
        }
        let next = min(max(Int(doubleValue.rounded()) + delta, 0), 100)
        guard next != Int(doubleValue.rounded()) else { return }
        integerValue = next
        sendAction(action, to: target)
    }
}

