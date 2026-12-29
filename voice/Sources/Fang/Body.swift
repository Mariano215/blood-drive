import AppKit

/// Fang, drawn at about the size of a mouse cursor. macOS runs the wings, the mouth and the effects by itself.
final class Body: NSView {
    static let size: CGFloat = 38
    /// The window is larger than Fang, for the splash and the trail.
    static let room: CGFloat = 400
    private static let blood = CGColor(srgbRed: 0xE0 / 255, green: 0x14 / 255, blue: 0x2F / 255, alpha: 1)
    private let tilt = CALayer()
    private let head = CALayer()
    private var wings: [CALayer] = []
    private var drops: [CALayer] = []
    private var splash: [CALayer] = []
    private let circle = CAShapeLayer()
    /// Where he was in the last frames, newest first.
    private var past: [CGPoint] = []

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: Self.room, height: Self.room))
        wantsLayer = true
        for i in 0..<5 {
            let share = 1 - CGFloat(i) / 5
            drops.append(dot(2 + 5 * share, 0.6 * share))
        }
        // They show only while they move.
        splash = (0..<8).map { _ in dot(6, 0) }
        mark(bounds)
        circle.fillColor = nil
        circle.strokeColor = Self.blood
        circle.lineWidth = 3
        circle.opacity = 0
        layer!.addSublayer(circle)
        endTrail()
        let bounds = CGRect(x: 0, y: 0, width: Self.size, height: Self.size)
        tilt.frame = bounds.offsetBy(dx: (Self.room - Self.size) / 2, dy: (Self.room - Self.size) / 2)
        layer!.addSublayer(tilt)
        for mirrored in [false, true] {
            let side = CALayer(), wing = CALayer()
            side.frame = bounds
            wing.contents = Self.art("wing")
            wing.bounds = bounds
            // The shoulder, from make.py.
            wing.anchorPoint = CGPoint(x: 250.0 / 1024, y: 1 - 600.0 / 1024)
            wing.position = CGPoint(x: wing.anchorPoint.x * Self.size, y: wing.anchorPoint.y * Self.size)
            side.addSublayer(wing)
            if mirrored { side.transform = CATransform3DMakeScale(-1, 1, 1) }
            tilt.addSublayer(side)
            wings.append(wing)
        }
        head.frame = bounds
        head.contents = Self.art("idle")
        tilt.addSublayer(head)
    }

    private func dot(_ width: CGFloat, _ opacity: CGFloat) -> CALayer {
        let dot = CALayer()
        dot.bounds = CGRect(x: 0, y: 0, width: width, height: width)
        dot.cornerRadius = width / 2
        dot.backgroundColor = Self.blood
        dot.opacity = Float(opacity)
        layer!.addSublayer(dot)
        return dot
    }

    required init?(coder: NSCoder) { nil }

    /// In the packaged app, the art is in Contents/Resources/Art. Bundle.module finds it only on the Mac that
    /// built this program, and stops the program elsewhere, so it is asked last and never in an app.
    static func file(_ name: String, in main: Bundle) -> URL? {
        let bundle = main.bundleURL.pathExtension == "app" ? main : Bundle.module
        return bundle.url(forResource: name, withExtension: "svg", subdirectory: "Art")
    }

    static func art(_ name: String) -> CGImage? {
        guard let url = file(name, in: Bundle.main), let image = NSImage(contentsOf: url) else { return nil }
        // Twice the size, for sharp screens.
        var box = CGRect(x: 0, y: 0, width: size * 2, height: size * 2)
        return image.cgImage(forProposedRect: &box, context: nil, hints: nil)
    }

    func flap() {
        let flap = CABasicAnimation(keyPath: "transform.rotation.z")
        flap.fromValue = 0.45
        flap.toValue = -0.55
        flap.duration = 0.11
        flap.autoreverses = true
        flap.repeatCount = .infinity
        wings.forEach { $0.add(flap, forKey: "flap") }
    }

    /// Opens and closes the mouth. Without `moving` it only stays open.
    func talk(_ on: Bool, moving: Bool) {
        head.removeAnimation(forKey: "talk")
        without { head.contents = Self.art(on ? "talking" : "idle") }
        guard on, moving, let open = Self.art("talking"), let shut = Self.art("idle") else { return }
        let talk = CAKeyframeAnimation(keyPath: "contents")
        talk.values = [open, shut, open, shut, shut]
        talk.keyTimes = [0, 0.2, 0.45, 0.6, 0.85, 1]
        talk.calculationMode = .discrete
        talk.duration = 0.62
        talk.repeatCount = .infinity
        head.add(talk, forKey: "talk")
    }

    /// Leans toward a target on the left (below 0) or the right.
    func face(_ side: CGFloat) {
        without { tilt.transform = CATransform3DMakeRotation(-max(-1, min(1, side / 20)) * 0.3, 0, 0, 1) }
    }

    /// Comes out of nothing, with a ring and a splash of drops that last a third of a second.
    func pop() {
        grow([0, 1.45, 0.9, 1], 0.24)
        ring()
        for (i, drop) in splash.enumerated() {
            let angle = CGFloat(i) / CGFloat(splash.count) * 2 * .pi + 0.4, middle = CGPoint(x: Self.room / 2, y: Self.room / 2)
            run(drop, "position", [NSValue(point: middle), NSValue(point: CGPoint(x: middle.x + 46 * cos(angle), y: middle.y + 46 * sin(angle)))], 0.34)
            run(drop, "opacity", [1, 0.9, 0], 0.34)
        }
    }

    /// Where the next ring goes: around the control, or around him if that is too large for his window.
    func mark(_ target: CGRect) {
        var place = target.insetBy(dx: -3, dy: -3)
        if !bounds.contains(place.insetBy(dx: -place.width / 8, dy: -place.height / 8)) {
            place = CGRect(x: Self.room / 2 - 24, y: Self.room / 2 - 24, width: 48, height: 48)
        }
        // The last ring would move along with him.
        circle.removeAllAnimations()
        without {
            circle.frame = place
            let round = min(place.width, place.height) / 2
            circle.path = CGPath(roundedRect: circle.bounds, cornerWidth: min(round, 24), cornerHeight: min(round, 24), transform: nil)
        }
    }

    /// Marks the control as he arrives.
    func ring() {
        run(circle, "transform.scale", [0.9, 1, 1.2], 0.45)
        run(circle, "opacity", [1, 1, 0], 0.45)
    }

    func popAway() {
        tilt.opacity = 0
        grow([1, 1.25, 0], 0.16)
        run(tilt, "opacity", [1, 1], 0.16)
    }

    private func grow(_ sizes: [Double], _ seconds: Double) { run(tilt, "transform.scale", sizes, seconds) }

    private func run(_ layer: CALayer, _ key: String, _ values: [Any], _ seconds: Double) {
        let change = CAKeyframeAnimation(keyPath: key)
        change.values = values
        change.duration = seconds
        change.timingFunctions = values.dropFirst().map { _ in CAMediaTimingFunction(name: .easeOut) }
        layer.add(change, forKey: key)
    }

    /// Puts the trail where he was. `position` is on the screen, with him in the middle of the window.
    func trail(_ position: CGPoint) {
        past.insert(position, at: 0)
        without {
            for (i, drop) in drops.enumerated() {
                drop.isHidden = i + 1 >= past.count
                if !drop.isHidden { drop.position = CGPoint(x: Self.room / 2 + past[i + 1].x - position.x, y: Self.room / 2 + past[i + 1].y - position.y) }
            }
        }
    }

    func endTrail() {
        past = []
        without { drops.forEach { $0.isHidden = true } }
    }

    func rest() {
        endTrail()
        without { tilt.opacity = 1 }
        wings.forEach { $0.removeAllAnimations() }
        talk(false, moving: false)
        face(0)
    }

    private func without(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}
