import AppKit
import Foundation

/// A number on the screen for something that can be clicked. `place` is as Accessibility gives it: from the top left of the first screen.
struct Mark: Equatable {
    let number: Int
    let name: String
    let place: CGRect
}

/// The numbers that are on the screen now. They outlive a talk, because with a long press each sentence is a talk of its own.
final class Marks {
    static let shared = Marks()
    /// After this many seconds the window has often changed.
    static let time = 30.0
    private let lock = NSLock()
    private var items: [[String: Any]] = [], app: Int?, until = 0.0, count = 0
    /// Gets what to draw, and nothing when the numbers go. It runs on any thread.
    var changed: ([Mark]) -> Void = { _ in }

    /// As the event "marks" of the client has them. An empty list hides the numbers.
    func set(_ items: [[String: Any]], of app: Int?, at time: Double = now()) {
        let count = lock.withLock { () -> Int in
            (self.items, self.app, until) = (items, app, time + Self.time)
            self.count += 1
            return self.count
        }
        changed(items.compactMap(Self.mark))
        if !items.isEmpty { DispatchQueue.global().asyncAfter(deadline: .now() + Self.time) { [weak self] in self?.hide(ifStill: count) } }
    }

    /// The numbers as the client gave them, to give them back with the next request.
    func current(at time: Double = now()) -> [[String: Any]] { lock.withLock { time < until ? items : [] } }

    /// Goes up with each change.
    var version: Int { lock.withLock { count } }

    /// Does nothing if there are newer ones.
    func hide(ifStill version: Int) { if self.version == version { hide() } }
    func hide() { if lock.withLock({ !items.isEmpty }) { set([], of: nil) } }

    /// Another app came to the front, so the numbers are over the wrong window.
    func cameForward(_ app: Int) { if lock.withLock({ self.app != nil && self.app != app }) { hide() } }

    static func mark(_ item: [String: Any]) -> Mark? {
        guard let number = item["number"] as? Int, let p = item["place"] as? [String: Any],
              let x = p["x"] as? Double, let y = p["y"] as? Double, let width = p["width"] as? Double, let height = p["height"] as? Double else { return nil }
        return Mark(number: number, name: item["name"] as? String ?? "", place: CGRect(x: x, y: y, width: width, height: height))
    }
}

/// Where each number goes: at the top left of its target, inside the screen, and never over another number.
func tagPlaces(_ marks: [Mark], in screen: CGRect, size: (Int) -> CGSize) -> [(number: Int, place: CGRect)] {
    var placed: [(number: Int, place: CGRect)] = []
    for mark in marks {
        guard screen.intersects(mark.place) else { continue }
        var tag = CGRect(origin: CGPoint(x: mark.place.minX - 3, y: mark.place.minY - 3), size: size(mark.number))
        tag.origin.x = min(max(tag.minX, screen.minX), screen.maxX - tag.width)
        tag.origin.y = min(max(tag.minY, screen.minY), screen.maxY - tag.height)
        // To the right of the one that is there already. A few tries are enough for real windows.
        for _ in 0..<12 {
            guard let other = placed.first(where: { $0.place.intersects(tag) }), other.place.maxX + 1 + tag.width <= screen.maxX else { break }
            tag.origin.x = other.place.maxX + 1
        }
        placed.append((mark.number, tag))
    }
    return placed
}

/// Draws the numbers over all apps. Clicks go through it, and it never takes the keyboard.
@MainActor
final class NumbersOverlay {
    private var panels: [NSPanel] = []
    private var follower: NSObjectProtocol?

    init() {
        follower = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            Marks.shared.cameForward(Int(app.processIdentifier))
        }
    }

    func show(_ marks: [Mark]) {
        panels.forEach { $0.orderOut(nil) }
        panels = []
        // Accessibility counts from the top of the first screen, and AppKit from its bottom.
        guard !marks.isEmpty, let top = NSScreen.screens.first?.frame.maxY else { return }
        for screen in NSScreen.screens {
            let frame = screen.frame, area = CGRect(x: frame.minX, y: top - frame.maxY, width: frame.width, height: frame.height)
            let tags = tagPlaces(marks, in: area) { NumbersView.size($0) }
            guard !tags.isEmpty else { continue }
            let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            // Over every app, but under the question of Blood Drive.
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel.contentView = NumbersView(tags.map { ($0.number, $0.place.offsetBy(dx: -area.minX, dy: -area.minY)) })
            panel.setFrame(frame, display: true)
            panel.orderFrontRegardless()
            panels.append(panel)
        }
    }
}

private final class NumbersView: NSView {
    private let tags: [(number: Int, place: CGRect)]
    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold)

    static func size(_ number: Int) -> CGSize {
        let text = ("\(number)" as NSString).size(withAttributes: [.font: font])
        return CGSize(width: ceil(text.width) + 8, height: ceil(text.height) + 2)
    }

    init(_ tags: [(number: Int, place: CGRect)]) { self.tags = tags; super.init(frame: .zero) }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }

    override func draw(_ dirty: NSRect) {
        for tag in tags {
            let shape = NSBezierPath(roundedRect: tag.place.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
            NSColor(srgbRed: 0.68, green: 0.05, blue: 0.1, alpha: 0.95).setFill()
            shape.fill()
            NSColor.white.setStroke()
            shape.stroke()
            ("\(tag.number)" as NSString).draw(at: CGPoint(x: tag.place.minX + 4, y: tag.place.minY + 1), withAttributes: [.font: Self.font, .foregroundColor: NSColor.white])
        }
    }
}
