// Lets Eilik run itself and play Minecraft. The app only looks: it reads the screen and motors, works out which of
// Eilik's own reactions is showing, and passes that to Eilik's player through the MCP server inside the Minecraft mod.
import Foundation

/// What Eilik can be doing. The Minecraft mod has one block for each.
let eilikActions = ["walk", "happy", "angry", "sad", "dance", "sleep", "love", "laugh", "shoot", "fish", "gift", "magic", "friend"]

/// Which action each group of Eilik's official reactions stands for. Worked out by looking at the faces.
private let groupAction: [String: String] = [
    "2/01": "walk", "2/11": "walk", "7/01": "walk", "2/02": "happy", "2/12": "happy", "7/02": "happy", "2/03": "angry", "2/13": "angry", "7/03": "angry",
    "2/04": "sad", "2/14": "sad", "7/04": "sad", "6/07": "dance", "0/01": "sleep", "0/06": "laugh", "4/04": "laugh", "1/11": "love", "1/12": "love", "1/13": "love", "4/01": "love",
    "4/08": "shoot", "4/18": "shoot", "4/05": "shoot", "4/09": "fish", "4/10": "gift", "4/07": "magic",
    "3/01": "friend", "3/02": "friend", "3/03": "friend", "3/04": "friend", "3/05": "friend", "5/13": "friend", "5/14": "friend", "5/23": "friend", "5/24": "friend"]

/// 32 x 16 cells of 4 x 4 dots, one bit for each cell that is at least half lit.
struct Look: Hashable {
    var a = SIMD8<UInt64>()
    init(_ fb: ArraySlice<UInt8>) {
        let s = fb.startIndex
        var bit = 0
        for page in 0..<8 {
            for cell in 0..<32 {
                var low = 0, high = 0
                for x in 0..<4 { let b = fb[s + page * 128 + cell * 4 + x]; low += (b & 15).nonzeroBitCount; high += (b >> 4).nonzeroBitCount }
                if low >= 8 { a[bit >> 6] |= 1 << UInt64(bit & 63) }
                if high >= 8 { a[(bit + 32) >> 6] |= 1 << UInt64((bit + 32) & 63) }
                bit += 1
            }
            bit += 32
        }
    }
    var isBlank: Bool { a == SIMD8<UInt64>() }
    var hex: String { (0..<8).map { String(format: "%016llx", a[$0]) }.joined() }
    init?(hex: String) {
        guard hex.count == 128 else { return nil }
        var i = hex.startIndex
        for k in 0..<8 { let j = hex.index(i, offsetBy: 16); guard let v = UInt64(hex[i..<j], radix: 16) else { return nil }; a[k] = v; i = j }
    }
    func distance(_ o: Look) -> Int { let x = a ^ o.a; var n = 0; for i in 0..<8 { n += x[i].nonzeroBitCount }; return n }
}

final class Recognizer {
    /// Everything learned: each known picture, and the actions it appears in. Never changed once made, only replaced.
    private struct Known { let exact: [Look: UInt32], looks: [(Look, UInt32)] }
    private var known = Known(exact: [:], looks: [])
    /// Faces from the EnergizeLab app, and faces the user taught from their own Eilik. Both guarded by guardKnown.
    private var official: [Look: UInt32] = [:], taught: [Look: UInt32] = [:]
    private let taughtFile: URL

    init(taughtFile: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Eilik Playroom/faces.json")) {
        self.taughtFile = taughtFile
        // Saved as action name -> pictures, each picture 8 numbers written as 128 hex digits.
        if let d = try? Data(contentsOf: taughtFile), let j = try? JSONSerialization.jsonObject(with: d) as? [String: [String]] {
            for (name, pics) in j { guard let bit = eilikActions.firstIndex(of: name) else { continue }
                for hex in pics { if let l = Look(hex: hex) { taught[l, default: 0] |= 1 << UInt32(bit) } } }
        }
        rebuild()
    }

    private func rebuild() {       // call with guardKnown free
        guardKnown.lock()
        var all = official
        for (l, bits) in taught { all[l, default: 0] |= bits }
        known = Known(exact: all, looks: all.map { ($0.key, $0.value) })
        guardKnown.unlock()
    }

    /// How many taught pictures each action has.
    var taughtCounts: [String: Int] {
        guardKnown.lock(); defer { guardKnown.unlock() }
        var out: [String: Int] = [:]
        for (_, bits) in taught { for (i, name) in eilikActions.enumerated() where bits >> UInt32(i) & 1 == 1 { out[name, default: 0] += 1 } }
        return out
    }

    /// Remembers these pictures as one action, and saves them. A picture taught for two actions counts for neither.
    func teach(_ action: String, _ looks: Set<Look>) {
        guard let bit = eilikActions.firstIndex(of: action), !looks.isEmpty else { return }
        guardKnown.lock(); for l in looks { taught[l, default: 0] |= 1 << UInt32(bit) }; guardKnown.unlock()
        rebuild(); save()
    }

    func forget() {
        guardKnown.lock(); taught = [:]; guardKnown.unlock()
        rebuild(); save()
    }

    private func save() {
        guardKnown.lock(); let copy = taught; guardKnown.unlock()
        var j: [String: [String]] = [:]
        for (l, bits) in copy { for (i, name) in eilikActions.enumerated() where bits >> UInt32(i) & 1 == 1 { j[name, default: []].append(l.hex) } }
        try? FileManager.default.createDirectory(at: taughtFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONSerialization.data(withJSONObject: j).write(to: taughtFile, options: .atomic)
    }
    private let guardKnown = NSLock()       // looking and learning happen on different threads
    private var now: Known { guardKnown.lock(); defer { guardKnown.unlock() }; return known }
    var count: Int { now.looks.count }
    /// The folder with Eilik's official faces. They come inside the EnergizeLab app, whatever its file is called and
    /// whichever Applications folder it is in. Other EnergizeLab apps, like the USB Updater, don't have them.
    static let folder: String = {
        let inside = "/Contents/Frameworks/resource/EL/format_bz/e/", fm = FileManager.default
        let places = ["/Applications", NSHomeDirectory() + "/Applications"]
        let apps = ["/Applications/EnergizeLab.app"] + places.flatMap { p in ((try? fm.contentsOfDirectory(atPath: p)) ?? []).filter { $0.hasSuffix(".app") }.sorted().map { p + "/" + $0 } }
        return (apps.first { fm.fileExists(atPath: $0 + inside) } ?? apps[0]) + inside
    }()

    /// Reads the official face animations from the user's own EnergizeLab app. Returns false when it isn't installed.
    func load() -> Bool {
        guard let walk = FileManager.default.enumerator(atPath: Self.folder) else { return false }
        let files = walk.compactMap { $0 as? String }.filter { $0.split(separator: "/").count == 4 && groupAction[String($0.prefix(4))] != nil }
        let lock = NSLock()
        var learned: [Look: UInt32] = [:]
        DispatchQueue.concurrentPerform(iterations: files.count) { i in
            guard let d = unpack(Self.folder + files[i]), d.count > 9, d[4] == 0, let act = groupAction[String(files[i].prefix(4))], let bit = eilikActions.firstIndex(of: act) else { return }
            var p = 9, mine = Set<Look>()
            for _ in 0..<(Int(d[5]) | Int(d[6]) << 8 | Int(d[7]) << 16) {
                guard p + 2 <= d.count else { break }
                let s = Int(d[p]) | Int(d[p + 1]) << 8, end = p + 2 + s
                guard s >= 5, end <= d.count else { break }
                var fb: [UInt8] = []; fb.reserveCapacity(1024)
                for k in stride(from: p + 2, to: end - 3, by: 2) { for _ in 0..<d[k] { fb.append(d[k + 1]) } }
                guard fb.count == 1024 else { break }
                mine.insert(Look(fb[...]))
                p = end
            }
            lock.lock(); for l in mine { learned[l, default: 0] |= 1 << UInt32(bit) }; lock.unlock()
        }
        guard !learned.isEmpty else { return false }
        guardKnown.lock(); official = learned; guardKnown.unlock()
        rebuild()
        return true
    }

    /// The one action this picture belongs to, or nil when it is unknown or used by several.
    func action(_ fb: [UInt8]) -> String? {
        let known = now
        guard fb.count == 1024, !known.looks.isEmpty else { return nil }        // still learning
        let l = Look(fb[...])
        if l.a == SIMD8<UInt64>() { return nil }        // blank: a blink or a pause
        var found = known.exact[l]
        if found == nil {
            var best = 13                               // up to 12 of 512 cells may differ
            for (k, v) in known.looks { let d = l.distance(k); if d < best { best = d; found = v } else if d == best, best < 13 { found = (found ?? 0) | v } }
        }
        guard let found, found.nonzeroBitCount == 1 else { return nil }
        return eilikActions[found.trailingZeroBitCount]
    }

    private func unpack(_ path: String) -> [UInt8]? {
        guard let z = FileManager.default.contents(atPath: path), !z.isEmpty else { return nil }
        var size = max(1 << 16, z.count * 6)
        while size <= 16 << 20 {
            var out = [UInt8](repeating: 0, count: size), n = UInt32(size)
            let r = out.withUnsafeMutableBytes { o in z.withUnsafeBytes { i in
                BZ2_bzBuffToBuffDecompress(o.bindMemory(to: CChar.self).baseAddress, &n, UnsafeMutablePointer(mutating: i.bindMemory(to: CChar.self).baseAddress), UInt32(z.count), 0, 0) } }
            if r == BZ_OK { return Array(out[0..<Int(n)]) }
            guard r == BZ_OUTBUFF_FULL else { return nil }
            size *= 4
        }
        return nil
    }
}

/// Turns a stream of looks at Eilik into steady decisions, so one odd frame doesn't make the player twitch.
struct Decider {
    private(set) var action = "walk"
    private var candidate = "", votes = 0, unsure = 0
    private var arms: [Int]?
    /// Returns the current action and whether an arm just moved clearly.
    mutating func see(_ found: String?, _ pos: [Int]) -> (String, Bool) {
        if let found {
            unsure = 0
            if found == action { candidate = ""; votes = 0 }
            else if found == candidate { votes += 1; if votes >= 2 { action = found; candidate = ""; votes = 0 } }
            else { candidate = found; votes = 1 }
        } else { unsure += 1; if unsure > 12 { action = "walk" } }          // about six seconds of nothing clear
        let swung = arms.map { abs($0[0] - pos[0]) > 90 || abs($0[1] - pos[1]) > 90 } ?? false
        arms = pos
        return (action, swung)
    }
}

// MARK: - Eilik as an MCP client

let minecraftPort: UInt16 = 47832

/// Talks to the MCP server inside the Minecraft mod. Eilik is the one deciding; no AI is involved.
final class EilikPlayer {
    private let session: URLSession
    private var next = 1, busy = false
    private let port: UInt16
    var onState: ((String) -> Void)?
    private(set) var joined = false, scared = false

    init(port: UInt16 = minecraftPort) {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 3; c.connectionProxyDictionary = [:]
        session = URLSession(configuration: c, delegate: nil, delegateQueue: .main)
        self.port = port
    }

    /// A secret shared through a file only this user can read, so other programs can't steer Eilik's player.
    static let keyFile = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Eilik Playroom/minecraft.key")
    static func key() -> String {
        if let k = try? String(contentsOf: keyFile, encoding: .utf8), k.count >= 32 { return k }
        let k = UUID().uuidString + UUID().uuidString
        try? FileManager.default.createDirectory(at: keyFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: keyFile.path, contents: Data(k.utf8), attributes: [.posixPermissions: 0o600])
        return k
    }

    /// Main thread only. Skips a turn while the last one is still on its way.
    func update(action: String, swing: Bool, head: Double, body: Double, screen: Data?) {
        guard !busy else { return }
        var a: [String: Any] = ["action": action, "swing": swing, "head": head, "body": body]
        if let screen { a["screen"] = screen.base64EncodedString() }
        call("eilik_update", a)
    }
    func leave() { joined = false; call("eilik_leave", [:]) }

    private func call(_ tool: String, _ args: [String: Any]) {
        var r = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/mcp")!)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("Bearer " + Self.key(), forHTTPHeaderField: "Authorization")
        next += 1
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": next, "method": "tools/call", "params": ["name": tool, "arguments": args] as [String: Any]] as [String: Any])
        busy = true
        session.dataTask(with: r) { [weak self] d, resp, _ in
            guard let self else { return }
            self.busy = false
            if (resp as? HTTPURLResponse)?.statusCode == 403 { self.joined = false; self.onState?("Minecraft didn't accept Eilik's key. Restart Minecraft and try again."); return }
            guard let d, let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { self.joined = false; self.onState?("Waiting for Minecraft. Open a world with the Eilik player mod."); return }
            let res = j["result"] as? [String: Any], text = ((res?["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ((j["error"] as? [String: Any])?["message"] as? String) ?? "Minecraft gave no answer."
            self.joined = res != nil && res?["isError"] as? Bool != true
            self.scared = (res?["structuredContent"] as? [String: Any])?["scared"] as? Bool == true
            self.onState?(self.joined ? "Eilik is playing: \(text)" : text)
        }.resume()
    }
}

// MARK: - Playing

/// Eilik plays Minecraft in three steps:
/// waiting: the app leaves Eilik completely alone and only checks whether Minecraft is there.
/// joining: Eilik holds still with a calm face, on purpose, so nothing glitches while its player joins.
/// scared: its player met a monster or is falling, so the app makes the real Eilik panic as well.
/// playing: Eilik runs itself, and the app looks now and then so the player can do the same.
/// Everything here happens on the main thread.
final class PlaySession {
    enum Phase: String { case waiting, joining, playing, scared }
    private let link: Link, player: EilikPlayer, recognizer: Recognizer
    private var decider = Decider(), heartbeat: Timer?, lastNews: (() -> Void)?, lastLook = 0.0, stuck = 0, failed = 0, joinedAt = 0.0, scaredAt = 0.0, ready = false, said = "", lastScreen: Data?
    private(set) var on = false, phase = Phase.waiting
    var calmTime = 2.5
    /// Eilik has shown one face for a while. Its player stays in the world and simply follows its friend until the face moves again.
    private var stiff: Bool { stuck >= 2 }
    private let stiffText = "Eilik is holding the same face. Its player keeps going. To wake Eilik up, unplug it and plug it in again."
    /// (still on, phase, message)
    var onChange: ((Bool, Phase, String) -> Void)?
    var onLook: (([Int], [UInt8], String) -> Void)?
    /// Teaching: for a few seconds every face Eilik shows is collected, then remembered as one action.
    private var teaching: (action: String, until: Double, looks: Set<Look>)?
    var teachTime = 6.0
    /// (message, still watching, how many pictures each action has)
    var onTeach: ((String, Bool, [String: Int]) -> Void)?

    init(link: Link, player: EilikPlayer, recognizer: Recognizer) {
        self.link = link; self.player = player; self.recognizer = recognizer
        player.onState = { [weak self] in self?.answered($0) }
        link.onLook = { [weak self] pos, fb in
            guard let self else { return }
            let found = self.recognizer.action(fb), l = Look(fb[...])
            DispatchQueue.main.async { if !l.isBlank { self.teaching?.looks.insert(l) }; self.saw(pos, fb, found) }
        }
        link.onMoved = { [weak self] in DispatchQueue.main.async { self?.stuck = 0 } }
        link.onStill = { [weak self] in DispatchQueue.main.async { self?.stoodStill() } }
    }

    /// What the motors and screen should be doing right now.
    var mode: MotorMode { phase == .playing || (teaching != nil && phase == .waiting) ? .watch : phase == .waiting ? .free : .pose }

    /// Starts watching Eilik for one action. The switch must be on, so that Eilik runs itself.
    func teach(_ action: String) {
        guard eilikActions.contains(action) else { return }
        guard on else { onTeach?("Turn on the switch above first.", false, recognizer.taughtCounts); return }
        guard teaching == nil else { return }
        guard phase == .waiting || phase == .playing else { onTeach?("Wait a moment, Eilik is busy joining.", false, recognizer.taughtCounts); return }
        teaching = (action, ProcessInfo.processInfo.systemUptime + teachTime, [])
        onTeach?("Watching Eilik for \(Int(teachTime)) seconds…", true, recognizer.taughtCounts)
    }

    func forget() { teaching = nil; recognizer.forget(); onTeach?("Forgot everything it was taught.", false, recognizer.taughtCounts) }
    /// Tells the page what has been taught so far.
    func report() { onTeach?("", teaching != nil, recognizer.taughtCounts) }

    private func finishTeaching() {
        guard let t = teaching, ProcessInfo.processInfo.systemUptime >= t.until else { return }
        teaching = nil
        recognizer.teach(t.action, t.looks)
        let n = t.looks.count
        onTeach?(n == 0 ? "Saw no face. Is Eilik awake and connected?" : "Learned \(n) \(n == 1 ? "picture" : "pictures") for \(t.action).", false, recognizer.taughtCounts)
    }

    func start() {
        guard !on else { return }
        on = true; ready = false; failed = 0; stuck = 0; go(.waiting, "Learning Eilik's faces…")
        heartbeat = .scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.beat() }
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            // Without any known face Eilik's player still joins, walks, and shows Eilik's real screen. It just can't tell a dance from a nap yet.
            _ = recognizer.load()
            DispatchQueue.main.async { [self] in
                guard on else { return }                // switched off again meanwhile
                ready = true
                if phase == .waiting { go(.waiting, "Waiting for Minecraft. Open a world with the Eilik player mod.") }
            }
        }
    }

    func stop(_ why: String = "") {
        guard on else { return }
        on = false; heartbeat?.invalidate(); lastNews = nil; phase = .waiting
        if teaching != nil { teaching = nil; onTeach?("", false, recognizer.taughtCounts) }
        player.leave()
        onChange?(false, .waiting, why)
    }

    private func go(_ p: Phase, _ message: String) { phase = p; said = message; onChange?(true, p, message) }

    private func beat() {
        finishTeaching()
        guard on, ready else { return }
        let now = ProcessInfo.processInfo.systemUptime
        switch phase {
        case .waiting: player.update(action: "walk", swing: false, head: 0, body: 0, screen: nil)        // the player joins when this works
        case .joining:
            player.update(action: "walk", swing: false, head: 0, body: 0, screen: nil)
            if now - joinedAt >= calmTime { decider = Decider(); lastNews = nil; stuck = 0; lastLook = now; go(.playing, "Eilik is playing") }
        case .scared: lastNews?() ?? player.update(action: "walk", swing: false, head: 0, body: 0, screen: nil)
        case .playing: if now - lastLook > 0.9 { if let lastNews { lastNews() } else { player.update(action: "walk", swing: false, head: 0, body: 0, screen: nil) } }
        }
    }

    private func answered(_ message: String) {
        guard on, ready else { return }
        if player.joined {
            failed = 0
            if phase == .waiting { joinedAt = ProcessInfo.processInfo.systemUptime; go(.joining, "Eilik is joining your world. Holding still for a moment.") }
            else if phase == .playing, player.scared { scaredAt = ProcessInfo.processInfo.systemUptime; go(.scared, "Eilik is scared!") }
            else if phase == .scared, player.scared { scaredAt = ProcessInfo.processInfo.systemUptime }
            else if phase == .scared { if ProcessInfo.processInfo.systemUptime - scaredAt > 1.5 { stuck = 0; lastLook = ProcessInfo.processInfo.systemUptime; go(.playing, message) } }
            else if phase == .playing, case let m = stiff ? stiffText : message, m != said { go(.playing, m) }
        } else {
            failed += 1
            // One missed answer is nothing. After a few, the world is gone and Eilik is left alone again.
            if phase == .waiting || failed >= 4 { if phase != .waiting || message != said { go(.waiting, message) } }
        }
    }

    private func saw(_ pos: [Int], _ fb: [UInt8], _ found: String?) {
        guard on, phase == .playing else { return }
        let (seen, moved) = decider.see(found, pos), action = stiff ? "walk" : seen, swing = moved && !stiff, head = Double(pos[3] - 1500) / 200, body = Double(pos[2] - 1500) / 150
        lastLook = ProcessInfo.processInfo.systemUptime; lastScreen = Data(fb)
        lastNews = { [weak self] in self?.player.update(action: action, swing: false, head: head, body: body, screen: Data(fb)) }
        onLook?(pos, fb, action)
        player.update(action: action, swing: swing, head: head, body: body, screen: Data(fb))
    }

    private func stoodStill() {
        guard on, phase == .playing else { return }
        stuck += 1
        guard stiff, let dots = lastScreen else { return }
        lastNews = { [weak self] in self?.player.update(action: "walk", swing: false, head: 0, body: 0, screen: dots) }
    }
}
