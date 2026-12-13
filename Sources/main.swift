// April: a ragdoll cat who lives on top of the macOS Dock.
// She walks, runs, sits, grooms, watches your screen, naps, stretches,
// chases your cursor, purrs when you hover over her and meows when clicked.

import Cocoa
import ApplicationServices
import ServiceManagement

// MARK: - Sprites

struct Frame {
    let image: CGImage
    let bbox: CGRect // opaque area, canvas pixels, bottom-left origin
}

final class SpriteLibrary {
    let canvas: CGSize
    private var anims: [String: [Frame]] = [:]

    init?(directory: URL) {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("frames.json")),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let c = json["canvas"] as? [Double],
              let list = json["animations"] as? [String: Int] else { return nil }
        canvas = CGSize(width: c[0], height: c[1])
        for (name, count) in list {
            var frames: [Frame] = []
            for i in 0..<count {
                let url = directory.appendingPathComponent("\(name)_\(i).png")
                guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
                frames.append(Frame(image: img, bbox: Self.opaqueBounds(img)))
            }
            anims[name] = frames
        }
    }

    func frame(_ anim: String, _ i: Int) -> Frame {
        let f = anims[anim]!
        return f[max(0, min(i, f.count - 1))]
    }

    private static func opaqueBounds(_ img: CGImage) -> CGRect {
        let w = img.width, h = img.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        buf.withUnsafeMutableBytes { raw in
            let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        var minX = w, minY = h, maxX = -1, maxY = -1
        for row in 0..<h {
            for x in 0..<w where buf[(row * w + x) * 4 + 3] > 80 {
                let y = h - 1 - row // memory is top-down
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        if maxX < 0 { return CGRect(x: 0, y: 0, width: w, height: h) }
        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }
}

// MARK: - Clips & steps

struct Clip {
    let anim: String
    let frames: [Int]
    let fps: Double
    let loop: Bool
    var length: Double { Double(frames.count) / fps }
}

enum Pose { case standing, sitting, lying, sleeping }

enum Move {
    case none
    case walk(to: CGFloat)
    case run(to: CGFloat)
}

struct Step {
    var clip: Clip
    var duration: Double? = nil // loops end after this; nil = clip length / until arrival
    var move: Move = .none
    var pose: Pose
    var status: String
    var onStart: (() -> Void)? = nil
}

enum Clips {
    static let sitIdle = Clip(anim: "sit", frames: Array(repeating: 0, count: 34) + [1, 1, 2, 2, 1, 1]
                              + Array(repeating: 0, count: 26) + [3, 4, 5, 6], fps: 8, loop: true)
    static let content = Clip(anim: "sit", frames: [4, 4, 4, 5, 5, 5, 4, 4, 5, 5, 3], fps: 3, loop: true)
    static let lookAtYou = Clip(anim: "groom", frames: [6], fps: 1, loop: true)
    static let walk = Clip(anim: "walk", frames: Array(0..<8), fps: 9, loop: true)
    static let run = Clip(anim: "run", frames: Array(0..<8), fps: 16, loop: true)
    static let standToSit = Clip(anim: "sitdown", frames: [0, 1, 2, 3], fps: 6, loop: false)
    static let sitToStand = Clip(anim: "sitdown", frames: [3, 2, 1, 0], fps: 7, loop: false)
    static let groom = Clip(anim: "groom", frames: [0, 1, 2, 3, 2, 3, 2, 3, 1, 2, 3, 4, 5, 4, 5, 4, 5, 1, 2, 3, 6, 6, 6, 6],
                            fps: 6, loop: false)
    static let washFace = Clip(anim: "sitdown", frames: [3, 4, 3, 4, 4, 3, 4, 4, 3, 3], fps: 4, loop: false)
    static let turnAway = Clip(anim: "sitdown", frames: [5, 6], fps: 4, loop: false)
    static let watchScreen = Clip(anim: "sitdown", frames: [6], fps: 1, loop: true)
    static let turnBack = Clip(anim: "sitdown", frames: [5], fps: 3, loop: false)
    static let lieDown = Clip(anim: "liedown", frames: Array(0..<7), fps: 5, loop: false)
    static let getUpToSit = Clip(anim: "liedown", frames: Array((0..<7).reversed()), fps: 7, loop: false)
    static let loaf = Clip(anim: "liedown", frames: [6, 6, 6, 6, 6, 6, 6, 6, 5, 6, 6, 6, 6, 6, 6, 5, 4, 5], fps: 3, loop: true)
    static let sleep = Clip(anim: "sleep", frames: [1, 2, 3, 4, 5, 6, 5, 4, 3, 2], fps: 1.6, loop: true)
    static let wakeUp = Clip(anim: "sleep", frames: [0, 0, 0, 0], fps: 3, loop: false)
    // sit, raise right paw, wave twice, lower it
    static let wave = Clip(anim: "wave", frames: [0, 1, 2, 3, 4, 3, 2, 3, 4, 3, 2, 5, 6, 0], fps: 7, loop: false)
    static let stretch = Clip(anim: "stretch", frames: [0, 1, 2, 3, 4, 4, 4, 5, 6], fps: 5, loop: false)
}

// MARK: - Dock geometry

struct Floor {
    var minX: CGFloat // walkable span, global screen coords
    var maxX: CGFloat
    var y: CGFloat    // where her feet go
    var screen: NSRect
}

enum DockLocator {
    static func dockScreen() -> NSScreen? {
        NSScreen.screens.first { $0.visibleFrame.minY - $0.frame.minY > 8 } ?? NSScreen.main ?? NSScreen.screens.first
    }

    /// Exact frame of the Dock's icon list (needs Accessibility permission).
    static func axDockFrame() -> CGRect? {
        guard AXIsProcessTrusted(),
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first
        else { return nil }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        var kidsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXChildrenAttribute as CFString, &kidsRef) == .success,
              let kids = kidsRef as? [AXUIElement] else { return nil }
        for kid in kids {
            var role: CFTypeRef?
            AXUIElementCopyAttributeValue(kid, kAXRoleAttribute as CFString, &role)
            guard (role as? String) == (kAXListRole as String) else { continue }
            var posRef: CFTypeRef?, sizeRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(kid, kAXPositionAttribute as CFString, &posRef) == .success,
                  AXUIElementCopyAttributeValue(kid, kAXSizeAttribute as CFString, &sizeRef) == .success,
                  let pv = posRef, let sv = sizeRef else { continue }
            var p = CGPoint.zero, s = CGSize.zero
            AXValueGetValue(pv as! AXValue, .cgPoint, &p)
            AXValueGetValue(sv as! AXValue, .cgSize, &s)
            guard let primary = NSScreen.screens.first else { return nil }
            return CGRect(x: p.x, y: primary.frame.height - p.y - s.height, width: s.width, height: s.height)
        }
        return nil
    }

    /// Rough Dock width from its preferences, when Accessibility isn't granted.
    static func estimatedDockWidth() -> CGFloat {
        let dom = "com.apple.dock" as CFString
        func pref(_ k: String) -> Any? { CFPreferencesCopyAppValue(k as CFString, dom) }
        let tile = CGFloat((pref("tilesize") as? Double) ?? 48)
        let apps = (pref("persistent-apps") as? [[String: Any]]) ?? []
        let others = (pref("persistent-others") as? [Any])?.count ?? 0
        let showRecents = (pref("show-recents") as? Bool) ?? true
        let recents = showRecents ? min((pref("recent-apps") as? [Any])?.count ?? 0, 3) : 0
        let pinned = Set(apps.compactMap { ($0["tile-data"] as? [String: Any])?["bundle-identifier"] as? String })
        let running = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.bundleIdentifier != "com.apple.finder"
                && !pinned.contains($0.bundleIdentifier ?? "")
        }.count
        let extra = max(running, recents)
        let icons = CGFloat(1 + apps.count + extra + others + 1)
        let separators = CGFloat(1 + (extra > 0 ? 1 : 0))
        return icons * tile * 1.02 + separators * tile * 0.4 + tile * 0.35
    }

    static func floor(feetSink: CGFloat) -> Floor? {
        guard let screen = dockScreen() else { return nil }
        let f = screen.frame, v = screen.visibleFrame
        let dockHeight = v.minY - f.minY
        if dockHeight > 8 { // Dock is at the bottom and visible
            if let ax = axDockFrame(), ax.width > 50, f.intersects(ax) {
                return Floor(minX: ax.minX, maxX: ax.maxX, y: ax.maxY - feetSink, screen: f)
            }
            let w = min(estimatedDockWidth(), f.width - 20)
            return Floor(minX: f.midX - w / 2, maxX: f.midX + w / 2, y: v.minY - 1 - feetSink, screen: f)
        }
        // Dock hidden or on the side: walk along the bottom of the screen
        return Floor(minX: f.minX + 20, maxX: f.maxX - 20, y: f.minY, screen: f)
    }
}

// MARK: - Window & view

final class CatPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class CatView: NSView {
    var onClick: ((Int) -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onClick?(event.clickCount) }
}

// MARK: - The cat

final class April {
    let sprites: SpriteLibrary
    let panel: CatPanel
    let view: CatView
    let catLayer = CALayer()

    var scale: CGFloat
    var floor: Floor
    var x: CGFloat
    var facingRight = true
    var pose: Pose = .sitting
    var energy: Double = 0.8
    var paused = false

    var queue: [Step] = []
    var current: Step?
    var stepStart: CFTimeInterval = 0
    var lastTick: CFTimeInterval = CACurrentMediaTime()
    var shownFrame: (String, Int, Bool)? = nil

    // interaction
    var hoverSince: CFTimeInterval? = nil
    var petting = false
    var lastHeart: CFTimeInterval = 0
    var lastZ: CFTimeInterval = 0
    var lastChase: CFTimeInterval = -100
    var lastMouse = NSPoint.zero
    var mouseTravel: CGFloat = 0

    var status: String { current?.status ?? "Thinking" }
    let feetSink: CGFloat = 4

    init(sprites: SpriteLibrary, scale: CGFloat) {
        self.sprites = sprites
        self.scale = scale
        floor = DockLocator.floor(feetSink: feetSink) ?? Floor(minX: 0, maxX: 800, y: 0, screen: NSRect(x: 0, y: 0, width: 800, height: 600))
        x = (floor.minX + floor.maxX) / 2

        panel = CatPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false

        view = CatView()
        view.wantsLayer = true
        view.layer = CALayer()
        view.layer?.masksToBounds = false
        panel.contentView = view

        catLayer.contentsGravity = .resize
        catLayer.minificationFilter = .trilinear
        catLayer.magnificationFilter = .linear
        catLayer.anchorPoint = CGPoint(x: 0.5, y: 0)
        view.layer?.addSublayer(catLayer)

        view.onClick = { [weak self] count in self?.clicked(count) }
        layoutWindow()
        panel.orderFrontRegardless()
        queue = [sitStep(4)]
    }

    var spriteSize: CGSize { CGSize(width: sprites.canvas.width * scale, height: sprites.canvas.height * scale) }
    var minX: CGFloat { floor.minX + spriteSize.width * 0.28 }
    var maxX: CGFloat { floor.maxX - spriteSize.width * 0.28 }

    func layoutWindow() {
        let h = spriteSize.height + 90
        panel.setFrame(NSRect(x: floor.screen.minX, y: floor.y, width: floor.screen.width, height: h), display: false)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        catLayer.bounds = CGRect(origin: .zero, size: spriteSize)
        CATransaction.commit()
    }

    func refreshFloor() {
        guard let f = DockLocator.floor(feetSink: feetSink) else { return }
        let changed = abs(f.y - floor.y) > 0.5 || abs(f.minX - floor.minX) > 0.5 || abs(f.maxX - floor.maxX) > 0.5 || f.screen != floor.screen
        floor = f
        if changed { layoutWindow() }
        if x < minX - 5 || x > maxX + 5, pose != .sleeping, !petting {
            interrupt(transition(to: .standing) + [walkStep(to: min(max(x, minX + 20), maxX - 20))])
        }
    }

    func setScale(_ s: CGFloat) { scale = s; layoutWindow(); shownFrame = nil }

    // MARK: step builders

    func sitStep(_ seconds: Double) -> Step {
        Step(clip: Clips.sitIdle, duration: seconds, pose: .sitting, status: "Sitting pretty")
    }
    func walkStep(to tx: CGFloat) -> Step {
        Step(clip: Clips.walk, move: .walk(to: tx), pose: .standing, status: "Strolling along the Dock")
    }
    func runStep(to tx: CGFloat, status: String = "Zoomies!") -> Step {
        Step(clip: Clips.run, move: .run(to: tx), pose: .standing, status: status)
    }

    /// Steps that get her from her current pose into `target`.
    func transition(to target: Pose) -> [Step] {
        let p = pose
        if p == target { return [] }
        switch (p, target) {
        case (.standing, .sitting):
            return [Step(clip: Clips.standToSit, pose: .sitting, status: "Sitting down")]
        case (.standing, .lying):
            return transition(to: .sitting) + [Step(clip: Clips.lieDown, pose: .lying, status: "Lying down")]
        case (.sitting, .standing):
            return [Step(clip: Clips.sitToStand, pose: .standing, status: "Getting up")]
        case (.sitting, .lying):
            return [Step(clip: Clips.lieDown, pose: .lying, status: "Lying down")]
        case (.lying, .sitting):
            return [Step(clip: Clips.getUpToSit, pose: .sitting, status: "Sitting up")]
        case (.lying, .standing):
            return [Step(clip: Clips.stretch, pose: .standing, status: "Big stretch")]
        case (.sleeping, _):
            let wake = Step(clip: Clips.wakeUp, pose: .lying, status: "Waking up")
            if target == .lying { return [wake] }
            if target == .standing { return [wake, Step(clip: Clips.stretch, pose: .standing, status: "Big stretch")] }
            return [wake, Step(clip: Clips.getUpToSit, pose: .sitting, status: "Sitting up")]
        case (_, .sleeping):
            var s = transition(to: .lying)
            s.append(Step(clip: Clips.sleep, duration: Double.random(in: 30...90), pose: .sleeping, status: "Napping 💤"))
            return s
        default:
            return []
        }
    }

    func randomTarget(minDistance: CGFloat = 80) -> CGFloat {
        let lo = minX, hi = max(minX + 1, maxX)
        for _ in 0..<8 {
            let t = CGFloat.random(in: lo...hi)
            if abs(t - x) >= min(minDistance, (hi - lo) / 3) { return t }
        }
        return x < (lo + hi) / 2 ? hi : lo
    }

    func isNight() -> Bool {
        let h = Calendar.current.component(.hour, from: Date())
        return h >= 23 || h < 6
    }

    /// Her little brain: pick what to do next.
    func decide() -> [Step] {
        let tired = energy < 0.3 || isNight()
        func pick(_ options: [(Double, () -> [Step])]) -> [Step] {
            let total = options.reduce(0) { $0 + $1.0 }
            var r = Double.random(in: 0..<total)
            for (w, f) in options { if r < w { return f() }; r -= w }
            return options[0].1()
        }
        switch pose {
        case .standing:
            return pick([
                (5, { [self.walkStep(to: self.randomTarget())] }),
                (tired ? 0.3 : 1.2 * energy, { [self.runStep(to: self.randomTarget(minDistance: 200))] }),
                (3, { self.transition(to: .sitting) + [self.sitStep(.random(in: 3...8))] }),
            ])
        case .sitting:
            return pick([
                (3, { [self.sitStep(.random(in: 4...10))] }),
                (2, { [Step(clip: Clips.groom, pose: .sitting, status: "Grooming her fluffy fur")] }),
                (1.2, { [Step(clip: Clips.washFace, pose: .sitting, status: "Washing her face")] }),
                (1.2, { [Step(clip: Clips.turnAway, pose: .sitting, status: "Watching your screen 👀"),
                         Step(clip: Clips.watchScreen, duration: .random(in: 3...7), pose: .sitting, status: "Watching your screen 👀"),
                         Step(clip: Clips.turnBack, pose: .sitting, status: "Watching your screen 👀")] }),
                (1, { [Step(clip: Clips.lookAtYou, duration: .random(in: 2...4), pose: .sitting, status: "Looking at you")] }),
                (tired ? 1 : 4, { self.transition(to: .standing) + [self.walkStep(to: self.randomTarget())] }),
                (tired ? 0.2 : 0.8, { self.transition(to: .standing) + [self.runStep(to: self.randomTarget(minDistance: 200))] }),
                (tired ? 4 : 0.8, { self.transition(to: .lying) + [Step(clip: Clips.loaf, duration: .random(in: 6...14), pose: .lying, status: "Loafing")] }),
            ])
        case .lying:
            return pick([
                (tired ? 6 : 1.5, { self.transition(to: .sleeping) }),
                (1.5, { [Step(clip: Clips.loaf, duration: .random(in: 5...12), pose: .lying, status: "Loafing")] }),
                (1.5, { self.transition(to: .sitting) + [self.sitStep(.random(in: 3...6))] }),
                (tired ? 0.5 : 2, { self.transition(to: .standing) + [self.walkStep(to: self.randomTarget())] }),
            ])
        case .sleeping:
            if energy < 0.6 || (isNight() && Double.random(in: 0...1) < 0.7) {
                return [Step(clip: Clips.sleep, duration: .random(in: 30...60), pose: .sleeping, status: "Napping 💤")]
            }
            return transition(to: .standing) + [walkStep(to: randomTarget())]
        }
    }

    func interrupt(_ steps: [Step]) {
        queue = steps
        current = nil
        startNext(CACurrentMediaTime())
    }

    func startNext(_ now: CFTimeInterval) {
        if queue.isEmpty { queue = decide() }
        guard !queue.isEmpty else { return }
        let step = queue.removeFirst()
        current = step
        stepStart = now
        pose = step.pose
        switch step.move {
        case .walk(let t), .run(let t):
            if abs(t - x) > 1 { facingRight = t > x }
        case .none: break
        }
        step.onStart?()
    }

    // MARK: interaction

    /// Stop whatever she's doing, sit, look at you and wave hello.
    func greet(_ text: String) {
        guard !paused else { return }
        petting = false
        var steps = transition(to: .sitting)
        steps.append(Step(clip: Clips.wave, pose: .sitting, status: "Waving hello 👋", onStart: { [weak self] in
            self?.emit(text, size: 13, bubble: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { self?.emit("♥", size: 16, color: .systemPink) }
        }))
        steps.append(Step(clip: Clips.lookAtYou, duration: 2, pose: .sitting, status: "Happy you're back"))
        interrupt(steps)
    }

    func clicked(_ count: Int) {
        let now = CACurrentMediaTime()
        if pose == .sleeping {
            emit("!", size: 22, color: .systemOrange)
            interrupt(transition(to: .sitting) + [Step(clip: Clips.lookAtYou, duration: 2, pose: .sitting, status: "Rudely awakened")])
            return
        }
        if count >= 2 {
            emit("Mrrrow!", size: 13, bubble: true)
            interrupt(transition(to: .standing) + [runStep(to: randomTarget(minDistance: 250)), runStep(to: randomTarget(minDistance: 150))])
            return
        }
        emit(["Meow!", "Mew!", "Mrrp?", "Meow~"].randomElement()!, size: 13, bubble: true)
        if current.map({ if case .none = $0.move { return false }; return true }) ?? false {
            interrupt(transition(to: .sitting) + [Step(clip: Clips.lookAtYou, duration: 2.5, pose: .sitting, status: "Looking at you")])
        }
        lastHeart = now
    }

    func catRectOnScreen(_ fr: Frame) -> NSRect {
        var b = fr.bbox
        if !facingRight { b.origin.x = sprites.canvas.width - b.maxX }
        return NSRect(x: x - spriteSize.width / 2 + b.minX * scale, y: floor.y + b.minY * scale,
                      width: b.width * scale, height: b.height * scale)
    }

    func handleMouse(_ now: CFTimeInterval, frame fr: Frame) {
        let m = NSEvent.mouseLocation
        mouseTravel = mouseTravel * 0.9 + hypot(m.x - lastMouse.x, m.y - lastMouse.y)
        lastMouse = m
        let rect = catRectOnScreen(fr).insetBy(dx: -4, dy: -4)
        let inside = rect.contains(m)
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }

        // petting: hover over her
        if inside {
            if hoverSince == nil { hoverSince = now }
            if now - hoverSince! > 0.5 {
                if !petting {
                    petting = true
                    if pose != .sleeping {
                        interrupt(transition(to: .sitting) + [Step(clip: Clips.content, duration: 3600, pose: .sitting, status: "Purring ♥")])
                    }
                }
                if now - lastHeart > 0.7 {
                    lastHeart = now
                    emit(Bool.random() ? "♥" : "prrr", size: Bool.random() ? 16 : 11, color: .systemPink)
                }
            }
        } else {
            hoverSince = nil
            if petting {
                petting = false
                if pose != .sleeping { interrupt([Step(clip: Clips.sitIdle, duration: 1.5, pose: .sitting, status: "Sitting pretty")]) }
            }
        }

        // chase: cursor wiggling near the Dock catches her eye
        let nearDock = m.y < floor.y + spriteSize.height * 1.3 && m.y > floor.screen.minY
            && m.x > minX && m.x < maxX && abs(m.x - x) > 120
        if nearDock, !inside, !petting, pose != .sleeping, mouseTravel > 40,
           now - lastChase > 25, energy > 0.25, Double.random(in: 0...1) < 0.05 {
            lastChase = now
            emit("!", size: 20, color: .systemOrange)
            let tx = min(max(m.x, minX), maxX)
            interrupt(transition(to: .standing) + [runStep(to: tx, status: "Chasing your cursor!"),
                       Step(clip: Clips.standToSit, pose: .sitting, status: "Got it?"),
                       Step(clip: Clips.lookAtYou, duration: 2.5, pose: .sitting, status: "Looking at you")])
        }
    }

    // MARK: particles

    func emit(_ text: String, size: CGFloat, color: NSColor = .white, bubble: Bool = false) {
        guard let fr = shownFrame.map({ sprites.frame($0.0, $0.1) }) else { return }
        let r = catRectOnScreen(fr)
        let headX = (facingRight ? r.maxX - r.width * 0.22 : r.minX + r.width * 0.22) - floor.screen.minX
        let headY = r.maxY - floor.y

        let l = CATextLayer()
        l.contentsScale = panel.backingScaleFactor
        l.alignmentMode = .center
        let font = NSFont.systemFont(ofSize: size, weight: .bold)
        l.font = font; l.fontSize = size
        l.string = text
        let w = (text as NSString).size(withAttributes: [.font: font]).width + (bubble ? 16 : 6)
        let h = size * 1.35 + (bubble ? 4 : 0)
        l.bounds = CGRect(x: 0, y: 0, width: w, height: h)
        l.position = CGPoint(x: headX + CGFloat.random(in: -6...6), y: headY + h / 2 + 2)
        if bubble {
            l.backgroundColor = NSColor.white.withAlphaComponent(0.95).cgColor
            l.foregroundColor = NSColor(calibratedRed: 0.3, green: 0.2, blue: 0.15, alpha: 1).cgColor
            l.cornerRadius = h / 2
            l.borderColor = NSColor(calibratedRed: 0.45, green: 0.33, blue: 0.27, alpha: 0.6).cgColor
            l.borderWidth = 1
        } else {
            l.foregroundColor = color.cgColor
            l.shadowColor = NSColor.black.cgColor; l.shadowOpacity = 0.35; l.shadowRadius = 1.5; l.shadowOffset = .zero
        }
        view.layer?.addSublayer(l)

        let dur = bubble ? 1.8 : 2.0
        let rise = CABasicAnimation(keyPath: "position.y")
        rise.byValue = bubble ? 14 : 55
        let drift = CABasicAnimation(keyPath: "position.x")
        drift.byValue = bubble ? 0 : CGFloat.random(in: -14...14)
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 1, 0]; fade.keyTimes = [0, 0.12, 0.7, 1]
        let g = CAAnimationGroup()
        g.animations = [rise, drift, fade]; g.duration = dur
        g.isRemovedOnCompletion = false; g.fillMode = .forwards
        l.opacity = 0
        l.add(g, forKey: "float")
        DispatchQueue.main.asyncAfter(deadline: .now() + dur) { l.removeFromSuperlayer() }
    }

    // MARK: tick

    func tick() {
        let now = CACurrentMediaTime()
        let dt = min(now - lastTick, 0.1)
        lastTick = now
        if paused { return }
        if current == nil { startNext(now) }
        guard let step = current else { return }

        // movement
        var arrived = false
        switch step.move {
        case .walk(let t), .run(let t):
            // speeds roughly matched to her stride so her paws don't slide
            var speed: CGFloat = 125 * scale
            if case .run = step.move { speed = 380 * scale }
            let d = t - x
            let stepLen = speed * CGFloat(dt)
            if abs(d) <= stepLen { x = t; arrived = true } else { x += d > 0 ? stepLen : -stepLen; facingRight = d > 0 }
        case .none: break
        }

        // energy
        switch (step.move, pose) {
        case (.run, _): energy -= 0.02 * dt
        case (.walk, _): energy -= 0.006 * dt
        case (_, .sleeping): energy += 0.015 * dt
        case (_, .lying): energy += 0.004 * dt
        default: energy -= 0.001 * dt
        }
        energy = min(max(energy, 0), 1)

        // which frame
        let elapsed = now - stepStart
        let clip = step.clip
        let raw = Int(elapsed * clip.fps)
        let idx = clip.loop ? clip.frames[raw % clip.frames.count] : clip.frames[min(raw, clip.frames.count - 1)]
        let fr = sprites.frame(clip.anim, idx)
        if shownFrame == nil || shownFrame! != (clip.anim, idx, facingRight) {
            shownFrame = (clip.anim, idx, facingRight)
            CATransaction.begin(); CATransaction.setDisableActions(true)
            catLayer.contents = fr.image
            catLayer.setAffineTransform(facingRight ? .identity : CGAffineTransform(scaleX: -1, y: 1))
            CATransaction.commit()
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let px = panel.backingScaleFactor // snap to device pixels, not whole points
        catLayer.position = CGPoint(x: ((x - floor.screen.minX) * px).rounded() / px, y: 0)
        CATransaction.commit()

        // sleepy z's
        if pose == .sleeping, now - lastZ > 1.6 {
            lastZ = now
            emit(["z", "Z", "z"].randomElement()!, size: CGFloat.random(in: 11...17), color: NSColor(calibratedRed: 0.6, green: 0.75, blue: 1, alpha: 1))
        }

        handleMouse(now, frame: fr)

        // end of step?
        var done = false
        switch step.move {
        case .none:
            if let d = step.duration { done = elapsed >= d } else { done = !clip.loop && elapsed >= clip.length + 0.08 }
        default:
            done = arrived
        }
        if done {
            current = nil
            startNext(now)
        }
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var april: April!
    var statusItem: NSStatusItem!
    var displayLink: CADisplayLink?
    let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let pauseItem = NSMenuItem(title: "Pause April", action: #selector(togglePause), keyEquivalent: "p")
    let loginItem = NSMenuItem(title: "Open at Login", action: #selector(toggleLogin), keyEquivalent: "")
    let axItem = NSMenuItem(title: "Fit to Dock Exactly… (Accessibility)", action: #selector(askAccessibility), keyEquivalent: "")
    var sizeItems: [NSMenuItem] = []
    var nameItems: [NSMenuItem] = []
    let names = ["Mom", "Dad"] // empty choice = plain "Hi!"
    var wasAway = false
    var lastGreet: CFTimeInterval = -1000

    var greeting: String {
        let n = UserDefaults.standard.string(forKey: "callMe") ?? ""
        return n.isEmpty ? "Hi!" : "Hi \(n)!"
    }

    /// Greets you when you come back; several signals can fire together, so only once a minute.
    func welcomeBack() {
        let now = CACurrentMediaTime()
        guard now - lastGreet > 60 else { return }
        lastGreet = now
        wasAway = false
        april.refreshFloor()
        // give the screen a moment to light up before she waves
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self else { return }
            self.april.greet(self.greeting)
        }
    }

    /// Called every 2s: notices when you've been away from mouse and keyboard for 5+ minutes.
    func checkIdle() {
        let anyInput = CGEventType(rawValue: ~0)!
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        if idle > 300 { wasAway = true }
        else if wasAway && idle < 3 { welcomeBack() }
    }
    let sizes: [(String, CGFloat)] = [("Small", 0.38), ("Medium", 0.5), ("Large", 0.65)]

    func applicationDidFinishLaunching(_ note: Notification) {
        let dir = Bundle.main.resourceURL!.appendingPathComponent("frames")
        guard let sprites = SpriteLibrary(directory: dir) else {
            let a = NSAlert(); a.messageText = "April's sprites are missing from \(dir.path)"; a.runModal()
            NSApp.terminate(nil); return
        }
        let saved = UserDefaults.standard.double(forKey: "scale")
        april = April(sprites: sprites, scale: saved > 0 ? CGFloat(saved) : 0.5)
        buildMenu(sprites)

        // redraw in step with the display (60/120 Hz) instead of a coarse timer
        let link = april.view.displayLink(target: self, selector: #selector(frameTick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link

        let refresh = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.april.refreshFloor()
            self?.checkIdle()
        }
        RunLoop.main.add(refresh, forMode: .common)

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.april.refreshFloor()
        }
        // say hi when you come back: Mac wakes, screen unlocks, or you switch back to this user
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.welcomeBack() }
        ws.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.welcomeBack() }
        ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.welcomeBack() }
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            self?.welcomeBack()
        }
    }

    @objc func frameTick(_ link: CADisplayLink) { april.tick() }

    func buildMenu(_ sprites: SpriteLibrary) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let icon = NSImage(cgImage: sprites.frame("sit", 0).image, size: NSSize(width: 34, height: 21))
        statusItem.button?.image = icon
        statusItem.button?.imagePosition = .imageOnly
        statusItem.button?.toolTip = "April"

        let menu = NSMenu()
        menu.delegate = self
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())
        let acts: [(String, Selector)] = [
            ("Say Hi 👋", #selector(doHi)), ("Walk", #selector(doWalk)), ("Zoomies!", #selector(doRun)), ("Sit", #selector(doSit)),
            ("Groom", #selector(doGroom)), ("Watch My Screen", #selector(doWatch)),
            ("Nap Time", #selector(doNap)), ("Wake Up", #selector(doWake)),
        ]
        for (title, sel) in acts {
            let it = NSMenuItem(title: title, action: sel, keyEquivalent: ""); it.target = self; menu.addItem(it)
        }
        menu.addItem(.separator())
        let sizeMenu = NSMenu()
        for (i, (name, _)) in sizes.enumerated() {
            let it = NSMenuItem(title: name, action: #selector(setSize(_:)), keyEquivalent: "")
            it.tag = i; it.target = self; sizeMenu.addItem(it); sizeItems.append(it)
        }
        let sizeRoot = NSMenuItem(title: "Size", action: nil, keyEquivalent: ""); sizeRoot.submenu = sizeMenu
        menu.addItem(sizeRoot)
        let nameMenu = NSMenu()
        for (i, title) in (names + ["Nothing, just \"Hi!\""]).enumerated() {
            let it = NSMenuItem(title: i < names.count ? "\"Hi \(title)!\"" : title, action: #selector(setName(_:)), keyEquivalent: "")
            it.tag = i; it.target = self; nameMenu.addItem(it); nameItems.append(it)
        }
        let nameRoot = NSMenuItem(title: "She Calls Me", action: nil, keyEquivalent: ""); nameRoot.submenu = nameMenu
        menu.addItem(nameRoot)
        for it in [pauseItem, loginItem, axItem] { it.target = self; menu.addItem(it) }
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit April", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
        statusItem.menu = menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        let e = Int((april.energy * 100).rounded())
        statusLine.title = "April: \(april.status)  ·  energy \(e)%"
        pauseItem.title = april.paused ? "Resume April" : "Pause April"
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        axItem.isHidden = AXIsProcessTrusted()
        let callMe = UserDefaults.standard.string(forKey: "callMe") ?? ""
        for (i, it) in nameItems.enumerated() { it.state = (i < names.count ? names[i] : "") == callMe ? .on : .off }
        for (i, it) in sizeItems.enumerated() { it.state = abs(sizes[i].1 - april.scale) < 0.01 ? .on : .off }
    }

    private func act(_ f: (April) -> [Step]) { april.paused = false; april.interrupt(f(april)) }
    @objc func doHi() { april.paused = false; april.panel.alphaValue = 1; april.greet(greeting) }
    @objc func setName(_ sender: NSMenuItem) {
        UserDefaults.standard.set(sender.tag < names.count ? names[sender.tag] : "", forKey: "callMe")
        doHi()
    }
    @objc func doWalk() { act { $0.transition(to: .standing) + [$0.walkStep(to: $0.randomTarget())] } }
    @objc func doRun() { act { $0.transition(to: .standing) + [$0.runStep(to: $0.randomTarget(minDistance: 250)), $0.runStep(to: $0.randomTarget(minDistance: 200))] } }
    @objc func doSit() { act { $0.transition(to: .sitting) + [$0.sitStep(8)] } }
    @objc func doGroom() { act { $0.transition(to: .sitting) + [Step(clip: Clips.groom, pose: .sitting, status: "Grooming her fluffy fur")] } }
    @objc func doWatch() {
        act { $0.transition(to: .sitting) + [Step(clip: Clips.turnAway, pose: .sitting, status: "Watching your screen 👀"),
                                              Step(clip: Clips.watchScreen, duration: 6, pose: .sitting, status: "Watching your screen 👀"),
                                              Step(clip: Clips.turnBack, pose: .sitting, status: "Watching your screen 👀")] }
    }
    @objc func doNap() { act { $0.transition(to: .sleeping) } }
    @objc func doWake() { act { $0.transition(to: .standing) + [$0.walkStep(to: $0.randomTarget())] } }

    @objc func setSize(_ sender: NSMenuItem) {
        let s = sizes[sender.tag].1
        april.setScale(s)
        UserDefaults.standard.set(Double(s), forKey: "scale")
    }
    @objc func togglePause() {
        april.paused.toggle()
        april.panel.alphaValue = april.paused ? 0 : 1
        april.panel.ignoresMouseEvents = true
    }
    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            let a = NSAlert(); a.messageText = "Couldn't change Open at Login"
            a.informativeText = error.localizedDescription + "\n\nTip: move April.app into /Applications first."
            a.runModal()
        }
    }
    @objc func askAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
