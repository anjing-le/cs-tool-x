import AppKit

/// Scale native coordinates instead of rebuilding workspaces or resizing every font separately.
@MainActor enum InterfaceZoom {
  static let levels = Array(stride(from: 80, through: 150, by: 10))
  static let preferenceKey = "interfaceZoomPercent"
  static private(set) var percent: Int = {
    let saved = UserDefaults.standard.integer(forKey: preferenceKey)
    return levels.contains(saved) ? saved : 100
  }()
  private static let hosts = NSHashTable<ZoomViewport>.weakObjects()
  static var factor: CGFloat { CGFloat(percent) / 100 }
  static var canIncrease: Bool { percent < levels.last! }
  static var canDecrease: Bool { percent > levels.first! }

  static func change(_ direction: Int) {
    let index = levels.firstIndex(of: percent) ?? 2
    let next = direction == 0 ? 100 : levels[min(levels.count - 1, max(0, index + direction))]
    guard next != percent else { return }
    percent = next
    UserDefaults.standard.set(next, forKey: preferenceKey)
    for host in hosts.allObjects { host.updateZoom() }
  }

  static func install(in window: NSWindow, fitContent: Bool = false) {
    guard let content = window.contentView, !(content is ZoomViewport) else { return }
    let host = ZoomViewport(content: content, fitContent: fitContent)
    window.contentView = host
    hosts.add(host)
    host.updateZoom()
  }

  static func handle(_ event: NSEvent) -> Bool {
    let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
    guard flags == .command || flags == [.command, .shift],
      let window = event.window,
      window.contentView is ZoomViewport,
      !((window.firstResponder as? NSTextView)?.hasMarkedText() ?? false)
    else { return false }
    switch event.keyCode {
    case 24, 69: change(1) // Command = / +, including the numeric keypad.
    case 27, 78:
      guard flags == .command else { return false }
      change(-1)
    case 29, 82:
      guard flags == .command else { return false }
      change(0)
    default: return false
    }
    return true
  }
}

/// Bounds give AppKit, SwiftUI, text editors, WebKit and terminal the same logical scale.
/// The view hierarchy, first responder, undo stack and sessions stay alive.
@MainActor final class ZoomViewport: NSView {
  let content: NSView
  private let naturalSize: NSSize
  private let fitContent: Bool
  private var scroll: NSScrollView?
  private var document: NSView?
  private var updating = false
  override var isFlipped: Bool { true }
  init(content: NSView, fitContent: Bool) {
    self.content = content
    self.fitContent = fitContent
    naturalSize = content.frame.size
    super.init(frame: content.frame)
    content.autoresizingMask = []
    if fitContent {
      let scroll = NSScrollView()
      scroll.drawsBackground = false
      scroll.hasVerticalScroller = true
      scroll.hasHorizontalScroller = true
      scroll.autohidesScrollers = true
      scroll.scrollerStyle = .overlay
      let document = ZoomDocument(frame: content.frame)
      document.addSubview(content)
      scroll.documentView = document
      self.document = document
      self.scroll = scroll
      addSubview(scroll)
    } else {
      addSubview(content)
    }
  }
  required init?(coder: NSCoder) { nil }
  override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    updateZoom()
  }
  func updateZoom() {
    guard !updating else { return }
    updating = true
    defer { updating = false }
    let scale = InterfaceZoom.factor
    if fitContent, let window {
      let available = (window.sheetParent?.screen ?? window.screen ?? NSScreen.main)?.visibleFrame.size
        ?? NSSize(width: 1440, height: 900)
      window.setContentSize(NSSize(
        width: min(naturalSize.width * scale, max(320, available.width - 48)),
        height: min(naturalSize.height * scale, max(240, available.height - 80))))
    }
    setBoundsSize(NSSize(width: frame.width / scale, height: frame.height / scale))
    if let scroll {
      scroll.frame = bounds
      document?.setFrameSize(naturalSize)
      content.frame = NSRect(origin: .zero, size: naturalSize)
    } else {
      content.frame = bounds
    }
    content.needsLayout = true
    content.layoutSubtreeIfNeeded()
    needsDisplay = true
    window?.invalidateCursorRects(for: content)
  }
}

private final class ZoomDocument: NSView {
  override var isFlipped: Bool { true }
}

/// The same borderless native window pattern used by FinanceX / EnglishX.
final class WorkbenchWindow: NSWindow {
  private var restoredFrame: NSRect?
  var onNavigate: ((Bool) -> Bool)?
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if InterfaceZoom.handle(event) { return true }
    let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
    if flags == .command, event.keyCode == 33 || event.keyCode == 30,
      let onNavigate
    {
      if event.isARepeat { return true }
      if onNavigate(event.keyCode == 30) { return true }
    }
    return super.performKeyEquivalent(with: event)
  }
  init(contentRect: NSRect) {
    super.init(
      contentRect: contentRect, styleMask: [.borderless, .closable, .miniaturizable, .resizable],
      backing: .buffered, defer: false)
    title = "cs-tool-x"
    isReleasedWhenClosed = false
    isOpaque = false
    backgroundColor = .clear
    hasShadow = true
    collectionBehavior.insert(.fullScreenPrimary)
  }
  override func sendEvent(_ event: NSEvent) {
    if attachedSheet == nil, NSApp.modalWindow == nil,
      event.type == .otherMouseDown || event.type == .otherMouseUp,
      event.buttonNumber == 3 || event.buttonNumber == 4,
      let onNavigate
    {
      // Consume the pair; one navigation on release, scoped to this window only.
      if event.type == .otherMouseDown { return }
      if onNavigate(event.buttonNumber == 4) { return }
    }
    super.sendEvent(event)
    if event.type == .cursorUpdate || event.type == .leftMouseUp {
      WritingCursors.update(in: self, at: event.locationInWindow)
    }
  }
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { true }
  override func performClose(_ sender: Any?) { if attachedSheet == nil { close() } }
  override func performMiniaturize(_ sender: Any?) { miniaturize(sender) }
  func toggleDesktopMaximize() {
    guard !styleMask.contains(.fullScreen), let visible = screen?.visibleFrame else { return }
    if let previous = restoredFrame, frame == visible {
      let width = min(previous.width, visible.width)
      let height = min(previous.height, visible.height)
      let restored = NSRect(
        x: min(max(previous.minX, visible.minX), visible.maxX - width),
        y: min(max(previous.minY, visible.minY), visible.maxY - height), width: width,
        height: height)
      setFrame(restored, display: true)
      restoredFrame = nil
    } else {
      restoredFrame = frame
      setFrame(visible, display: true)
    }
  }
}
final class WorkbenchSurface: NSView {
  private let dragRegion = WorkbenchDragRegion()
  private var cursorTracking: WritingCursorTracking!
  override var isFlipped: Bool { true }
  override init(frame: NSRect) {
    super.init(frame: frame)
    cursorTracking = WritingCursorTracking(view: self)
    wantsLayer = true
    layer?.cornerRadius = 12
    layer?.masksToBounds = true
    layer?.backgroundColor = Theme.paper.cgColor
  }
  required init?(coder: NSCoder) { nil }
  override func draw(_ dirtyRect: NSRect) {
    CrayonInk.paper.setFill()
    bounds.fill()
  }
  func installDragRegion() { addSubview(dragRegion, positioned: .above, relativeTo: nil) }
  override func layout() {
    super.layout()
    dragRegion.frame = NSRect(x: 148, y: 0, width: max(0, bounds.width - 248), height: 28)
  }
}
final class WorkbenchDragRegion: NSView, WritingCursorProviding {
  private var dragging = false
  var writingCursorRole: WritingCursorRole { dragging ? .dragging : .drag }
  override var mouseDownCanMoveWindow: Bool { false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with event: NSEvent) {
    guard let window = window as? WorkbenchWindow, !window.styleMask.contains(.fullScreen) else {
      return
    }
    if event.clickCount == 2 {
      window.toggleDesktopMaximize()
      return
    }
    dragging = true
    WritingCursors.cursor(for: .dragging).push()
    defer {
      dragging = false
      NSCursor.pop()
      WritingCursors.update(in: window, at: window.mouseLocationOutsideOfEventStream)
    }
    window.performDrag(with: event)
  }
}
