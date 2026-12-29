import AppKit

/// Shows Fang. For each action he pops up at a corner of the control, with a ring around it, and he pops away after the last one. While Blood
/// Drive only talks, he sits still under its icon in the menu bar.
/// He can't take a click or a key, and he never comes to the front.
final class Pet: NSObject {
    private enum Place { case away, home, action }

    let panel: NSPanel
    private let body = Body()
    private var place = Place.away
    /// The middle of him on the screen.
    private(set) var position = CGPoint.zero
    private var talking = false
    private var asking = false
    /// The actions that he has not shown yet, oldest first.
    private var actions: [CGRect] = []
    private var next: DispatchWorkItem?
    private var watch: Timer?
    private var link: CADisplayLink?
    private var dart: (from: CGPoint, to: CGPoint, start: CFTimeInterval)?
    /// The icon of Blood Drive in the menu bar, which has his off switch.
    var home: () -> CGRect? = { nil }
    var isOn = true { didSet { if isOn { update() } else { actions = []; leave() } } }

    /// The Reduce Motion setting of the Mac.
    var still = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// Long enough to stay during a breath between two sentences.
    static let breath = 0.7
    /// He flies to an action that is this near, and pops up at one that is not.
    static let near: CGFloat = 260
    static let dartTime = 0.08

    override init() {
        panel = Panel(contentRect: body.bounds, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.contentView = body
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.setAccessibilityElement(false)
        panel.alphaValue = 0
    }

    func talk(_ on: Bool) {
        talking = on
        update()
    }

    /// Shows an action that happens now. `target` starts at the top left of the main screen.
    func act(_ target: CGRect) {
        guard isOn else { return }
        actions.append(target)
        actions.removeFirst(max(0, actions.count - Spot.most))
        guard place == .action else { return show() }
        // He was to stay a while at what looked like the last one. Each one still gets a moment.
        if waitsAtTheLast {
            waitsAtTheLast = false
            after(max(0, shown + Spot.stay(waiting: actions.count) - CACurrentMediaTime())) { [weak self] in self?.show() }
        }
    }

    private var waitsAtTheLast = false
    /// When he came to the action that he shows now.
    private var shown: CFTimeInterval = 0

    private func show() {
        next?.cancel()
        guard !actions.isEmpty else { return leave() }
        let target = Spot.flipped(actions.removeFirst(), mainHeight: NSScreen.screens.first?.frame.maxY ?? 0)
        let middle = CGPoint(x: target.midX, y: target.midY)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(middle) }) ?? NSScreen.screens.first(where: { $0.frame.intersects(target) }) {
            go(to: Spot.at(target.intersection(screen.frame), in: screen.visibleFrame, mouse: NSEvent.mouseLocation), for: target)
        }
        shown = CACurrentMediaTime()
        waitsAtTheLast = actions.isEmpty
        after(Spot.stay(waiting: actions.count)) { [weak self] in self?.show() }
    }

    private func go(to spot: CGPoint, for target: CGRect) {
        let flies = place == .action && distance(position, spot) < Self.near
        body.talk(talking, moving: !still())
        body.face(target.midX - spot.x)
        // Around the control, from the middle of his window.
        body.mark(target.offsetBy(dx: Body.room / 2 - spot.x, dy: Body.room / 2 - spot.y))
        if still() {
            move(to: spot)
            appear(as: .action, fade: 0)
        } else if flies {
            dart = (position, spot, CACurrentMediaTime())
            if link == nil {
                link = body.displayLink(target: self, selector: #selector(fly))
                link?.add(to: .main, forMode: .common)
            }
        } else {
            land()
            move(to: spot)
            appear(as: .action, fade: 0)
            body.flap()
            body.pop()
        }
    }

    @objc private func fly(_ link: CADisplayLink) {
        guard let d = dart else { return }
        let part = min(1, max(0, (link.targetTimestamp - d.start) / Self.dartTime))
        let share = part * (2 - part)
        move(to: CGPoint(x: d.from.x + (d.to.x - d.from.x) * share, y: d.from.y + (d.to.y - d.from.y) * share))
        body.trail(position)
        if part == 1 {
            land()
            body.ring()
        }
    }

    private func land() {
        dart = nil
        link?.invalidate()
        link = nil
        body.endTrail()
    }

    private func update() {
        if place == .action { return body.talk(talking, moving: !still()) }
        next?.cancel()
        if talking && isOn {
            body.talk(true, moving: !still())
            if place == .away { sit() }
        } else if place == .home {
            body.talk(false, moving: false)
            after(Self.breath) { [weak self] in self?.leave() }
        }
    }

    /// Under the icon, without any motion of his own.
    private func sit() {
        let main = NSScreen.screens.first?.frame ?? .zero
        let icon = home() ?? CGRect(x: main.maxX - 60, y: main.maxY - 24, width: 24, height: 24)
        body.face(0)
        move(to: CGPoint(x: icon.midX, y: icon.minY - Body.size / 2 - Spot.gap))
        appear(as: .home, fade: 0.3)
    }

    private func appear(as new: Place, fade: Double) {
        if place == .away {
            asking = Self.questionIsOpen()
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            watch = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in self?.look() }
        }
        place = new
        if !asking { alpha(1, fade) }
    }

    private func leave() {
        next?.cancel()
        guard place != .away else { return }
        land()
        let popped = place == .action && !still()
        if popped { body.popAway() } else { alpha(0, still() ? 0 : 0.2) }
        after(0.2) { [weak self] in self?.gone() }
    }

    private func gone() {
        place = .away
        watch?.invalidate()
        watch = nil
        panel.orderOut(nil)
        body.rest()
        // The voice can still talk about what he showed.
        update()
    }

    private func after(_ seconds: Double, _ work: @escaping () -> Void) {
        next?.cancel()
        let item = DispatchWorkItem(block: work)
        next = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    private func move(to middle: CGPoint) {
        position = middle
        panel.setFrameOrigin(CGPoint(x: middle.x - Body.room / 2, y: middle.y - Body.room / 2))
    }

    private func alpha(_ value: CGFloat, _ seconds: Double) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = seconds
            panel.animator().alphaValue = value
        }
    }

    /// Hides him while the safety question is open.
    private func look() {
        let open = Self.questionIsOpen()
        guard open != asking else { return }
        asking = open
        alpha(open ? 0 : 1, 0)
    }

    /// macOS shows Blood Drive's yes or no window through this program.
    static func questionIsOpen() -> Bool {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.contains { $0[kCGWindowOwnerName as String] as? String == "UserNotificationCenter" }
    }
}

private final class Panel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
