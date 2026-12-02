import Cocoa
import ImageIO

// A pixel character that plays frame animations. Folder layout (as in design/pixel-me/anim):
// <folder>/<action>/anim.json {"loop": bool, "frames": [{"file", "ms"}]} next to the frame PNGs.
// Loops repeat; one-shots play once, then idle comes back. Anything can ask for an action: the "sprite" button
// action, a "sprite:NAME" line from a showScriptOutput program, or "sprite" in a script button's JSON.
// Nobody touching the bar makes idle go deeper (fidget, yawn, music, sleep). The frame timer pauses when no sprite
// item is on the bar, and after a long sleep it stops on a sleeping frame until the next action.
final class SpriteBarItem: CustomButtonTouchBarItem {
    private static weak var shown: SpriteBarItem?   // newest item: MTMR rebuilds items on every app switch
    private static var engine: Engine?

    init(identifier: NSTouchBarItem.Identifier, folder: String, idle: String, start: String?, crop: [Double]?, size: Double) {
        super.init(identifier: identifier, title: "")
        isBordered = false
        imageActualSize = true
        SpriteBarItem.shown = self
        if let engine = SpriteBarItem.engine {
            image = engine.image
            engine.resume()
        } else {
            let rect = crop.flatMap { $0.count == 4 ? CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) : nil }
            let engine = Engine(folder: URL(fileURLWithPath: (folder as NSString).expandingTildeInPath), idle: idle, crop: rect, size: CGFloat(size))
            SpriteBarItem.engine = engine
            engine.play(start ?? idle, outside: false)
            if engine.anim == nil { engine.play(idle, outside: false) }   // the start action is missing
        }
    }

    required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Plays an action now (counts as a touch: idle starts over). Main thread only.
    static func play(_ name: String) { engine?.play(name, outside: true) }
    /// A loop started by a program ends when that program ends.
    static func endLoop() { engine?.endLoop() }

    fileprivate static func display(_ image: NSImage?) -> Bool {
        guard let item = shown else { return false }
        item.image = image
        return true
    }
}

private final class Engine {
    struct Anim { let frames: [(image: NSImage, ms: Double)]; let loop: Bool }

    // Deeper idle the longer nobody touches the bar: (seconds, action). One-shots play once per quiet spell.
    static let ladder: [(Double, String)] = [(30, "fidget"), (120, "yawn"), (240, "music"), (480, "sleep")]
    static let freezeAfter: Double = 900   // asleep this long: stop the timer on a sleeping frame
    static let outsideLoopLimit: Double = 20   // a loop asked for from outside ends by itself after this

    let folder: URL, idle: String, crop: CGRect?, size: CGFloat
    var cache: [String: Anim] = [:]
    var name = "", anim: Anim?, index = 0
    var timer: Timer?
    var image: NSImage?
    var lastTouch = Date(), played: Set<String> = [], coffeeDay = ""
    var loopUntil: Date?

    init(folder: URL, idle: String, crop: CGRect?, size: CGFloat) {
        self.folder = folder; self.idle = idle; self.crop = crop; self.size = size
    }

    func load(_ name: String) -> Anim? {
        if let anim = cache[name] { return anim }
        let dir = folder.appendingPathComponent(name)
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("anim.json")),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let list = json["frames"] as? [[String: Any]] else { return nil }
        var images: [String: NSImage] = [:]   // frames that repeat share one file
        let frames: [(image: NSImage, ms: Double)] = list.compactMap { frame in
            guard let file = frame["file"] as? String, let ms = frame["ms"] as? Double else { return nil }
            if images[file] == nil { images[file] = render(dir.appendingPathComponent(file)) }
            return images[file].map { ($0, ms) }
        }
        guard !frames.isEmpty else { return nil }
        let anim = Anim(frames: frames, loop: json["loop"] as? Bool ?? false)
        cache[name] = anim
        return anim
    }

    // The crop scaled to `size` points with smoothing: the "soft" look the user chose for the bar.
    func render(_ url: URL) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let full = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let part = crop.flatMap { full.cropping(to: $0) } ?? full
        let width = size * CGFloat(part.width) / CGFloat(part.height)
        return NSImage(size: NSSize(width: width, height: size), flipped: false) { rect in
            guard let context = NSGraphicsContext.current else { return false }
            context.imageInterpolation = .high
            context.cgContext.draw(part, in: rect)
            return true
        }
    }

    func play(_ next: String, outside: Bool) {
        var next = next
        if outside {
            if name == "sleep", next != "wake", load("wake") != nil { next = "wake" }
            lastTouch = Date()
            played = []
        }
        guard let anim = load(next) else { NSLog("MTMR sprite: no action \(next) in \(folder.path)"); return }
        name = next
        self.anim = anim
        index = 0
        loopUntil = outside && anim.loop ? Date().addingTimeInterval(Engine.outsideLoopLimit) : nil
        show()
    }

    func endLoop() {
        if anim?.loop == true, loopUntil != nil { loopUntil = Date() }   // ends at the end of this cycle
    }

    func resume() {
        if timer == nil, anim != nil { show() }
    }

    func show() {
        timer?.invalidate()
        timer = nil
        guard let anim = anim else { return }
        let frame = anim.frames[min(index, anim.frames.count - 1)]
        image = frame.image
        guard SpriteBarItem.display(frame.image) else { return }   // not on the bar: pause until an item comes back
        timer = Timer.scheduledTimer(withTimeInterval: frame.ms / 1000, repeats: false) { [weak self] _ in self?.advance() }
    }

    func advance() {
        guard let anim = anim else { return }
        index += 1
        if index < anim.frames.count { return show() }
        if anim.loop, let until = loopUntil, Date() < until { index = 0; return show() }
        nextIdle()
    }

    func nextIdle() {
        let quiet = Date().timeIntervalSince(lastTouch)
        if name == "sleep", quiet > Engine.freezeAfter { timer = nil; return }
        let now = Date(), hour = Calendar.current.component(.hour, from: now)
        let today = DateFormatter.localizedString(from: now, dateStyle: .short, timeStyle: .none)
        if (5 ..< 11).contains(hour), coffeeDay != today, load("coffee") != nil {
            coffeeDay = today
            return play("coffee", outside: false)
        }
        if let step = Engine.ladder.last(where: { quiet >= $0.0 }), let anim = load(step.1), anim.loop || !played.contains(step.1) {
            played.insert(step.1)
            return play(step.1, outside: false)
        }
        let late = hour >= 23 || hour < 5
        play(late && load("tired") != nil ? "tired" : idle, outside: false)
    }
}
