import AVFoundation
import SwiftUI

enum Phase { case idle, picking, starting, testing, recording, saving }

final class Recorder: NSObject, ObservableObject, NSApplicationDelegate, NSWindowDelegate {
  @Published var phase = Phase.idle
  @Published var region: Region?
  @Published var devices: [AVCaptureDevice] = []
  @Published var deviceID = UserDefaults.standard.string(forKey: "device") ?? "" {
    didSet { UserDefaults.standard.set(deviceID, forKey: "device") }
  }
  @Published var mic = true
  @Published var micGain = 1.0 { didSet { updateGain() } }
  @Published var micPeak: Float = 0
  @Published var drawing = false
  @Published var bindings = Bindings(.standard) {
    didSet { bindings.save(.standard) }
  }
  @Published var holding = false
  @Published var busyActions = ""
  private var penTimer: Timer?
  @Published var colorIndex = 0
  @Published var thickness = 5.0
  @Published var message = "Select an area to get started."
  @Published var conflicts = ""
  @Published var started = Date()
  let colors: [NSColor] = [.systemYellow, .systemRed, .systemCyan, .white]
  @Published var folder = SaveLocation.read(.standard) {
    didSet { SaveLocation.save(folder, in: .standard) }
  }

  func chooseFolder() {
    guard phase == .idle else { return }
    phase = .picking
    let picker = NSOpenPanel()
    picker.title = "Save recordings to"
    picker.prompt = "Choose Folder"
    picker.canChooseFiles = false
    picker.canChooseDirectories = true
    picker.allowsMultipleSelection = false
    picker.canCreateDirectories = true
    picker.directoryURL = folder
    picker.beginSheetModal(for: panel) { [weak self] result in
      guard let self else { return }
      if result == .OK, let target = picker.url {
        self.folder = target
        self.message = "Saving to " + target.path
      }
      self.phase = .idle
    }
  }
  var panel: NSPanel!
  var pickers = [Glass]()
  var overlay: Glass?
  let ink = Ink()
  let shortcuts = Shortcuts()
  var capture: Capture?
  var destination: URL?
  var quitAfterSave = false
  var failure: String?

  func applicationDidFinishLaunching(_ notification: Notification) {
    refresh()
    panel = NSPanel(
      contentRect: CGRect(x: 0, y: 0, width: 364, height: 480),
      styleMask: [.titled, .closable, .miniaturizable, .nonactivatingPanel], backing: .buffered,
      defer: false)
    panel.title = "Annotated Recorder"
    panel.level = .statusBar
    panel.isFloatingPanel = true
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.delegate = self
    panel.contentView = NSHostingView(rootView: Controls(app: self))
    panel.center()
    panel.setFrameAutosaveName("RecorderControls")
    panel.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    let registered = shortcuts.install { [weak self] id in
      guard let self else { return }
      switch id {
      case 0: self.recordButton()
      case 2 where self.phase == .recording: self.ink.undo()
      case 3 where self.phase == .recording: self.toggleHold()
      default: break
      }
    }
    if !registered { conflicts = "Record shortcut unavailable." }
    let menu = NSMenu()
    let item = menu.addItem(withTitle: "Recorder", action: nil, keyEquivalent: "")
    item.submenu = NSMenu()
    item.submenu?.addItem(
      withTitle: "Quit Annotated Recorder", action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q")
    NSApp.mainMenu = menu
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    if phase != .picking { panel.makeKeyAndOrderFront(nil) }
    return true
  }
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    NSApp.terminate(nil)
    return false
  }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    switch phase {
    case .starting:
      message = "Wait for startup before quitting."
      return .terminateCancel
    case .testing, .recording, .saving:
      quitAfterSave = true
      stop()
      return .terminateLater
    default: return .terminateNow
    }
  }

  func refresh() {
    devices =
      AVCaptureDevice.DiscoverySession(
        deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified
      ).devices
    if !devices.contains(where: { $0.uniqueID == deviceID }) { deviceID = "" }
  }
  func updateGain() { capture?.setGain(micGain) }
  func pick() {
    guard phase == .idle else { return }
    phase = .picking
    panel.orderOut(nil)
    for screen in NSScreen.screens {
      let view = PickerView()
      view.selected = { [weak self] selection in
        guard let self else { return }
        self.pickers.forEach { $0.orderOut(nil) }
        self.pickers.removeAll()
        if let selection {
          self.region = selection
          self.message = "Ready to record."
          self.moveAside(selection)
        }
        self.phase = .idle
        self.panel.makeKeyAndOrderFront(nil)
      }
      let glass = Glass(frame: screen.frame, view: view, picking: true)
      pickers.append(glass)
      glass.makeKeyAndOrderFront(nil)
      glass.makeFirstResponder(view)
    }
  }

  func moveAside(_ area: Region) {
    guard panel.frame.intersects(area.rect) else { return }
    for screen in NSScreen.screens {
      let frame = screen.visibleFrame.insetBy(dx: 8, dy: 8)
      for x in [frame.maxX - panel.frame.width, frame.minX] {
        for y in [frame.maxY - panel.frame.height, frame.minY] {
          let box = CGRect(origin: CGPoint(x: x, y: y), size: panel.frame.size)
          if frame.contains(box) && !box.intersects(area.rect) {
            panel.setFrameOrigin(box.origin)
            return
          }
        }
      }
    }
  }

  func recordButton() {
    if phase == .recording || phase == .testing {
      stop()
    } else if phase == .idle && region != nil {
      start(test: false)
    } else if phase == .idle {
      pick()
    }
  }

  func start(test: Bool) {
    guard phase == .idle else { return }
    let device =
      deviceID.isEmpty
      ? AVCaptureDevice.default(for: .audio) : devices.first { $0.uniqueID == deviceID }
    guard !mic || device?.isConnected == true else {
      message = "No mic available. Refresh inputs or switch mic off."
      return
    }
    if !test {
      guard let region, let screen = NSScreen.screens.first(where: { $0.number == region.display }),
        screen.frame == region.screen
      else {
        message = "Select the area again."
        return
      }
      ink.clear()
      let window = Glass(frame: region.rect, view: ink, picking: false)
      window.ignoresMouseEvents = true
      window.orderFrontRegardless()
      overlay = window
    }
    let name = DateFormatter()
    name.dateFormat = "yyyy-MM-dd HH.mm.ss"
    let url = folder.appendingPathComponent(
      "Replay \(name.string(from:Date())) \(UUID().uuidString.prefix(5)).mov")
    destination = test ? nil : url
    let engine = Capture()
    capture = engine
    updateGain()
    failure = nil
    engine.level = { [weak self, weak engine] m in
      guard let self, let engine, self.capture === engine else { return }
      self.micPeak = m
    }
    engine.issue = { [weak self, weak engine] issue in
      guard let self, let engine, self.capture === engine else { return }
      self.failure = issue
      self.stop()
    }
    phase = .starting
    message = "Starting… Check for macOS permission prompts."
    Task { @MainActor in
      do {
        if !test {
          guard FileManager.default.isWritableFile(atPath: folder.path),
            (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
          else {
            throw Problem("Cannot write to \(folder.path). Choose another folder or check access.")
          }
        }
        try await engine.start(
          device: mic ? device : nil, region: test ? nil : region,
          panel: panel.windowNumber, url: url)
        phase = test ? .testing : .recording
        started = Date()
        message =
          test
          ? "Speak to check the meter. No file is being saved."
          : "Hold \(bindings.pen.name) to draw. Release to play."
        if !test { startPen() }
        if failure != nil { stop() }
      } catch {
        _ = try? await engine.stop(discard: true)
        reset()
        message = error.localizedDescription
      }
    }
  }

  private func startPen() {
    holding = false
    busyActions = shortcuts.enableActions(bindings)
    // Read aggregate modifier state even when the game is frontmost. Polling
    // also recovers from missed key-up events when switching apps.
    let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in
      self?.updatePen()
    }
    penTimer = timer
    RunLoop.main.add(timer, forMode: .common)
    updatePen()
  }

  func toggleHold() {
    guard phase == .recording else { return }
    updatePen()
    holding.toggle()
    if !holding && !drawing { ink.clear() }
  }

  private func updatePen() {
    let held = phase == .recording && bindings.pen.held(NSEvent.modifierFlags)
    guard drawing != held else { return }
    drawing = held
    if !held { ink.releasePen(holding: holding || phase == .saving) }
    overlay?.ignoresMouseEvents = !drawing
    ink.needsDisplay = true
    if let overlay { overlay.invalidateCursorRects(for: ink) }
  }

  func stop() {
    guard phase == .testing || phase == .recording, let capture else { return }
    phase = .saving
    penTimer?.invalidate()
    penTimer = nil
    updatePen()
    shortcuts.disableActions()
    busyActions = ""
    holding = false
    message = "Finishing…"
    overlay?.ignoresMouseEvents = true
    Task { @MainActor in
      do {
        let warning = try await capture.stop()
        message =
          destination.map { "Saved \($0.lastPathComponent)  \(warning)" } ?? "Mic check finished."
        if let failure { message = "Interrupted. " + failure + " " + message }
      } catch { message = "Save failed. " + error.localizedDescription }
      reset()
      if quitAfterSave { NSApp.reply(toApplicationShouldTerminate: true) }
    }
  }
  func reset() {
    overlay?.orderOut(nil)
    overlay = nil
    ink.removeFromSuperview()
    ink.clear()
    drawing = false
    capture = nil
    micPeak = 0
    phase = .idle
  }
}

struct Gain: View {
  @Binding var value: Double
  let peak: Float
  var body: some View {
    HStack(spacing: 10) {
      Slider(value: $value, in: 0...2).controlSize(.small).frame(width: 118)
      Text("\(Int((value*100).rounded()))%").monospacedDigit().frame(
        width: 44, alignment: .trailing)
      GeometryReader { geo in
        let fraction = CGFloat(max(0, min(1, 1 + log10(max(peak, 0.0001)) / 2.4)))
        Capsule().fill(.secondary.opacity(0.2)).overlay(alignment: .leading) {
          Capsule().fill(peak >= 1 ? Color.red : peak > 0.75 ? .orange : .mint)
            .frame(width: geo.size.width * fraction)
        }
      }.frame(height: 7)
    }
  }
}

struct ActionMenu: View {
  let name: String
  @Binding var key: PenShortcut
  let other: PenShortcut

  var body: some View {
    Menu("\(name)   \(key.label)") {
      Picker("Modifiers", selection: $key.modifiers) {
        ForEach(Chord.allCases, id: \.self) { chord in
          let proposed = PenShortcut(modifiers: chord, letter: key.letter)
          Text(chord.name).tag(chord).disabled(!proposed.valid || proposed == other)
        }
      }.pickerStyle(.inline)
      Divider()
      Picker("Letter", selection: $key.letter) {
        ForEach(PenShortcut.letters, id: \.self) { letter in
          let proposed = PenShortcut(modifiers: key.modifiers, letter: letter)
          Text(letter).tag(letter).disabled(!proposed.valid || proposed == other)
        }
      }
    }
  }
}

struct Controls: View {
  @ObservedObject var app: Recorder
  var idle: Bool { app.phase == .idle }
  var live: Bool { app.phase == .recording }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Label(
          app.region.map { "\($0.pixels.0) × \($0.pixels.1) px" } ?? "No area selected",
          systemImage: "viewfinder"
        )
        .font(.headline)
        Spacer()
        Button("Select area…") { app.pick() }.disabled(!idle)
      }
      Button(action: app.recordButton) {
        HStack {
          Image(systemName: live ? "stop.fill" : "record.circle")
          Text(live ? "Stop recording" : "Start recording")
          if live { Text(app.started, style: .timer).monospacedDigit().frame(width: 66) }
          Spacer()
          Text("⌃⌥R")
        }.font(.headline).padding(7).frame(maxWidth: .infinity)
      }.buttonStyle(.borderedProminent).tint(.red).disabled(!live && (!idle || app.region == nil))
      Divider()
      HStack {
        Toggle("Microphone", isOn: $app.mic).disabled(!idle)
        Spacer()
        Button(app.phase == .testing ? "End check" : "Check mic") {
          if idle { app.start(test: true) } else { app.stop() }
        }.disabled(!app.mic || (!idle && app.phase != .testing))
      }
      HStack {
        Picker("Input", selection: $app.deviceID) {
          Text("System default").tag("")
          ForEach(app.devices, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) }
        }.labelsHidden()
        Button(action: app.refresh) { Image(systemName: "arrow.clockwise") }.help(
          "Refresh microphones")
      }.disabled(!idle || !app.mic)
      Gain(value: $app.micGain, peak: app.micPeak).disabled(!app.mic)
      Divider()
      HStack {
        Label(
          app.drawing ? "Pen on" : "Draw \(app.bindings.pen.rawValue)",
          systemImage: app.drawing ? "pencil.tip" : "gamecontroller"
        )
        .foregroundStyle(app.drawing ? Color.orange : Color.primary)
        .help("Hold \(app.bindings.pen.name) to draw. Release for game controls.")
        Spacer()
        Button("Undo \(app.bindings.undo.label)") { app.ink.undo() }
        Toggle(
          "Hold \(app.bindings.hold.label)",
          isOn: Binding(
            get: { app.holding },
            set: { value in
              if value != app.holding { app.toggleHold() }
            })
        ).toggleStyle(.button).tint(.orange)
          .help("Keep marks visible after releasing the drawing keys.")
      }.disabled(!live)
      HStack {
        ForEach(app.colors.indices, id: \.self) { i in
          Button {
            app.colorIndex = i
            app.ink.color = app.colors[i]
          } label: {
            Circle().fill(Color(nsColor: app.colors[i])).frame(width: 20, height: 20)
              .overlay(Circle().stroke(.primary, lineWidth: app.colorIndex == i ? 2 : 0.3))
          }.buttonStyle(.plain)
        }
        Spacer()
        Slider(value: $app.thickness, in: 2...16, step: 1).frame(width: 115)
          .onChange(of: app.thickness) { _, size in app.ink.width = size }
        Text("\(Int(app.thickness)) pt").frame(width: 36)
      }
      Divider()
      HStack {
        Menu("Shortcuts") {
          Menu("Hold to draw   \(app.bindings.pen.rawValue)") {
            Picker("Hold to draw", selection: $app.bindings.pen) {
              ForEach(Chord.allCases, id: \.self) { Text($0.name).tag($0) }
            }.pickerStyle(.inline)
          }
          ActionMenu(name: "Undo", key: $app.bindings.undo, other: app.bindings.hold)
          ActionMenu(name: "Hold", key: $app.bindings.hold, other: app.bindings.undo)
          Divider()
          Button("Restore defaults") { app.bindings = Bindings() }
        }.fixedSize().disabled(!idle)
        Spacer()
        if !app.busyActions.isEmpty {
          Text("Busy: " + app.busyActions).foregroundStyle(.orange)
        } else {
          Text(app.holding ? "Hold on • Marks stay visible" : "Release to clear")
            .foregroundStyle(app.holding ? Color.orange : Color.secondary)
        }
      }
      ScrollView {
        Text(app.message).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        if !app.conflicts.isEmpty { Text(app.conflicts).foregroundStyle(.orange) }
      }.font(.callout).frame(maxHeight: .infinity)
      HStack {
        Text("Save to").foregroundStyle(.secondary)
        Button {
          if !NSWorkspace.shared.open(app.folder) {
            app.message = "Folder unavailable. Choose another folder."
          }
        } label: {
          Label(app.folder.lastPathComponent, systemImage: "folder").lineLimit(1).truncationMode(
            .middle)
        }.help("Open " + app.folder.path)
        Spacer()
        Button("Change…") { app.chooseFolder() }.disabled(!idle).fixedSize()
      }
    }.padding(18).frame(width: 364, height: 480)
  }
}

let application = NSApplication.shared
let recorder = Recorder()
application.setActivationPolicy(.regular)
application.delegate = recorder
application.run()
