// Eilik Playroom: a small Mac app that shows web/index.html and talks to Eilik over USB.
// Protocol facts: https://eiliksdk.com/protocol/ (community reverse engineering, unofficial).
import AppKit
import WebKit
import UniformTypeIdentifiers
import IOKit
import IOKit.serial

// MARK: - Protocol

/// The ONLY commands this app can send. Others in Eilik's table flash firmware or
/// format its SD card, so they must never be added here.
enum Cmd: UInt8 {
    case ping = 0x01
    case readServos = 0xA1
    case writeServos = 0xA2
    case readDisplay = 0xA3
    case writeDisplay = 0xA4
    case releaseDisplay = 0xA6   // only ever sent with the value 0
}

func packet(_ cmd: Cmd, _ data: [UInt8] = []) -> [UInt8] {
    let len = data.count + 4
    var p: [UInt8] = [0xAA, 0xAA, 0xAA, UInt8(len & 255), UInt8(len >> 8), cmd.rawValue] + data
    p.append(checksum(p[3...]))
    return p
}

func checksum(_ bytes: ArraySlice<UInt8>) -> UInt8 {
    255 - UInt8(bytes.reduce(0) { $0 + Int($1) } % 256)
}

/// Works out from Eilik's own status answer why it can't be used, or nil when all is well. Only reads.
/// Answer: chip 12 bytes, then model, firmware and boot version (4 bytes each), then a status byte.
/// The boot version is 0 in normal use, so any other number means update mode.
func whyStuck(_ p: [UInt8]) -> String? {
    guard p.count >= 25 else { return "Eilik gave an answer this app doesn't understand. Switch it off and on, then try again." }
    let num = { (i: Int) in Int(p[i]) | Int(p[i + 1]) << 8 | Int(p[i + 2]) << 16 | Int(p[i + 3]) << 24 }
    let status = p[24]
    guard num(12) == 0x1925B else { return "This is a different robot model. Eilik Playroom only works with Eilik." }
    if num(20) != 0 {
        let fix = "To fix it, keep Eilik plugged in, quit this app and RobotStudio, then run a normal online update in the EnergizeLab app."
        switch status {
        case 2...4: return "Eilik is in update mode and still checking its memory card. Wait a minute, then connect again."
        case 5: return "Eilik is stuck in update mode, and it reports a problem with its memory card. Open the EnergizeLab app and see what it says. Formatting the card erases it, so ask EnergizeLab support first."
        case 0xFF: return "Eilik is stuck in update mode. Its memory card is fine. " + fix
        default: return "Eilik is stuck in update mode (code \(status)). " + fix
        }
    }
    switch status {
    case 6...8: return "Eilik is still checking its memory card. Wait a minute, then connect again."
    case 9: return "Eilik reports a problem with its memory card. Open the EnergizeLab app and see what it says. Formatting the card erases it, so ask EnergizeLab support first."
    default: return nil
    }
}

/// Motor order: right arm, left arm, body, head. The true mechanical limits are unknown, so these are cautious.
let limits: [ClosedRange<Int>] = [1150...1850, 1150...1850, 1350...1650, 1300...1700]
let maxStep = 260            // per motor packet
let motorInterval = 0.1      // seconds between motor packets

/// pose: move to the given positions. tune: small quick arm steps. game: the arms follow the player's hands.
/// watch: Eilik runs itself and the app only looks.
enum MotorMode: String { case pose, tune, game, watch }

struct LinkError: Error { let text: String; init(_ t: String) { text = t } }

// MARK: - Serial link

final class Link {
    private let queue = DispatchQueue(label: "eilik.serial")
    private let lock = NSLock()
    private var pending: (fb: [UInt8], pos: [Int], mode: MotorMode)?
    private var draining = false
    // Everything below is touched only on `queue`.
    private var fd: Int32 = -1
    private var rx: [UInt8] = []
    private var lastFB: [UInt8] = []
    private var current = [1500, 1500, 1500, 1500]
    private var motorsOK = false
    private var lastMotor = 0.0
    private var misses = 0, lastShown = 0.0, lastHold = 0.0
    // Motor music sends small arm steps often. After `tuneLimit` seconds of it the motors get a rest,
    // whatever the page asks for.
    var tuneLimit = 90.0, tuneRest = 30.0
    private var tuneUsed = 0.0, restUntil = 0.0

    /// Where the motors really are, reported while a game is on.
    var onArms: (([Int]) -> Void)?
    /// Motor positions and screen, reported while Eilik runs itself.
    var onLook: (([Int], [UInt8]) -> Void)?
    /// The screen hasn't changed for a while, or it just did.
    var onStill: (() -> Void)?, onMoved: (() -> Void)?
    var lookGap = 0.5, stillLimit = 50, restTime = 10.0
    private var still = 0, lastSeen: [UInt8] = [], nextLook = 0.0
    private var watching = false
    var onState: ((_ state: String, _ message: String) -> Void)?

    func connect(_ path: String) {
        queue.async { [self] in
            closePort()
            do { try open(path) } catch {
                closePort()
                onState?("off", (error as? LinkError)?.text ?? "\(error)")
            }
        }
    }

    func disconnect(wait: Bool = false) {
        let work = { [self] in
            guard fd >= 0 else { return }
            goHome()
            closePort()
            onState?("off", "")
        }
        if wait { queue.sync(execute: work) } else { queue.async(execute: work) }
    }

    /// Keeps only the newest frame, so a slow robot never builds up a backlog.
    func submit(fb: [UInt8], pos: [Int], mode: MotorMode = .pose) {
        guard fb.count == 1024, pos.count == 4 else { return }
        lock.lock()
        pending = (fb, pos, mode)
        let start = !draining
        draining = true
        lock.unlock()
        if start { queue.async { self.drain() } }
    }

    private func drain() {
        while true {
            lock.lock()
            let next = pending
            pending = nil
            if next == nil { draining = false }
            lock.unlock()
            guard let next else { return }
            guard fd >= 0 else { continue }
            do {
                if next.mode == .watch { try look(); continue }          // paced inside
                if watching {               // taking control back: start from where the arms really are, slowly
                    watching = false; lastFB = []
                    if let now = try readMotors(), now.allSatisfy({ $0 > 0 }) { current = now }
                }
                // Eilik's own system still reacts, for example when it is lifted up, and draws over the app's face.
                // Sending it again even when nothing changed takes the screen back at once.
                let now = ProcessInfo.processInfo.systemUptime
                if next.fb != lastFB || now - lastShown > 0.12 {
                    lastShown = now
                    if try request(.writeDisplay, next.fb) != nil { lastFB = next.fb }
                }
                if next.mode == .game { try followHands() } else { try moveMotors(toward: next.pos, tune: next.mode == .tune) }
            } catch {
                closePort()
                onState?("off", (error as? LinkError)?.text ?? "Eilik was unplugged.")
            }
        }
    }

    private func moveMotors(toward target: [Int], tune: Bool = false) throws {
        let now = ProcessInfo.processInfo.systemUptime
        var interval = motorInterval, maxStep = maxStep
        if tune {
            if tuneUsed >= tuneLimit { tuneUsed = 0; restUntil = now + tuneRest }
            if now < restUntil { return }
            interval = 0.035; maxStep = 120
        }
        guard motorsOK, now - lastMotor >= interval else { return }
        // Moving time adds up; time spent still takes it away again.
        let gap = now - lastMotor
        if tune && gap < 0.5 { tuneUsed += gap } else { tuneUsed = max(0, tuneUsed - gap) }
        var next = current
        for i in 0..<4 {
            // Eilik rests its arms beyond these limits. From there they come back in the same small steps.
            let goal = min(max(target[i], limits[i].lowerBound), limits[i].upperBound)
            next[i] = current[i] + min(max(goal - current[i], -maxStep), maxStep)
        }
        if next == current {
            // Holding still: see whether Eilik moved itself, and bring it back in small steps.
            guard !tune, now - lastHold > 0.3 else { return }
            lastHold = now
            guard let real = try readMotors(), real.allSatisfy({ $0 > 0 }) else { return }
            if (0..<4).contains(where: { abs(real[$0] - current[$0]) > 100 }) { current = real; return }
        }
        var data: [UInt8] = [4]
        for i in 0..<4 { data += [UInt8(i + 1), UInt8(next[i] & 255), UInt8(next[i] >> 8)] }
        lastMotor = now
        defer { if !tune { lastMotor = ProcessInfo.processInfo.systemUptime } }      // the pause counts from Eilik's answer
        if try request(.writeServos, data) != nil { current = next }
    }

    private func readMotors() throws -> [Int]? {
        guard let r = try request(.readServos), r.count >= 13 else { return nil }
        // payload: count, then (id, low, high) for each motor
        var read = [0, 0, 0, 0]
        for i in 0..<4 {
            let id = Int(r[1 + i * 3])
            if (1...4).contains(id) { read[id - 1] = Int(r[2 + i * 3]) | Int(r[3 + i * 3]) << 8 }
        }
        return read
    }

    /// There is no known command that switches the motors off. Instead, an arm that is pushed away from its
    /// target gets its new place as the target, so it gives way. The body and head stay as they are.
    /// Hands Eilik back to its own system once, then only reads.
    private func look() throws {
        let now = ProcessInfo.processInfo.systemUptime
        if !watching { _ = try request(.releaseDisplay, [0]); watching = true; still = 0; lastSeen = []; nextLook = now + 1; return }
        guard now >= nextLook else { return }
        nextLook = now + lookGap
        let pos = try readMotors(), r = try request(.readDisplay)
        // Looking holds Eilik on its current face, so it is let go again after every look.
        _ = try request(.releaseDisplay, [0])
        guard let pos, let r, r.count == 1025 else { return }
        let fb = Array(r[1...])
        if fb == lastSeen {
            still += 1
            if still == stillLimit { still = 0; nextLook = now + restTime; onStill?() }     // maybe held anyway: leave it alone for a while
        } else { still = 0; lastSeen = fb; onMoved?() }
        onLook?(pos, fb)
    }

    private func followHands() throws {
        let now = ProcessInfo.processInfo.systemUptime
        guard motorsOK, now - lastMotor >= 0.035 else { return }
        lastMotor = now
        guard let read = try readMotors() else { return }
        guard read.allSatisfy({ $0 > 0 }) else {
            motorsOK = false
            onState?("on", "Eilik's motors stopped answering. Switch Eilik off and on with its power switch, then reconnect.")
            return
        }
        onArms?(read)
        var data: [UInt8] = []
        for i in 0..<2 where abs(read[i] - current[i]) > 25 {      // resting arms wander by about 15
            current[i] = read[i]
            // Past the limit the hand is on its own: nothing pushes back.
            if limits[i].contains(read[i]) { data += [UInt8(i + 1), UInt8(read[i] & 255), UInt8(read[i] >> 8)] }
        }
        if !data.isEmpty { _ = try request(.writeServos, [UInt8(data.count / 3)] + data) }
    }

    private func goHome() {
        if watching { _ = try? request(.releaseDisplay, [0]); return }     // only let go: Eilik moves itself
        for _ in 0..<4 {
            usleep(110_000)         // also before the first step: a normal move may have just been sent
            lastMotor = 0
            guard (try? moveMotors(toward: [1500, 1500, 1500, 1500])) != nil else { return }
        }
        _ = try? request(.releaseDisplay, [0])
    }

    private func open(_ path: String) throws {
        fd = Darwin.open(path, O_RDWR | O_NOCTTY)
        guard fd >= 0 else {
            throw LinkError("Couldn't open the USB port. Close RobotStudio and EnergizeLab, then try again.")
        }
        guard ioctl(fd, UInt(TIOCEXCL)) == 0 else { throw LinkError("Another app is using Eilik.") }
        var tty = termios()
        tcgetattr(fd, &tty)
        cfmakeraw(&tty)
        tty.c_cflag |= tcflag_t(CLOCAL | CREAD | CS8)
        tty.c_cflag &= ~tcflag_t(PARENB | CSTOPB | HUPCL)
        withUnsafeMutableBytes(of: &tty.c_cc) { $0[Int(VMIN)] = 0; $0[Int(VTIME)] = 1 }
        tcsetattr(fd, TCSANOW, &tty)
        var speed: speed_t = 125_000
        _ = ioctl(fd, 0x8008_5402, &speed)   // IOSSIOSPEED; USB ignores the rate, so failure is harmless
        tcflush(fd, TCIOFLUSH)
        rx = []; lastFB = []; misses = 0; lastMotor = 0; watching = false

        // Nothing else is sent until the device has answered like an Eilik.
        guard let info = try request(.ping) else {
            throw LinkError("That USB device didn't answer like Eilik. Switch Eilik on, and close RobotStudio and EnergizeLab.")
        }
        if let problem = whyStuck(info) { throw LinkError(problem) }     // nothing more is sent to a stuck Eilik
        motorsOK = false
        if let read = try readMotors() {
            motorsOK = read.allSatisfy { $0 > 0 }
            if motorsOK { current = read }
        }
        onState?("on", motorsOK ? "" : "The face works, but Eilik's motors aren't answering. Switch Eilik off and on with its power switch, then reconnect.")
    }

    private func closePort() {
        if fd >= 0 { Darwin.close(fd) }
        fd = -1
    }

    /// Sends one command and waits for its answer. Overlapping commands crash the robot, so nothing skips the wait.
    /// Returns the reply payload, or nil when no answer came.
    private func request(_ cmd: Cmd, _ data: [UInt8] = []) throws -> [UInt8]? {
        let p = packet(cmd, data)
        var sent = 0
        while sent < p.count {
            let n = p[sent...].withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
            if n < 0 && (errno == EINTR || errno == EAGAIN) { continue }
            guard n > 0 else { throw LinkError("Eilik was unplugged.") }
            sent += n
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.6
        var buf = [UInt8](repeating: 0, count: 2048)
        while ProcessInfo.processInfo.systemUptime < deadline {
            while let (echo, payload) = nextFrame() {
                if echo == cmd.rawValue { misses = 0; return payload }
            }
            let n = Darwin.read(fd, &buf, buf.count)
            if n < 0 && errno != EINTR && errno != EAGAIN { throw LinkError("Eilik was unplugged.") }
            if n > 0 { rx += buf[0..<n] }
        }
        misses += 1
        rx = []
        if misses >= 3 { throw LinkError("Eilik stopped answering. Click Connect Eilik, and the app will check why.") }
        return nil
    }

    private func nextFrame() -> (UInt8, [UInt8])? {
        while rx.count >= 7 {
            guard rx[0] == 0xAA, rx[1] == 0xAA, rx[2] == 0xAA else { rx.removeFirst(); continue }
            let len = Int(rx[3]) | Int(rx[4]) << 8
            guard (4...2100).contains(len) else { rx.removeFirst(); continue }
            guard rx.count >= len + 3 else { return nil }
            guard checksum(rx[3..<(len + 2)]) == rx[len + 2] else { rx.removeFirst(); continue }
            let frame = (rx[5], Array(rx[6..<(len + 2)]))
            rx.removeFirst(len + 3)
            return frame
        }
        return nil
    }
}

// MARK: - Finding the robot

/// Lists USB serial ports without opening any. Prusa printers are left out: opening their port can disturb a print.
func findPorts() -> [[String: String]] {
    var it: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kIOSerialBSDServiceValue), &it) == KERN_SUCCESS else { return [] }
    defer { IOObjectRelease(it) }
    var out: [[String: String]] = []
    while case let s = IOIteratorNext(it), s != 0 {
        defer { IOObjectRelease(s) }
        guard let path = IORegistryEntryCreateCFProperty(s, kIOCalloutDeviceKey as CFString, nil, 0)?.takeRetainedValue() as? String,
              path.contains("usbmodem") else { continue }
        func up(_ k: String) -> Any? {
            IORegistryEntrySearchCFProperty(s, kIOServicePlane, k as CFString, nil,
                                            IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents))
        }
        let name = up("USB Product Name") as? String ?? "USB device"
        let vendor = up("USB Vendor Name") as? String ?? ""
        if up("idVendor") as? Int == 0x2C99 || (name + vendor).lowercased().contains("prusa") { continue }
        // Eilik's USB chip. Other gadgets can use the same one, so connect() still checks that Eilik answers.
        let likely = up("idVendor") as? Int == 0x28E9 && up("idProduct") as? Int == 0x018A
        out.append(["path": path, "name": likely ? "Eilik" : name])
    }
    return out
}

// MARK: - App

final class App: NSObject, NSApplicationDelegate, WKScriptMessageHandler, WKUIDelegate {
    var window: NSWindow!
    var web: WKWebView!
    let link = Link()
    let agents = AgentServer()
    let recognizer = Recognizer(), player = EilikPlayer()
    var decider = Decider(), playing = false, lastNews: (() -> Void)?, lastLook = 0.0, heartbeat: Timer?, stuckCount = 0

    /// Eilik's own actions become its Minecraft player's actions.
    func startPlaying() {
        guard !playing else { return }
        playing = true; decider = Decider(); lastNews = nil; stuckCount = 0
        // Eilik is only looked at now and then, so its player is kept in the world in between.
        heartbeat = .scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, self.playing, ProcessInfo.processInfo.systemUptime - self.lastLook > 0.9 else { return }
            self.lastNews?()
        }
        tell(["t": "play", "on": true, "message": "Learning Eilik's faces…"])
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let ok = recognizer.count > 0 || recognizer.load()
            DispatchQueue.main.async { [self] in
                guard playing else { return }           // switched off again meanwhile
                guard ok else { playing = false; heartbeat?.invalidate(); return tell(["t": "play", "on": false, "message": "Install the official EnergizeLab app in Applications first. Eilik's faces are recognized with it."]) }
                tell(["t": "play", "on": true, "message": "Waiting for Minecraft. Open a world with the Eilik player mod."])
            }
        }
    }
    func stopPlaying() { guard playing else { return }; playing = false; heartbeat?.invalidate(); lastNews = nil; player.leave(); tell(["t": "play", "on": false, "message": ""]) }
    var activity: NSObjectProtocol?
    var webTest: String?   // a song path; see --webtest below
    lazy var saveFile = webTest != nil || agentTestPort != nil ? FileManager.default.temporaryDirectory.appendingPathComponent("eilik-webtest-\(getpid()).json") : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Eilik Playroom/moods.json")

    func applicationDidFinishLaunching(_ n: Notification) {
        buildMenu()
        let config = WKWebViewConfiguration()
        config.userContentController.add(self, name: "eilik")
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.inactiveSchedulingPolicy = .none   // keep animating behind other windows
        web = WKWebView(frame: .zero, configuration: config)
        web.uiDelegate = self
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 760),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Eilik Playroom"
        window.minSize = NSSize(width: 900, height: 660)
        window.isReleasedWhenClosed = false
        window.contentView = web
        window.center()
        if webTest == nil && agentTestPort == nil {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        link.onState = { [weak self] state, message in
            DispatchQueue.main.async {
                guard let self else { return }
                if state == "on", self.activity == nil {
                    self.activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Animating Eilik")
                } else if state == "off", let a = self.activity {
                    ProcessInfo.processInfo.endActivity(a); self.activity = nil
                }
                self.tell(["t": "state", "state": state, "message": message])
            }
        }
        link.onArms = { [weak self] p in DispatchQueue.main.async { self?.tell(["t": "arms", "pos": p]) } }
        player.onState = { [weak self] m in guard let self, self.playing else { return }; self.tell(["t": "play", "on": true, "message": m]) }
        link.onLook = { [weak self] pos, fb in
            guard let self else { return }
            let found = self.recognizer.action(fb)
            DispatchQueue.main.async {
                guard self.playing else { return }
                let (action, swing) = self.decider.see(found, pos)
                self.tell(["t": "look", "pos": pos, "fb": Data(fb).base64EncodedString(), "action": action])
                let head = Double(pos[3] - 1500) / 200, body = Double(pos[2] - 1500) / 150
                self.lastLook = ProcessInfo.processInfo.systemUptime
                self.lastNews = { [weak self] in self?.player.update(action: action, swing: false, head: head, body: body, screen: Data(fb)) }
                self.player.update(action: action, swing: swing, head: head, body: body, screen: Data(fb))
            }
        }
        link.onMoved = { [weak self] in DispatchQueue.main.async { self?.stuckCount = 0 } }
        link.onStill = { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.playing else { return }
                self.stuckCount += 1
                guard self.stuckCount >= 3 else { return }
                self.stopPlaying()
                self.tell(["t": "play", "on": false, "message": "Stopped, because Eilik has shown the same face for over a minute. If it stays like that, unplug it and plug it in again."])
            }
        }
        agents.onState = { [weak self] on, message in DispatchQueue.main.async { self?.tell(["t": "agents", "on": on, "message": message]) } }
        agents.handle = { [weak self] path, body, reply in
            guard let self else { return reply(#"{"error":"closing"}"#) }
            self.web.callAsyncJavaScript("return JSON.stringify(agent(path,body))", arguments: ["path": path, "body": body], in: nil, in: .page) { r in
                if case .success(let v) = r, let s = v as? String { reply(s) } else { reply(#"{"error":"the app couldn't do that"}"#) }
            }
        }
        let page = Bundle.main.resourceURL!.appendingPathComponent("web/index.html")
        web.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ n: Notification) { stopPlaying(); link.onState = nil; link.disconnect(wait: true) }

    func tell(_ o: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: o), let s = String(data: d, encoding: .utf8) else { return }
        web.evaluateJavaScript("fromMac(\(s))", completionHandler: nil)
    }

    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        guard let b = m.body as? [String: Any], let t = b["t"] as? String else { return }
        switch t {
        case "ready":
            let saved = (try? String(contentsOf: saveFile, encoding: .utf8)) ?? ""
            tell(["t": "load", "json": saved])
            tell(["t": "app", "path": Bundle.main.executablePath ?? ""])
            tell(["t": "ports", "ports": findPorts()])
            if agentTestPort != nil { tell(["t": "agentsOn"]) }
            if let song = webTest { runWebTest(song) }
        case "addSongs": addSongs()
        case "song":
            if let p = b["path"] as? String, let id = b["id"] as? Int { sendSong(p, id) }
        case "scan": tell(["t": "ports", "ports": findPorts()])
        case "connect":
            // Only connect to a port that the filtered list contains right now.
            if let p = b["path"] as? String, findPorts().contains(where: { $0["path"] == p }) { link.connect(p) }
            else { tell(["t": "state", "state": "off", "message": "Eilik was unplugged."]) }
        case "agents":
            if b["on"] as? Bool == true { agents.start(port: agentTestPort ?? agentPort) } else { agents.stop(); tell(["t": "agents", "on": false, "message": ""]) }
        case "play": if b["on"] as? Bool == true { startPlaying() } else { stopPlaying() }
        case "copy":
            guard let s = b["text"] as? String else { return }
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string)
        case "disconnect": link.disconnect()
        case "frame":
            if let s = b["fb"] as? String, let d = Data(base64Encoded: s), let p = b["pos"] as? [Int] { link.submit(fb: [UInt8](d), pos: p, mode: MotorMode(rawValue: b["mode"] as? String ?? "") ?? .pose) }
        case "save":
            guard let j = b["json"] as? String else { return }
            do {
                try FileManager.default.createDirectory(at: saveFile.deletingLastPathComponent(), withIntermediateDirectories: true)
                try j.write(to: saveFile, atomically: true, encoding: .utf8)
            } catch { tell(["t": "toast", "message": "Couldn't save your moods: \(error.localizedDescription)"]) }
        default: break
        }
    }

    func webView(_ w: WKWebView, runOpenPanelWith p: WKOpenPanelParameters, initiatedByFrame f: WKFrameInfo, completionHandler done: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.beginSheetModal(for: window) { done($0 == .OK ? panel.urls : nil) }
    }

    func addSongs() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.beginSheetModal(for: window) { [self] in
            guard $0 == .OK else { return }
            tell(["t": "songs", "songs": panel.urls.map { ["name": $0.deletingPathExtension().lastPathComponent, "path": $0.path] }])
        }
    }

    /// Hands a song's bytes to the page. Only audio files are ever read.
    func sendSong(_ path: String, _ id: Int) {
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let url = URL(fileURLWithPath: path)
            var reply: [String: Any] = ["t": "songData", "id": id]
            let info = try? url.resourceValues(forKeys: [.contentTypeKey, .fileSizeKey])
            if info?.contentType?.conforms(to: .audio) != true { reply["error"] = "That song was moved or can't be read." }
            else if (info?.fileSize ?? 0) > 80_000_000 { reply["error"] = "That song is too big. Try one under 80 MB." }
            else if let d = try? Data(contentsOf: url) { reply["data"] = d.base64EncodedString() }
            else { reply["error"] = "That song was moved or can't be read." }
            DispatchQueue.main.async { self.tell(reply) }
        }
    }

    /// Plays a song silently in the real web view, prints what happened, then quits.
    func runWebTest(_ song: String) {
        tell(["t": "songs", "songs": [["name": "Test", "path": song]]])
        web.evaluateJavaScript("sound.volume=0;playSong(0)", completionHandler: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [self] in
            web.callAsyncJavaScript("return JSON.stringify({playing:!!song.node,at:+songTime().toFixed(1),length:+(song.buffer?.duration||0).toFixed(1),beats:song.beats?.length,bpm:song.bpm,moving:pose.some(v=>Math.abs(v)>.05),toast:$('toast').textContent})", arguments: [:], in: nil, in: .page) { r in
                print(r); fflush(stdout)
                try? FileManager.default.removeItem(at: self.saveFile)
                exit(0)
            }
        }
    }

    func buildMenu() {
        let bar = NSMenu()
        func add(_ title: String, _ items: [(String, Selector, String)]) {
            let i = NSMenuItem(), m = NSMenu(title: title)
            items.forEach { m.addItem(withTitle: $0.0, action: $0.1, keyEquivalent: $0.2) }
            i.submenu = m; bar.addItem(i)
        }
        add("Eilik Playroom", [("Hide", #selector(NSApplication.hide(_:)), "h"), ("Quit Eilik Playroom", #selector(NSApplication.terminate(_:)), "q")])
        add("Edit", [("Undo", Selector(("undo:")), "z"), ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
                     ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")])
        add("Window", [("Minimize", #selector(NSWindow.miniaturize(_:)), "m"), ("Close", #selector(NSWindow.performClose(_:)), "w")])
        NSApp.mainMenu = bar
    }
}

// MARK: - Icon and self-test modes (used by build.sh and test/)

func writeIcon(_ path: String) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ c: NSColor) {
        c.setFill(); NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r).fill()
    }
    box(100, 100, 824, 824, 186, NSColor(red: 1, green: 0.79, blue: 0.30, alpha: 1))
    box(200, 270, 624, 484, 210, .white)
    box(256, 350, 512, 324, 130, NSColor(red: 0.06, green: 0.09, blue: 0.15, alpha: 1))
    let eye = NSColor(red: 0.45, green: 0.90, blue: 1, alpha: 1)
    box(352, 430, 96, 164, 48, eye); box(576, 430, 96, 164, 48, eye)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
}

let args = CommandLine.arguments
var agentTestPort: UInt16?
if args.count == 3, args[1] == "--icon" { writeIcon(args[2]); exit(0) }
if args.count == 3, args[1] == "--selftest" {
    let link = Link()
    link.onState = { print("state \($0) \($1)"); fflush(stdout) }
    link.connect(args[2])
    for i in 0..<120 {
        // Deliberately asks for impossible positions: the link has to clamp them.
        let wild = i % 20 < 10 ? [5000, -900, 9999, 0] : [0, 9000, 0, 9999]
        link.submit(fb: [UInt8](repeating: UInt8(i), count: 1024), pos: wild)
        usleep(33_000)
    }
    link.disconnect(wait: true)
    exit(0)
}

if args.count == 4, args[1] == "--watchtest" {
    // Pretend Eilik on args[2], pretend Minecraft on port args[3]: the whole chain without a window.
    let link = Link(), rec = Recognizer(), player = EilikPlayer(port: UInt16(args[3])!)
    // Like the real app: faces are learned while Eilik is already being watched, here again and again.
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) {
        for i in 0..<4 { let ok = rec.load(); if i == 3 { print("learned \(rec.count) pictures: \(ok)"); fflush(stdout) } }
    }
    var dec = Decider(), said = ""
    player.onState = { if $0 != said { said = $0; print("player: \($0)"); fflush(stdout) } }
    link.onLook = { pos, fb in
        let found = rec.action(fb)
        DispatchQueue.main.async { let (a, s) = dec.see(found, pos); player.update(action: a, swing: s, head: Double(pos[3] - 1500) / 200, body: Double(pos[2] - 1500) / 150, screen: Data(fb)) }
    }
    link.connect(args[2])
    link.stillLimit = 6; link.restTime = 2
    var stills = 0; link.onStill = { stills += 1 }
    let t = Timer.scheduledTimer(withTimeInterval: 0.04, repeats: true) { _ in link.submit(fb: [UInt8](repeating: 255, count: 1024), pos: [0, 9999, 0, 0], mode: .watch) }
    RunLoop.main.run(until: Date().addingTimeInterval(24)); t.invalidate()
    print("still \(stills)")
    link.disconnect(wait: true)
    exit(0)
}
if args.count == 3, args[1] == "--gametest" {
    let link = Link()
    var reports = 0
    link.onArms = { _ in reports += 1 }
    link.connect(args[2])
    for i in 0..<120 { link.submit(fb: [UInt8](repeating: UInt8(i), count: 1024), pos: [5000, 0, 5000, 0], mode: .game); usleep(40_000) }
    link.disconnect(wait: true)
    print("reports \(reports)")
    exit(0)
}
if args.count == 3, args[1] == "--holdtest" {
    let link = Link()
    link.connect(args[2])
    for _ in 0..<200 { link.submit(fb: [UInt8](repeating: 0x3C, count: 1024), pos: [1400, 1600, 1500, 1500]); usleep(40_000) }     // one face, one pose
    link.disconnect(wait: true)
    exit(0)
}
if args.count == 3, args[1] == "--tunetest" {
    let link = Link()
    link.tuneLimit = 2; link.tuneRest = 1.5
    link.onState = { print("state \($0) \($1)"); fflush(stdout) }
    link.connect(args[2])
    for i in 0..<300 {
        // Asks for far bigger steps than allowed, at 100 a second.
        let up = i % 40 < 20
        link.submit(fb: [UInt8](repeating: UInt8(i / 10), count: 1024), pos: [up ? 5000 : 0, up ? 0 : 5000, 1500, 1500], mode: .tune)
        usleep(15_000)
    }
    link.disconnect(wait: true)
    exit(0)
}
if args.count >= 2, args[1] == "--mcp" { runMCP(port: args.count == 3 ? UInt16(args[2]) ?? agentPort : agentPort) }

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
if args.count == 3, args[1] == "--webtest" { delegate.webTest = args[2] }
if args.count == 3, args[1] == "--agenttest" { agentTestPort = UInt16(args[2]) }     // no window, own port, own save file
app.setActivationPolicy(delegate.webTest == nil && agentTestPort == nil ? .regular : .accessory)
app.run()
