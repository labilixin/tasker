import AppKit
import Carbon
import SwiftUI

@main
@MainActor
enum TaskerMain {
    static func main() {
        let app = NSApplication.shared
        let controller = TaskerController()
        app.setActivationPolicy(.accessory)
        app.delegate = controller
        withExtendedLifetime(controller) { app.run() }
    }
}

@MainActor
private final class TaskerController: NSObject, NSApplicationDelegate {
    private let model = TaskerModel()
    private let panel = TaskPanel(
        contentRect: NSRect(x: 0, y: 0, width: 552, height: 644),
        styleMask: [.borderless], backing: .buffered, defer: false
    )
    private let hotKeys = HotKeys()
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "Tasker")
        appMenu.addItem(withTitle: "退出 Tasker", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            .target = NSApp
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)
        NSApp.mainMenu = mainMenu

        let registration = hotKeys.register { [weak self] action in
            switch action {
            case .list: self?.showList()
            case .create: self?.showCreate()
            }
        }
        model.listShortcutError = registration.list
        model.createShortcutError = registration.create
        model.onPageChanged = { [weak self] in
            guard let self, self.panel.isVisible else { return }
            self.positionPanel()
        }
        model.onIconVisibilityChanged = { [weak self] in self?.updateStatusItem() }
        model.onPanelPinChanged = { [weak self] in self?.updatePanelLevel() }
        model.onClosePanel = { [weak self] in self?.hidePanel() }
        model.onQuit = { NSApp.terminate(nil) }

        panel.onEscape = { [weak self] in self?.model.escape() }
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // The rounded glass supplies the window edge. AppKit's shadow can follow the rectangular panel frame.
        panel.hasShadow = false
        panel.isMovable = true
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: TaskerPanel(model: model))
        panel.title = "Tasker"
        panel.setAccessibilityLabel("Tasker")
        updatePanelLevel()
        updateStatusItem()
        model.load()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel()
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if panel.isVisible { panel.makeKeyAndOrderFront(nil) }
    }

    private func updateStatusItem() {
        if model.isIconVisible {
            guard statusItem == nil else { return }
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.image = TaskerIcon.menuBarImage()
            item.button?.target = self
            item.button?.action = #selector(togglePanel)
            item.button?.sendAction(on: .leftMouseDown)
            item.button?.toolTip = model.listShortcutError == nil ? "Tasker（\(TaskerShortcut.list.label)）" : "Tasker"
            statusItem = item
        } else if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    @objc private func togglePanel() {
        if panel.isKeyWindow, NSApp.isActive, model.page != .create {
            hidePanel()
        } else {
            showPanel()
        }
    }

    private func updatePanelLevel() {
        panel.level = model.isPanelPinned ? .floating : .normal
    }

    private func hidePanel() {
        model.showMoreMenu = false
        panel.orderOut(nil)
        NSApp.setActivationPolicy(.accessory)
    }

    private func showList() {
        model.showList()
        showPanel()
    }

    private func showCreate() {
        model.startCreate()
        showPanel()
    }

    private func showPanel() {
        if !panel.isVisible {
            model.load()
            positionPanel()
            NSApp.setActivationPolicy(.regular)
        }
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate()
        model.focusRequest += 1
    }

    private func positionPanel() {
        let mouse = NSEvent.mouseLocation
        let currentScreen = panel.isVisible ? panel.screen : nil
        let screen = currentScreen ?? NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let screen else { return }
        let bounds = screen.visibleFrame
        let width = min(552, bounds.width - 24)
        let preferredHeight: CGFloat
        switch model.page {
        case .list, .categories, .priorities, .report: preferredHeight = 644
        case .create, .details: preferredHeight = 592
        }
        let height = min(preferredHeight, bounds.height - 24)
        var x = panel.isVisible ? panel.frame.minX : bounds.maxX - width - 16
        var y = panel.isVisible ? panel.frame.maxY - height : bounds.maxY - height - 12
        if !panel.isVisible, let item = statusItem, item.isVisible, let button = item.button, let window = button.window {
            let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
            if screen.frame.intersects(rect) {
                x = rect.midX - width * 0.57
                y = min(bounds.maxY, rect.minY) - height - 8
            }
        }
        x = min(max(x, bounds.minX + 8), bounds.maxX - width - 8)
        y = min(max(y, bounds.minY + 8), bounds.maxY - height - 8)
        panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
    }
}

private final class TaskPanel: NSPanel {
    var onEscape: (() -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        // Tasker has no Edit menu to dispatch these commands.
        if modifiers == .command, let responder = firstResponder {
            let action: Selector?
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "a": action = #selector(NSResponder.selectAll(_:))
            case "c": action = #selector(NSText.copy(_:))
            case "v": action = #selector(NSText.paste(_:))
            case "x": action = #selector(NSText.cut(_:))
            default: action = nil
            }
            if let action, responder.tryToPerform(action, with: self) { return true }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == UInt16(kVK_Escape),
           (firstResponder as? NSTextView)?.hasMarkedText() != true {
            onEscape?()
            return
        }
        super.sendEvent(event)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

enum TaskerShortcut: UInt32 {
    case list = 1
    case create = 2

    var label: String {
        switch self {
        case .list: return "⌘⇧Space"
        case .create: return "⌘⌥⇧N"
        }
    }

    fileprivate var keyCode: UInt32 {
        switch self {
        case .list: return UInt32(kVK_Space)
        case .create: return UInt32(kVK_ANSI_N)
        }
    }

    fileprivate var modifiers: UInt32 {
        switch self {
        case .list: return UInt32(cmdKey | shiftKey)
        case .create: return UInt32(cmdKey | optionKey | shiftKey)
        }
    }
}

private final class HotKeys {
    private static let signature: OSType = 0x54534B52 // TSKR
    private var handler: EventHandlerRef?
    private var keys: [EventHotKeyRef] = []
    private var onAction: (@MainActor (TaskerShortcut) -> Void)?

    func register(_ onAction: @escaping @MainActor (TaskerShortcut) -> Void) -> (list: OSStatus?, create: OSStatus?) {
        self.onAction = onAction
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let target = GetEventDispatcherTarget()
        let status = InstallEventHandler(target, { _, event, context in
            guard let context, let event else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &id
            )
            guard status == noErr, id.signature == HotKeys.signature, let action = TaskerShortcut(rawValue: id.id) else {
                return OSStatus(eventNotHandledErr)
            }
            let keys = Unmanaged<HotKeys>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { keys.onAction?(action) }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)

        guard status == noErr else { return (status, status) }
        let list = register(.list, target: target)
        let create = register(.create, target: target)
        return (list, create)
    }

    private func register(_ action: TaskerShortcut, target: EventTargetRef?) -> OSStatus? {
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: action.rawValue)
        let status = RegisterEventHotKey(action.keyCode, action.modifiers, id, target, UInt32(kEventHotKeyExclusive), &ref)
        if let ref { keys.append(ref) }
        return status == noErr ? nil : status
    }

    deinit {
        for key in keys { UnregisterEventHotKey(key) }
        if let handler { RemoveEventHandler(handler) }
    }
}
