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
  func endStroke() { active = false }
  override func mouseUp(with event: NSEvent) { endStroke() }
  // AppKit can deliver Control-click as a secondary click.
  override func rightMouseDown(with event: NSEvent) { mouseDown(with: event) }
  override func rightMouseDragged(with event: NSEvent) { mouseDragged(with: event) }
  override func rightMouseUp(with event: NSEvent) { endStroke() }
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

enum Chord: String, CaseIterable {
  case controlShift = "⌃⇧"
  case optionShift = "⌥⇧"
  case controlOption = "⌃⌥"
  case commandShift = "⇧⌘"
  case controlCommand = "⌃⌘"
  case optionCommand = "⌥⌘"

  var flags: NSEvent.ModifierFlags {
    switch self {
    case .controlShift: return [.control, .shift]
    case .optionShift: return [.option, .shift]
    case .controlOption: return [.control, .option]
    case .commandShift: return [.command, .shift]
    case .controlCommand: return [.control, .command]
    case .optionCommand: return [.option, .command]
    }
  }
  func held(_ current: NSEvent.ModifierFlags) -> Bool { current.isSuperset(of: flags) }
  var carbon: UInt32 {
    var mask = 0
    if flags.contains(.control) { mask |= controlKey }
    if flags.contains(.shift) { mask |= shiftKey }
    if flags.contains(.option) { mask |= optionKey }
    if flags.contains(.command) { mask |= cmdKey }
    return UInt32(mask)
  }
  var name: String {
    rawValue.map { ["⌃": "Control", "⇧": "Shift", "⌥": "Option", "⌘": "Command"][$0]! }.joined(
      separator: " + ")
  }
}

struct Bindings {
  var pen: Chord = .controlShift
  var clear: Chord = .controlShift
  var letter = "X"
  var label: String { clear.rawValue + letter }
  static let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ").map(String.init)
  static let codes = [
    kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F,
    kVK_ANSI_G, kVK_ANSI_H, kVK_ANSI_I, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_M, kVK_ANSI_N,
    kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_Q, kVK_ANSI_R, kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U, kVK_ANSI_V,
    kVK_ANSI_W, kVK_ANSI_X, kVK_ANSI_Y, kVK_ANSI_Z,
  ]
  var code: Int { Self.codes[Self.letters.firstIndex(of: letter)!] }
  func reserved(_ key: String) -> Bool { clear == .controlOption && ["R", "Z"].contains(key) }

  init(_ defaults: UserDefaults? = nil) {
    guard let defaults else { return }
    pen = Chord(rawValue: defaults.string(forKey: "penHold") ?? "") ?? .controlShift
    clear = Chord(rawValue: defaults.string(forKey: "clearHold") ?? "") ?? .controlShift
    if let key = defaults.string(forKey: "clearKey"), Self.letters.contains(key), !reserved(key) {
      letter = key
    }
  }
  func save(_ defaults: UserDefaults) {
    defaults.set(pen.rawValue, forKey: "penHold")
    defaults.set(clear.rawValue, forKey: "clearHold")
    defaults.set(letter, forKey: "clearKey")
  }
}

// Register only specific key combinations. No keyboard event monitoring.
final class Shortcuts {
  static var perform: ((UInt32) -> Void)?
  private var keys: [EventHotKeyRef] = []
  private var clearKey: EventHotKeyRef?
  func enableClear(_ bindings: Bindings) -> Bool {
    disableClear()
    return RegisterEventHotKey(
      UInt32(bindings.code), bindings.clear.carbon,
      EventHotKeyID(signature: 0x4152_4344, id: 3), GetApplicationEventTarget(), 0, &clearKey)
      == noErr
  }
  func disableClear() {
    if let clearKey { UnregisterEventHotKey(clearKey) }
    clearKey = nil
  }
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
    for (i, key) in [(0, kVK_ANSI_R), (2, kVK_ANSI_Z)] {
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
