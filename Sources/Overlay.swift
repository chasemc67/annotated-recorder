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
  // Let AppKit lay out text outside draw(_:) instead of measuring strings during redraw.
  private let hint = NSTextField(
    labelWithString: "Drag to select  •  64 × 64 minimum  •  Esc to cancel")
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    guard window != nil, hint.superview == nil else { return }
    hint.textColor = .white
    hint.backgroundColor = .black.withAlphaComponent(0.8)
    hint.drawsBackground = true
    hint.alignment = .center
    hint.translatesAutoresizingMaskIntoConstraints = false
    addSubview(hint)
    NSLayoutConstraint.activate([
      hint.centerXAnchor.constraint(equalTo: centerXAnchor),
      hint.topAnchor.constraint(equalTo: topAnchor, constant: 64),
      hint.widthAnchor.constraint(equalToConstant: 360),
    ])
  }
  override func hitTest(_ point: NSPoint) -> NSView? { self }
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
    hint.stringValue = "\(Int(box.width)) × \(Int(box.height)) pt"
    needsDisplay = true
  }
  override func mouseUp(with event: NSEvent) {
    mouseDragged(with: event)
    guard box.width >= 64, box.height >= 64, let window, let screen = window.screen else {
      anchor = nil
      box = .zero
      hint.stringValue = "Drag at least 64 × 64 points  •  Esc to cancel"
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
  func releasePen(holding: Bool) {
    endStroke()
    if !holding { clear() }
  }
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

enum Chord: String, CaseIterable, Codable {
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

struct PenShortcut: Codable, Equatable {
  var modifiers: Chord = .controlShift
  var letter: String
  var label: String { modifiers.rawValue + letter }
  var valid: Bool {
    Self.letters.contains(letter) && !(modifiers == .controlOption && letter == "R")
  }
  static let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ").map(String.init)
  static let codes = [
    kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F,
    kVK_ANSI_G, kVK_ANSI_H, kVK_ANSI_I, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_M, kVK_ANSI_N,
    kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_Q, kVK_ANSI_R, kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U, kVK_ANSI_V,
    kVK_ANSI_W, kVK_ANSI_X, kVK_ANSI_Y, kVK_ANSI_Z,
  ]
  var code: Int { Self.codes[Self.letters.firstIndex(of: letter)!] }
}

struct Bindings {
  var pen: Chord = .controlShift
  var undo = PenShortcut(letter: "X")
  var hold = PenShortcut(letter: "C")

  init(_ defaults: UserDefaults? = nil) {
    guard let defaults else { return }
    pen = Chord(rawValue: defaults.string(forKey: "penHold") ?? "") ?? .controlShift
    if let data = defaults.data(forKey: "penActions"),
      let pair = try? JSONDecoder().decode([PenShortcut].self, from: data),
      pair.count == 2, pair[0].valid, pair[1].valid, pair[0] != pair[1]
    {
      undo = pair[0]
      hold = pair[1]
    }
  }
  func save(_ defaults: UserDefaults) {
    defaults.set(pen.rawValue, forKey: "penHold")
    defaults.set(try? JSONEncoder().encode([undo, hold]), forKey: "penActions")
  }
}

// Register only the specific shortcuts needed during capture.
final class Shortcuts {
  static var perform: ((UInt32) -> Void)?
  private static var pressed = Set<UInt32>()
  private var record: EventHotKeyRef?
  private var actions: [EventHotKeyRef] = []

  func enableActions(_ bindings: Bindings) -> String {
    disableActions()
    var busy = [String]()
    for (id, name, key) in [(2, "Undo", bindings.undo), (3, "Hold", bindings.hold)] {
      var ref: EventHotKeyRef?
      if RegisterEventHotKey(
        UInt32(key.code), key.modifiers.carbon,
        EventHotKeyID(signature: 0x4152_4344, id: UInt32(id)), GetApplicationEventTarget(), 0, &ref)
        == noErr, let ref
      {
        actions.append(ref)
      } else {
        busy.append(name)
      }
    }
    return busy.joined(separator: ", ")
  }
  func disableActions() {
    for key in actions { UnregisterEventHotKey(key) }
    actions.removeAll()
    Self.pressed.subtract([2, 3])
  }

  func install(_ action: @escaping (UInt32) -> Void) -> Bool {
    Self.perform = action
    var specs = [kEventHotKeyPressed, kEventHotKeyReleased].map {
      EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
    }
    let status = InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, _ in
        var id = EventHotKeyID()
        guard
          GetEventParameter(
            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
            nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr, id.signature == 0x4152_4344
        else { return OSStatus(eventNotHandledErr) }
        if GetEventKind(event) == UInt32(kEventHotKeyReleased) {
          Shortcuts.pressed.remove(id.id)
        } else if Shortcuts.pressed.insert(id.id).inserted {
          Shortcuts.perform?(id.id)
        }
        return noErr
      }, 2, &specs, nil, nil)
    return status == noErr
      && RegisterEventHotKey(
        UInt32(kVK_ANSI_R), Chord.controlOption.carbon,
        EventHotKeyID(signature: 0x4152_4344, id: 0), GetApplicationEventTarget(), 0, &record)
        == noErr
  }
}
