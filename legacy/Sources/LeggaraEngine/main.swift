import AppKit
import MetalKit
import ImageIO
import UniformTypeIdentifiers
import simd

/// A slider with a live value label.
final class LabeledSlider: NSObject {
    let row: NSStackView
    private let valueLabel = NSTextField(labelWithString: "")
    private let format: (Float) -> String
    private let onChange: (Float) -> Void

    init(initial: Float, range: ClosedRange<Double>, format: @escaping (Float) -> String,
         onChange: @escaping (Float) -> Void) {
        self.format = format
        self.onChange = onChange

        let slider = NSSlider(value: Double(initial), minValue: range.lowerBound, maxValue: range.upperBound,
                              target: nil, action: nil)
        slider.isContinuous = true
        slider.widthAnchor.constraint(equalToConstant: 200).isActive = true

        valueLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        valueLabel.widthAnchor.constraint(equalToConstant: 130).isActive = true

        row = NSStackView(views: [slider, valueLabel])
        row.orientation = .horizontal
        row.spacing = 8
        super.init()

        slider.target = self
        slider.action = #selector(sliderChanged(_:))
        valueLabel.stringValue = format(initial)
    }

    @objc private func sliderChanged(_ sender: NSSlider) {
        let value = Float(sender.doubleValue)
        valueLabel.stringValue = format(value)
        onChange(value)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    var renderer: Renderer!
    var weatherSlider: LabeledSlider!
    var timeSlider: LabeledSlider!
    var timeSliderControl: NSSlider?
    var moonSlider: LabeledSlider!
    var moonSliderControl: NSSlider?
    var clockTimer: Timer?
    let audio = WeatherAudio()

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let device = MTLCreateSystemDefaultDevice() else {
            fatalError("Metal is not supported on this machine")
        }

        let frame = NSRect(x: 0, y: 0, width: 1100, height: 700)
        let mtkView = EngineView(frame: frame, device: device)
        mtkView.colorPixelFormat = .bgra8Unorm
        mtkView.depthStencilPixelFormat = .invalid   // the renderer keeps its own (smaller) depth buffer

        guard let renderer = Renderer(device: device, colorPixelFormat: mtkView.colorPixelFormat,
                                      depthPixelFormat: .depth32Float) else {
            fatalError("Renderer init failed")
        }
        self.renderer = renderer
        mtkView.clearColor = renderer.skyClearColor
        mtkView.delegate = renderer
        mtkView.camera = renderer.camera

        // Thunder follows each strike after the time sound takes to reach the camera.
        renderer.weather.onStrike = { [weak self] position in
            guard let self else { return }
            self.audio.thunder(distance: simd_distance(position, self.renderer.camera.position))
        }
        audio.setRain(renderer.weather.rain)

        weatherSlider = LabeledSlider(initial: renderer.weather.intensity, range: 0...1,
                                      format: { String(format: "%.2f  %@", $0, Weather.describe($0)) }) { [weak self] value in
            guard let self else { return }
            self.renderer.weather.intensity = value
            self.audio.setRain(self.renderer.weather.rain)
        }

        timeSlider = LabeledSlider(initial: renderer.timeOfDay.hours, range: 0...24,
                                   format: { TimeOfDay.describe($0) }) { [weak self] value in
            self?.renderer.timeOfDay.hours = value
        }
        let animate = NSButton(checkboxWithTitle: "Animate", target: self, action: #selector(toggleAnimate(_:)))
        animate.font = .systemFont(ofSize: 11)
        let timeRow = NSStackView(views: [timeSlider.row, animate])
        timeRow.orientation = .horizontal
        timeRow.spacing = 8
        timeSliderControl = timeSlider.row.views.first as? NSSlider
        moonSlider = LabeledSlider(initial: renderer.timeOfDay.moonPhase, range: 0...1,
                                   format: { TimeOfDay.describePhase($0) }) { [weak self] value in
            self?.renderer.timeOfDay.moonPhase = value
        }
        moonSliderControl = moonSlider.row.views.first as? NSSlider
        let moonHeading = NSTextField(labelWithString: "Moon phase")
        moonHeading.font = .systemFont(ofSize: 11, weight: .semibold)
        moonHeading.textColor = .secondaryLabelColor

        // While animating, keep the sliders and their labels in step with the clock.
        clockTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self, self.renderer.timeOfDay.animate else { return }
            for (slider, value) in [(self.timeSliderControl, self.renderer.timeOfDay.hours),
                                    (self.moonSliderControl, self.renderer.timeOfDay.moonPhase)] {
                guard let slider else { continue }
                slider.doubleValue = Double(value)
                slider.sendAction(slider.action, to: slider.target)
            }
        }

        let timeHeading = NSTextField(labelWithString: "Time of day")
        timeHeading.font = .systemFont(ofSize: 11, weight: .semibold)
        timeHeading.textColor = .secondaryLabelColor

        let heading = NSTextField(labelWithString: "Weather")
        heading.font = .systemFont(ofSize: 11, weight: .semibold)
        heading.textColor = .secondaryLabelColor

        let hint = NSTextField(labelWithString: "Drag: orbit · Right/Shift-drag: pan\nScroll/pinch: zoom · Double-click: reset")
        hint.font = .systemFont(ofSize: 10)
        hint.textColor = .secondaryLabelColor

        let post = NSButton(checkboxWithTitle: "Bloom & grading", target: self, action: #selector(togglePost(_:)))
        post.font = .systemFont(ofSize: 11)
        post.state = .on

        let stack = NSStackView(views: [heading, weatherSlider.row, timeHeading, timeRow, moonHeading, moonSlider.row, post, hint])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)

        // Translucent panel floating over the top-left of the Metal view.
        let panel = NSVisualEffectView()
        panel.material = .hudWindow
        panel.blendingMode = .withinWindow
        panel.state = .active
        panel.wantsLayer = true
        panel.layer?.cornerRadius = 10
        panel.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(stack)
        mtkView.addSubview(panel)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            stack.topAnchor.constraint(equalTo: panel.topAnchor),
            stack.bottomAnchor.constraint(equalTo: panel.bottomAnchor),
            panel.leadingAnchor.constraint(equalTo: mtkView.leadingAnchor, constant: 12),
            panel.topAnchor.constraint(equalTo: mtkView.topAnchor, constant: 12),
        ])

        window = NSWindow(contentRect: frame,
                          styleMask: [.titled, .closable, .resizable, .miniaturizable],
                          backing: .buffered, defer: false)
        window.title = "Leggara Engine"
        window.contentView = mtkView
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func togglePost(_ sender: NSButton) {
        renderer.postEffects = sender.state == .on
    }

    @objc func toggleAnimate(_ sender: NSButton) {
        renderer.timeOfDay.animate = sender.state == .on
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

// `LeggaraEngine --snapshot out.png [WIDTHxHEIGHT] [--weather 0.5] [--time 18.5] [--moon 0.25] [--camera yaw,pitch,distance,targetY[,targetX,targetZ]]` renders offscreen and exits (no window).
// With lightning-level weather, a strike is forced so it shows up in the image.
setvbuf(stdout, nil, _IONBF, 0)   // print immediately, even when output goes to a pipe or file
let args = CommandLine.arguments
if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
    let sizeArg = (i + 2 < args.count && !args[i + 2].hasPrefix("--")) ? args[i + 2] : "1280x800"
    let size = sizeArg.split(separator: "x").compactMap { Int($0) }
    guard size.count == 2,
          let device = MTLCreateSystemDefaultDevice(),
          let renderer = Renderer(device: device, colorPixelFormat: .bgra8Unorm, depthPixelFormat: .depth32Float) else {
        fatalError("Snapshot setup failed")
    }
    if let t = args.firstIndex(of: "--time"), t + 1 < args.count, let value = Float(args[t + 1]) {
        renderer.timeOfDay.hours = value
    }
    if args.contains("--no-post") { renderer.postEffects = false }
    if let i = args.firstIndex(of: "--moon"), i + 1 < args.count, let value = Float(args[i + 1]) {
        renderer.timeOfDay.moonPhase = value
    }
    // --animate: a 10-second day, so the sun moves every frame (worst case for the shadow re-bake).
    if args.contains("--animate") {
        renderer.timeOfDay.animate = true
        renderer.timeOfDay.dayLengthSeconds = 10
    }
    if let w = args.firstIndex(of: "--weather"), w + 1 < args.count, let value = Float(args[w + 1]) {
        renderer.weather.intensity = value
    }
    // --camera yaw,pitch,distance,targetY[,targetX,targetZ]  (radians, radians, meters, meters...)
    if let c = args.firstIndex(of: "--camera"), c + 1 < args.count {
        let v = args[c + 1].split(separator: ",").compactMap { Float($0) }
        if v.count == 4 || v.count == 6 {
            renderer.camera.yaw = v[0]; renderer.camera.pitch = v[1]
            renderer.camera.distance = v[2]; renderer.camera.target.y = v[3]
        }
        if v.count == 6 { renderer.camera.target.x = v[4]; renderer.camera.target.z = v[5] }
    }
    renderer.adaptExposureInstantly = true
    if renderer.weather.lightningRate > 0 { renderer.weather.strike(now: CACurrentMediaTime()) }
    guard let image = renderer.snapshot(width: size[0], height: size[1]),
          let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: args[i + 1]) as CFURL,
                                                     UTType.png.identifier as CFString, 1, nil) else {
        fatalError("Snapshot failed")
    }
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
