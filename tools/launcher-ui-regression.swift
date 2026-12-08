import AppKit
import SwiftUI
import ToolCore

@main struct LauncherRegression {
  @MainActor static func main() async throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.prohibited)
    // Real NSWindow dispatch against a local callback; no events posted to the desktop.
    let navigationWindow = WorkbenchWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100))
    navigationWindow.contentView = NSView()
    var visits: [Bool] = []
    navigationWindow.onNavigate = {
      visits.append($0)
      return true
    }
    func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags, repeatKey: Bool = false) -> NSEvent {
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
        windowNumber: navigationWindow.windowNumber, context: nil,
        characters: code == 33 ? "[" : "]",
        charactersIgnoringModifiers: code == 33 ? "[" : "]", isARepeat: repeatKey, keyCode: code)!
    }
    precondition(navigationWindow.performKeyEquivalent(with: key(33, .command)))
    precondition(navigationWindow.performKeyEquivalent(with: key(30, [.command, .capsLock])))
    _ = navigationWindow.performKeyEquivalent(with: key(33, .command, repeatKey: true))
    _ = navigationWindow.performKeyEquivalent(with: key(30, [.command, .shift]))
    precondition(
      visits == [false, true], "Brackets navigate once; shifted tab shortcut is untouched")
    for button in [3, 4] {
      for type in [CGEventType.otherMouseDown, .otherMouseUp] {
        let cg = CGEvent(
          mouseEventSource: nil, mouseType: type, mouseCursorPosition: .zero,
          mouseButton: CGMouseButton(rawValue: UInt32(button))!)!
        navigationWindow.sendEvent(NSEvent(cgEvent: cg)!)
      }
    }
    precondition(
      visits == [false, true, false, true], "Side button press/release navigates once per pair")
    let ordinary = CGEvent(
      mouseEventSource: nil, mouseType: .otherMouseUp, mouseCursorPosition: .zero,
      mouseButton: .center)!
    navigationWindow.sendEvent(NSEvent(cgEvent: ordinary)!)
    precondition(visits.count == 4, "Middle button is not navigation")
    navigationWindow.onNavigate = { _ in false }
    _ = navigationWindow.performKeyEquivalent(with: key(33, .command))
    precondition(visits.count == 4, "Rejected navigation cannot mutate history")
    print(
      "PASS: window-scoped Command brackets, repeat suppression, shifted shortcut isolation and mouse side-button dispatch; synthetic offscreen events, not physical mouse hardware"
    )
    let directory = URL(
      fileURLWithPath: CommandLine.arguments.count > 1
        ? CommandLine.arguments[1] : "Resources/Entrances")
    let artwork = LauncherArtwork(directory: directory)
    await artwork.load()
    precondition(artwork.images.count == 5, "All five entrance resources decode")
    precondition(
      artwork.images.values.allSatisfy { max($0.width, $0.height) <= 1536 },
      "Decoded image budget remains bounded")
    let cache = artwork.images["shell"]!
    await artwork.load()
    precondition(artwork.images["shell"] === cache, "Returning home reuses decoded artwork")
    var entered: [ToolModule] = []
    let host = LauncherHostingView(rootView: LauncherView(artwork: artwork) { entered.append($0) })
    let window = WorkbenchWindow(contentRect: NSRect(x: 0, y: 0, width: 1440, height: 850))
    window.contentView = host
    InterfaceZoom.change(0)
    InterfaceZoom.install(in: window)
    for (width, height) in [(1440, 850), (980, 680), (1920, 900)] {
      window.setContentSize(NSSize(width: width, height: height))
      host.layoutSubtreeIfNeeded()
      try await Task.sleep(nanoseconds: 80_000_000)
      let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
      host.cacheDisplay(in: host.bounds, to: rep)
      if CommandLine.arguments.count > 2 {
        let path = URL(fileURLWithPath: CommandLine.arguments[2] + "-\(width).png")
        try rep.representation(using: .png, properties: [:])!.write(to: path)
      }
      // Narrow paper gutters separate the rounded cards; artwork remains opaque.
      func sample(_ x: Double, _ y: Double) -> NSColor {
        rep.colorAt(x: Int(x / Double(width) * Double(rep.pixelsWide)),
          y: Int(y / Double(height) * Double(rep.pixelsHigh)))!.usingColorSpace(.sRGB)!
      }
      let paper = Theme.paper.usingColorSpace(.sRGB)!
      for (x, y) in [(2.0, 2.0), (Double(width) / 2, 30.0), (8.5, 8.5)] {
        let color = sample(x, y)
        precondition(color.alphaComponent > 0.99, "Opaque paper background")
        precondition(abs(color.redComponent - paper.redComponent) < 0.025 &&
          abs(color.greenComponent - paper.greenComponent) < 0.025 &&
          abs(color.blueComponent - paper.blueComponent) < 0.025,
          "Outer inset, rounded corner and inter-card gap reveal warm paper")
      }
      let image = sample(Double(width) / 8, 40)
      precondition(image.alphaComponent > 0.99 && min(image.redComponent, image.greenComponent, image.blueComponent) < 0.96,
        "Card interior retains illustration")
      func targets(_ view: NSView) -> [HitButton] {
        (view as? HitButton).map { [$0] } ?? view.subviews.flatMap(targets)
      }
      for percent in [80, 100, 120, 150] {
        InterfaceZoom.change(0)
        while InterfaceZoom.percent != percent {
          InterfaceZoom.change(InterfaceZoom.percent < percent ? 1 : -1)
        }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 60_000_000)
        let buttons = targets(host)
        precondition(buttons.count == 5, "Five independent native hit targets")
        let upper = buttons.sorted { $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY }.prefix(4)
          .sorted { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
        let lower = buttons.first { candidate in !upper.contains(where: { $0 === candidate }) }!
        for pair in zip(upper, upper.dropFirst()) {
          let left = pair.0.convert(pair.0.bounds, to: nil)
          let right = pair.1.convert(pair.1.bounds, to: nil)
          precondition(left.maxX < right.minX, "Adjacent entrance frames never overlap")
          let point = NSPoint(x: (left.maxX + right.minX) / 2, y: left.midY)
          let root = window.contentView!
          let parentPoint = root.superview?.convert(point, from: nil) ?? point
          precondition(!(root.hitTest(parentPoint) is HitButton), "Gutters cannot launch either neighbor")
        }
        let modules: [ToolModule] = [.terminal, .data, .git, .text, .utilities]
        for (button, module) in zip(upper + [lower], modules) {
          for x: CGFloat in [0.06, 0.5, 0.94] {
            for y: CGFloat in [0.10, 0.5, 0.90] {
              let point = button.convert(NSPoint(x: button.bounds.width * x, y: button.bounds.height * y), to: nil)
              let root = window.contentView!
              let parentPoint = root.superview?.convert(point, from: nil) ?? point
              let hit = root.hitTest(parentPoint)
              if hit !== button {
                print("Hit mismatch", percent, width, module, x, y, "button", button.frame, button.bounds,
                  "point", point, "viewport", window.contentView!.frame, window.contentView!.bounds,
                  "hit", String(describing: hit), "parent", parentPoint)
                print("host", host.frame, host.bounds, "flipped", host.isFlipped,
                  "correct host point", host.convert(point, from: nil),
                  "expected", button.accessibilityLabel() ?? "", "actual", (hit as? NSButton)?.accessibilityLabel() ?? "nil")
                fflush(stdout)
              }
              precondition(hit === button, "Each card left/center/right owns its native hit area at \(percent)% and \(width)px")
              let count = entered.count
              button.performClick(nil)
              precondition(entered.count == count + 1 && entered.last == module,
                "Every area dispatches exactly the owning module")
            }
          }
        }
      }
      InterfaceZoom.change(0)
    }
    print(
      "PASS: four independent upper entrances with responsive height and one full-width toolbox entrance at minimum, standard and wide sizes; five bounded cached illustrations; rounded outlined cards with narrow paper gutters. Offscreen rendering, not installed-window automation."
    )
  }
}
