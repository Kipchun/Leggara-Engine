import MetalKit

/// MTKView that turns mouse and trackpad input into camera movement.
///  - Left drag: orbit
///  - Right drag, or Shift + left drag: pan
///  - Scroll or pinch: zoom
///  - Double-click: reset camera
final class EngineView: MTKView {
    var camera: OrbitCamera?

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { camera?.reset() }
    }

    override func mouseDragged(with event: NSEvent) {
        let dx = Float(event.deltaX), dy = Float(event.deltaY)
        if event.modifierFlags.contains(.shift) {
            camera?.pan(dx: dx, dy: dy)
        } else {
            camera?.orbit(dx: dx, dy: dy)
        }
    }

    override func rightMouseDragged(with event: NSEvent) {
        camera?.pan(dx: Float(event.deltaX), dy: Float(event.deltaY))
    }

    override func scrollWheel(with event: NSEvent) {
        // Trackpads report precise pixel deltas; mouse wheels report coarse lines.
        let dy = Float(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 0.01 : 0.1)
        camera?.zoom(by: exp(-dy))
    }

    override func magnify(with event: NSEvent) {
        camera?.zoom(by: 1 / (1 + Float(event.magnification)))
    }
}
