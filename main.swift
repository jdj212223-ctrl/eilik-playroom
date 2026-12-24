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

/// Motor order: right arm, left arm, body, head. The true mechanical limits are unknown, so these are cautious.
let limits: [ClosedRange<Int>] = [1150...1850, 1150...1850, 1350...1650, 1300...1700]
let maxStep = 260            // per motor packet
let motorInterval = 0.1      // seconds between motor packets

/// pose: move to the given positions. tune: small quick arm steps. game: the arms follow the player's hands.
enum MotorMode: String { case pose, tune, game }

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
    private var misses = 0
    // Motor music sends small arm steps often. After `tuneLimit` seconds of it the motors get a rest,
    // whatever the page asks for.
    var tuneLimit = 90.0, tuneRest = 30.0
    private var tuneUsed = 0.0, restUntil = 0.0

    /// Where the motors really are, reported while a game is on.
    var onArms: (([Int]) -> Void)?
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
                if next.fb != lastFB {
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
            let goal = min(max(target[i], limits[i].lowerBound), limits[i].upperBound)
            next[i] = current[i] + min(max(goal - current[i], -maxStep), maxStep)
            next[i] = min(max(next[i], limits[i].lowerBound), limits[i].upperBound)
        }
        guard next != current else { return }
        var data: [UInt8] = [4]
        for i in 0..<4 { data += [UInt8(i + 1), UInt8(next[i] & 255), UInt8(next[i] >> 8)] }
        lastMotor = now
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
        for _ in 0..<4 {
            lastMotor = 0
            guard (try? moveMotors(toward: [1500, 1500, 1500, 1500])) != nil else { return }
            usleep(100_000)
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
        rx = []; lastFB = []; misses = 0; lastMotor = 0

        // Nothing else is sent until the device has answered like an Eilik.
        guard try request(.ping) != nil else {
            throw LinkError("That USB device didn't answer like Eilik. Is Eilik switched on?")
        }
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
        if misses >= 3 { throw LinkError("Eilik stopped answering. Switch it off and on, then reconnect.") }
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
    let speaker = SpeakerInstaller(findPort: { findPorts().first { $0["name"] == "Eilik" }?["path"] })
    var waitingChip: String? { get { UserDefaults.standard.string(forKey: "speakerWaiting") } set { UserDefaults.standard.set(newValue, forKey: "speakerWaiting") } }
    var checkedChips: [String] { get { UserDefaults.standard.stringArray(forKey: "speakerChecked") ?? [] } set { UserDefaults.standard.set(newValue, forKey: "speakerChecked") } }
    var activity: NSObjectProtocol?
    var webTest: String?   // a song path; see --webtest below
    lazy var saveFile = webTest != nil ? FileManager.default.temporaryDirectory.appendingPathComponent("eilik-webtest-\(getpid()).json") : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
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
        if webTest == nil {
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
        let page = Bundle.main.resourceURL!.appendingPathComponent("web/index.html")
        web.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply {
        guard speaker.busy else { return .terminateNow }
        let a = NSAlert(); a.messageText = "Eilik is still busy"; a.informativeText = "Wait until the song has finished copying. Don't unplug Eilik."
        a.runModal()
        return .terminateCancel
    }
    func applicationWillTerminate(_ n: Notification) { link.onState = nil; link.disconnect(wait: true) }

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
            tell(["t": "ports", "ports": findPorts()])
            speakerState()
            if let song = webTest { runWebTest(song) }
        case "addSongs": addSongs()
        case "song":
            if let p = b["path"] as? String, let id = b["id"] as? Int { sendSong(p, id) }
        case "scan": tell(["t": "ports", "ports": findPorts()])
        case "connect":
            guard !speaker.busy else { return tell(["t": "state", "state": "off", "message": "Wait until the song has finished copying."]) }
            // Only connect to a port that the filtered list contains right now.
            if let p = b["path"] as? String, findPorts().contains(where: { $0["path"] == p }) { link.connect(p) }
            else { tell(["t": "state", "state": "off", "message": "Eilik was unplugged."]) }
        case "speaker": speakerAction(b)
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

    // MARK: Eilik's own speaker

    lazy var slots: [[String: Any]] = danceSongs.compactMap { d in Original(d.id).map { ["id": d.id, "label": d.label, "seconds": $0.seconds] } }

    /// step: "check" (never tried), "waiting" (needs a power switch), "ready"
    func speakerState(_ message: String = "", error: Bool = false) {
        let step = waitingChip != nil ? "waiting" : checkedChips.isEmpty ? "check" : "ready"
        tell(["t": "speaker", "step": step, "songs": slots, "message": message, "error": error, "busy": speaker.busy])
    }

    func confirm(_ title: String, _ text: String, _ button: String) -> Bool {
        let a = NSAlert()
        a.messageText = title; a.informativeText = text
        a.addButton(withTitle: "Cancel"); a.addButton(withTitle: button)
        return a.runModal() == .alertSecondButtonReturn
    }

    func speakerAction(_ b: [String: Any]) {
        guard !speaker.busy, let act = b["do"] as? String else { return }
        var job: ((SpeakerInstaller) throws -> Void)?, after = ""
        switch act {
        case "check":
            guard confirm("Run the safety check on Eilik?", "This restarts Eilik into update mode and writes nothing. You then switch Eilik off and on. If it doesn't wake up normally, you would need to repair it with an update in the official EnergizeLab app, and that hasn't been tested.\n\nMake sure Eilik is charged.", "Run Check") else { return }
            job = { s in let r = try s.safetyCheck(); DispatchQueue.main.sync { self.waitingChip = r.chip } }
            after = "Now switch Eilik off with its power switch, wait 5 seconds, and switch it on."
        case "awake":
            job = { s in
                let r = try s.isAwake(expecting: self.waitingChip)
                DispatchQueue.main.sync { self.checkedChips = Array(Set(self.checkedChips + [r.chip])); self.waitingChip = nil }
            }
            after = "Eilik is awake and working normally."
        case "put", "restore":
            guard waitingChip == nil, !checkedChips.isEmpty, let id = b["id"] as? String, let old = Original(id) else { return }
            var data = old.bytes, date = old.date
            if act == "put" {
                guard let s = b["pcm"] as? String, let pcm = Data(base64Encoded: s), !pcm.isEmpty else { return }
                data = old.replacingMusic(with: [UInt8](pcm))
                let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date())
                date = [c.year!, c.month!, c.day!, c.hour!, c.minute!, c.second!]
                guard confirm("Put this song on Eilik?", "It replaces one of Eilik's dance songs on its memory card. This is unofficial, and a failed copy could damage that song or the card. Keep Eilik plugged in until it finishes.", "Put on Eilik") else { return }
            } else {
                guard confirm("Put the original song back?", "This copies the song that came with your EnergizeLab app back to Eilik. Keep Eilik plugged in until it finishes.", "Put Back") else { return }
            }
            let checked = checkedChips
            job = { s in
                let chip = try s.isAwake(expecting: nil).chip
                guard checked.contains(chip) else { throw LinkError("This Eilik hasn't had the safety check yet.") }
                // Saved first, so a failure partway still asks for the power switch.
                DispatchQueue.main.sync { self.waitingChip = chip }
                let r = try s.write(id, data, date: date)
                DispatchQueue.main.sync { self.waitingChip = r.chip }
            }
            after = act == "put" ? "Your song is on Eilik. Switch Eilik off, wait 5 seconds, and switch it on." : "The original is back. Switch Eilik off, wait 5 seconds, and switch it on."
        default: return
        }
        guard let job else { return }
        link.disconnect(wait: true)
        let stayAwake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Copying a song to Eilik")
        speaker.progress = { text, part in DispatchQueue.main.async { self.tell(["t": "speakerProgress", "text": text, "part": part]) } }
        speaker.run(job) { problem in
            DispatchQueue.main.async {
                ProcessInfo.processInfo.endActivity(stayAwake)
                self.speakerState(problem ?? after, error: problem != nil)
            }
        }
        speakerState()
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
            web.callAsyncJavaScript("return JSON.stringify({playing:!!song.node,at:+songTime().toFixed(1),length:+(song.buffer?.duration||0).toFixed(1),beats:song.beats?.length,bpm:song.bpm,moving:pose.some(v=>Math.abs(v)>.05),toast:$('toast').textContent,slots:speaker.songs.length,clip:song.buffer?(await clipFor(speaker.songs[0].seconds,2)).length:0})", arguments: [:], in: nil, in: .page) { r in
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
if args.count == 3, args[1] == "--speakertest" {
    // Pretend Eilik only: a real robot's port is never a /dev/ttys path.
    guard args[2].hasPrefix("/dev/ttys") else { print("pretend Eilik only"); exit(2) }
    let s = SpeakerInstaller(findPort: { args[2] })
    s.blockPause = 0
    func step(_ name: String, _ job: @escaping (SpeakerInstaller) throws -> Void) {
        let done = DispatchSemaphore(value: 0)
        s.run(job) { print("\(name): \($0 ?? "ok")"); fflush(stdout); done.signal() }
        done.wait()
        usleep(400_000)      // the pretend Eilik gets switched off and on here
    }
    let o = Original("w/6/07/03/01")!
    let tone = (0..<(soundRate * 5)).flatMap { i -> [UInt8] in
        let v = UInt16(bitPattern: Int16(9000 * sin(Double(i) * 2 * .pi * 440 / Double(soundRate))))
        return [UInt8(v & 255), UInt8(v >> 8), UInt8(v & 255), UInt8(v >> 8)]
    }
    step("check") { _ = try $0.safetyCheck() }
    step("awake") { _ = try $0.isAwake(expecting: nil) }
    step("put") { _ = try $0.write(o.id, o.replacingMusic(with: tone), date: [2026, 12, 24, 12, 0, 0]) }
    step("awake") { _ = try $0.isAwake(expecting: nil) }
    step("restore") { _ = try $0.write(o.id, o.bytes, date: o.date) }
    step("awake") { _ = try $0.isAwake(expecting: nil) }
    exit(0)
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
if args.count == 3, args[1] == "--webtest" { delegate.webTest = args[2] }
app.setActivationPolicy(delegate.webTest == nil ? .regular : .accessory)
app.run()
