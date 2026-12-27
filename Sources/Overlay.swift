import AppKit
import Carbon

final class Glass: NSPanel {
  override var canBecomeKey: Bool { true }
  init(frame: CGRect, view: NSView, picking: Bool) {
    super.init(
      contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    backgroundColor = .clear
    isOpaque = false
    hasShadow = false
    hidesOnDeactivate = false
    level = picking ? .screenSaver : .init(rawValue: NSWindow.Level.floating.rawValue + 1)
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    contentView = view
    isReleasedWhenClosed = false
    acceptsMouseMovedEvents = true
  }
}

extension NSScreen {
  var number: CGDirectDisplayID {
    (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! NSNumber).uint32Value
  }
}

final class PickerView: NSView {
  var selected: (Region?) -> Void = { _ in }
  private var anchor: CGPoint?
  private var box = CGRect.zero
  override var acceptsFirstResponder: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
  override func cancelOperation(_ sender: Any?) { selected(nil) }
  override func keyDown(with event: NSEvent) { if event.keyCode == 53 { selected(nil) } }
  override func rightMouseDown(with event: NSEvent) { selected(nil) }
  override func mouseDown(with event: NSEvent) {
    anchor = event.locationInWindow
    mouseDragged(with: event)
  }
  override func mouseDragged(with event: NSEvent) {
    guard let a = anchor else { return }
    let b = event.locationInWindow
    box = CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y).standardized.integral
      .intersection(bounds)
    needsDisplay = true
  }
  override func mouseUp(with event: NSEvent) {
    mouseDragged(with: event)
    guard box.width >= 64, box.height >= 64, let window, let screen = window.screen else {
      anchor = nil
      box = .zero
      needsDisplay = true
      return
    }
    selected(
      Region(
        display: screen.number, rect: window.convertToScreen(box), screen: screen.frame,
        scale: screen.backingScaleFactor))
  }
  override func draw(_ dirtyRect: NSRect) {
    NSColor.black.withAlphaComponent(0.43).setFill()
    bounds.fill()
    if !box.isEmpty {
      box.fill(using: .clear)
      NSColor.systemMint.setStroke()
      NSBezierPath(rect: box).stroke()
    }
    let label =
      anchor == nil
      ? "Drag to select  •  64 × 64 minimum  •  Esc to cancel"
      : "\(Int(box.width)) × \(Int(box.height)) pt"
    let attrs: [NSAttributedString.Key: Any] = [
      .foregroundColor: NSColor.white,
      .font: NSFont.monospacedSystemFont(ofSize: 14, weight: .medium),
    ]
    let size = label.size(withAttributes: attrs)
    let point = CGPoint(x: bounds.midX - size.width / 2, y: bounds.maxY - 95)
    NSColor.black.withAlphaComponent(0.85).setFill()
    NSBezierPath(
      roundedRect: CGRect(origin: point, size: size).insetBy(dx: -16, dy: -10), xRadius: 12,
      yRadius: 12
    ).fill()
    label.draw(at: point, withAttributes: attrs)
  }
}

final class Ink: NSView {
  var color = NSColor.systemYellow
  var width: CGFloat = 5
  private var strokes: [(NSBezierPath, NSColor)] = []
  private var active = false
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
  override func mouseDown(with event: NSEvent) {
    begin(event.locationInWindow)
  }
  func begin(_ p: CGPoint) {
    let path = NSBezierPath()
    path.lineWidth = width
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    path.move(to: p)
    path.line(to: CGPoint(x: p.x + 0.01, y: p.y))
    strokes.append((path, color))
    active = true
    needsDisplay = true
  }
  override func mouseDragged(with event: NSEvent) {
    extend(event.locationInWindow)
  }
  func extend(_ point: CGPoint) {
    guard active else { return }
    strokes.last?.0.line(to: point)
    needsDisplay = true
  }
  override func mouseUp(with event: NSEvent) { active = false }
  func undo() {
    active = false
    _ = strokes.popLast()
    needsDisplay = true
  }
  func clear() {
    active = false
    strokes.removeAll()
    needsDisplay = true
  }
  override func draw(_ dirtyRect: NSRect) {
    // A near-transparent surface receives mouse-down even on untouched pixels.
    NSColor.black.withAlphaComponent(window?.ignoresMouseEvents == false ? 0.005 : 0).setFill()
    bounds.fill(using: .copy)
    for (path, color) in strokes {
      let size = path.lineWidth
      path.lineWidth = size + 2
      NSColor.black.withAlphaComponent(0.65).setStroke()
      path.stroke()
      path.lineWidth = size
      color.setStroke()
      path.stroke()
    }
  }
}

// Register only specific key combinations. No keyboard event monitoring.
final class Shortcuts {
  static var perform: ((UInt32) -> Void)?
  private var keys: [EventHotKeyRef] = []
  func install(_ action: @escaping (UInt32) -> Void) -> [Int] {
    Self.perform = action
    var spec = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, _ in
        var id = EventHotKeyID()
        guard
          GetEventParameter(
            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
            nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr
        else { return OSStatus(eventNotHandledErr) }
        Shortcuts.perform?(id.id)
        return noErr
      }, 1, &spec, nil, nil)
    var conflicts = [Int]()
    for (i, key) in [kVK_ANSI_R, kVK_ANSI_D, kVK_ANSI_Z, kVK_ANSI_C].enumerated() {
      var ref: EventHotKeyRef?
      if RegisterEventHotKey(
        UInt32(key), UInt32(controlKey | optionKey),
        EventHotKeyID(signature: 0x4152_4344, id: UInt32(i)),
        GetApplicationEventTarget(), 0, &ref) == noErr, let ref
      {
        keys.append(ref)
      } else {
        conflicts.append(i)
      }
    }
    return conflicts
  }
}
