import AppKit
import SwiftUI

@main struct InterfaceZoomRegression {
  @MainActor static func main() {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.prohibited)
    let saved = UserDefaults.standard.object(forKey: InterfaceZoom.preferenceKey)
    defer {
      InterfaceZoom.change(0)
      if let saved { UserDefaults.standard.set(saved, forKey: InterfaceZoom.preferenceKey) }
      else { UserDefaults.standard.removeObject(forKey: InterfaceZoom.preferenceKey) }
    }
    InterfaceZoom.change(0)
    let window = WorkbenchWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820))
    let surface = NSView(frame: NSRect(x: 0, y: 0, width: 1280, height: 820))
    let editor = NSTextView(frame: NSRect(x: 30, y: 50, width: 400, height: 200))
    editor.string = "保留正文与选区\n# Markdown"
    editor.setSelectedRange(NSRange(location: 2, length: 3))
    editor.allowsUndo = true
    surface.addSubview(editor)
    let label = Theme.label("连接、分支和工具")
    label.frame = NSRect(x: 500, y: 50, width: 200, height: 40)
    surface.addSubview(label)
    let swiftUI = NSHostingView(rootView: Text("SwiftUI 工作区").frame(maxWidth: .infinity))
    swiftUI.frame = NSRect(x: 10, y: 300, width: 800, height: 100)
    swiftUI.autoresizingMask = [.width]
    surface.addSubview(swiftUI)
    window.contentView = surface
    window.makeFirstResponder(editor)
    InterfaceZoom.install(in: window)
    let host = window.contentView as! ZoomViewport
    let responder = window.firstResponder
    let selection = editor.selectedRange()
    let original = editor.string
    func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = .command) -> NSEvent {
      NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
        windowNumber: window.windowNumber, context: nil, characters: "=",
        charactersIgnoringModifiers: "=", isARepeat: false, keyCode: code)!
    }
    precondition(window.performKeyEquivalent(with: key(24)), "Command = works without Shift")
    precondition(window.performKeyEquivalent(with: key(24, [.command, .shift, .capsLock])))
    precondition(InterfaceZoom.percent == 120)
    precondition(abs(surface.convert(label.bounds, from: label).width - 200) < 0.01)
    precondition(abs(label.convert(label.bounds, to: nil).width - 240) < 0.01,
      "Real label drawing and event coordinates scale together")
    for _ in 0..<20 { _ = InterfaceZoom.handle(key(69)) }
    precondition(InterfaceZoom.percent == 150 && !InterfaceZoom.canIncrease)
    window.setContentSize(NSSize(width: 1100, height: 700))
    precondition(abs(host.bounds.width - 1100 / 1.5) < 0.01, "Resize keeps the selected scale")
    precondition(abs(surface.frame.width - host.bounds.width) < 0.01)
    precondition(editor.string == original && editor.selectedRange() == selection)
    precondition(window.firstResponder === responder, "Zoom never rebuilds editors or focus")
    let splitter = SplitHandleView(frame: NSRect(x: 20, y: 20, width: 18, height: 200))
    splitter.axis = .horizontal
    splitter.primarySize = 100
    surface.addSubview(splitter)
    var resized: CGFloat = 0
    splitter.resize = { resized = $0 }
    func mouse(_ type: NSEvent.EventType, _ x: CGFloat) -> NSEvent {
      NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 70), modifierFlags: [],
        timestamp: 0, windowNumber: window.windowNumber, context: nil,
        eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    splitter.mouseDown(with: mouse(.leftMouseDown, 40))
    splitter.mouseUp(with: mouse(.leftMouseUp, 100))
    precondition(abs(resized - 140) < 0.01, "Split drag converts physical points to logical units")
    precondition(!InterfaceZoom.handle(key(27, [.command, .option])))
    precondition(!InterfaceZoom.handle(key(29, [.command, .shift])))
    for _ in 0..<20 { _ = InterfaceZoom.handle(key(78)) }
    precondition(InterfaceZoom.percent == 80 && !InterfaceZoom.canDecrease)
    _ = InterfaceZoom.handle(key(82))
    precondition(InterfaceZoom.percent == 100)
    InterfaceZoom.change(1)
    let sheet = CursorSheetWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 760),
      styleMask: [.borderless], backing: .buffered, defer: false)
    sheet.contentView = PaperSurface(frame: NSRect(x: 0, y: 0, width: 540, height: 760))
    InterfaceZoom.install(in: sheet, fitContent: true)
    let sheetHost = sheet.contentView as! ZoomViewport
    precondition(abs(sheetHost.frame.width / sheetHost.bounds.width - 1.1) < 0.01,
      "New sheets inherit zoom")
    for _ in 0..<10 { InterfaceZoom.change(1) }
    let available = (sheet.screen ?? NSScreen.main)!.visibleFrame.size
    precondition(sheet.frame.height <= available.height - 79, "Tall forms remain on screen")
    precondition(sheetHost.content.frame.size == NSSize(width: 540, height: 760),
      "Scroll tall forms without clipping their fields")
    precondition(UserDefaults.standard.integer(forKey: InterfaceZoom.preferenceKey) == 150)
    print("PASS: native and SwiftUI coordinate scaling, Cmd +/-/0 and keypad, modifier isolation, bounds, resizing, retained editor/focus/selection, inherited sheet zoom and scrollable on-screen form.")
  }
}
