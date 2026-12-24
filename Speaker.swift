// Puts a song on Eilik's own speaker by replacing one of its built-in dance songs.
// The steps copy the official EnergizeLab updater, with one deliberate difference:
// the updater finishes by reinstalling the firmware. This never does. Eilik leaves update mode by being
// switched off and on, and the safety check proves that works before any file is written.
import Foundation

/// The only two update commands this app knows. 0x04 and 0x05 write firmware and 0x42 formats the
/// SD card: they must never be added.
private enum UpdateCmd: UInt8 { case enter = 0x02, content = 0x03 }

struct DanceSong { let id: String, label: String }
let danceSongs = [DanceSong(id: "w/6/07/03/01", label: "Dance song 3"), DanceSong(id: "w/6/07/04/01", label: "Dance song 4"),
                  DanceSong(id: "w/6/07/02/01", label: "Dance song 2")]
let soundRate = 16164
private let content = "/Applications/EnergizeLab.app/Contents/Frameworks/resource/EL/"

func bunzip(_ path: String) -> [UInt8]? {
    guard let packed = FileManager.default.contents(atPath: path), !packed.isEmpty else { return nil }
    var size = max(1 << 16, packed.count * 4)
    while size <= 64 << 20 {
        var out = [UInt8](repeating: 0, count: size), n = UInt32(size)
        let r = out.withUnsafeMutableBytes { o in
            packed.withUnsafeBytes { i in
                BZ2_bzBuffToBuffDecompress(o.bindMemory(to: CChar.self).baseAddress, &n,
                                           UnsafeMutablePointer(mutating: i.bindMemory(to: CChar.self).baseAddress), UInt32(packed.count), 0, 0)
            }
        }
        if r == BZ_OK { return Array(out[0..<Int(n)]) }
        guard r == BZ_OUTBUFF_FULL else { return nil }
        size *= 4
    }
    return nil
}

struct Original {
    let id: String, bytes: [UInt8], date: [Int], musicBytes: Int
    var seconds: Double { Double(musicBytes) / Double(soundRate * 4) }

    /// The official song from the EnergizeLab app, checked against that app's own list.
    init?(_ id: String) {
        guard danceSongs.contains(where: { $0.id == id }), let b = bunzip(content + "format_bz/" + id), b.count > 44, b.count % 512 == 0,
              let d = FileManager.default.contents(atPath: content + "firmware_info.json"),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let e = (j["resource"] as? [String: [String: Any]])?[id],
              e["file_size"] as? Int == b.count, let t = e["file_time"] as? String else { return nil }
        let parts = t.split(whereSeparator: { "/: ".contains($0) }).compactMap { Int($0) }
        let u32 = { (i: Int) in Int(b[i]) | Int(b[i + 1]) << 8 | Int(b[i + 2]) << 16 | Int(b[i + 3]) << 24 }
        guard parts.count == 6, Array(b[0..<4]) == Array("RIFF".utf8), Array(b[36..<40]) == Array("data".utf8),
              u32(24) == soundRate, b[22] == 2, b[34] == 16, u32(40) <= b.count - 44 else { return nil }
        self.id = id; bytes = b; date = parts; musicBytes = u32(40)
    }

    /// Same header and size as the original, with new music inside (silence fills any gap).
    func replacingMusic(with pcm: [UInt8]) -> [UInt8] {
        var b = bytes
        for i in 0..<musicBytes { b[44 + i] = i < pcm.count ? pcm[i] : 0 }
        return b
    }
}

final class SpeakerInstaller {
    struct Robot { let chip: String, firmware: Int, status: UInt8 }
    private let queue = DispatchQueue(label: "eilik.speaker")
    private var fd: Int32 = -1, rx: [UInt8] = []
    private let findPort: () -> String?
    var blockPause: useconds_t = 5_000              // the updater's own pace
    var progress: ((String, Double) -> Void)?
    private(set) var busy = false

    init(findPort: @escaping () -> String?) { self.findPort = findPort }

    /// Runs one job at a time off the main thread. `done` gets an error message or nil.
    func run(_ job: @escaping (SpeakerInstaller) throws -> Void, done: @escaping (String?) -> Void) {
        busy = true
        queue.async { [self] in
            var message: String?
            do { try job(self) } catch { message = (error as? LinkError)?.text ?? "\(error)" }
            close()
            busy = false
            done(message)
        }
    }

    // MARK: Jobs

    /// Goes into update mode and writes nothing.
    func safetyCheck() throws -> Robot {
        let robot = try identify()
        try enterUpdateMode(robot)
        return robot
    }

    /// True once Eilik is awake and answering normally, motors included. That is how update mode is told apart.
    func isAwake(expecting chip: String?) throws -> Robot {
        let robot = try identify()
        if let chip, chip != robot.chip { throw LinkError("This is a different Eilik from the one that was checked.") }
        guard let r = try ask([0xA1], wait: 1.5), r.count >= 20, r[5] == 0xA1 else {
            throw LinkError("Eilik is still in update mode. Switch it off with its power switch, wait 5 seconds, and switch it on again.")
        }
        return robot
    }

    func write(_ id: String, _ data: [UInt8], date: [Int]) throws -> Robot {
        let robot = try identify()
        try enterUpdateMode(robot)
        var info: [UInt8] = [UpdateCmd.content.rawValue, 1, UInt8(date[0] & 255), UInt8(date[0] >> 8)] + date[1...].map { UInt8($0) }
        if try bootVersion() > 1 { info += u32(data.count) }      // older ones don't expect the size
        info += Array(id.utf8)
        progress?("Asking Eilik about the song", 0)
        guard let a = try ask(info, wait: 5), a.count >= 9, a[5] == UpdateCmd.content.rawValue, a[6] == 1 else {
            throw LinkError("Eilik didn't accept the song. Nothing was written. Switch it off and on.")
        }
        if a[7] == 1 { return robot }              // exactly this file is already there
        var sent = 0
        while sent < data.count {
            let part = data[sent..<min(sent + 256, data.count)]
            sent += part.count
            usleep(blockPause)
            do { try put([UpdateCmd.content.rawValue, 2] + u32(sent) + part) }
            catch { throw LinkError("The connection dropped partway, so that dance song is incomplete. Switch Eilik off and on, then choose Put original back.") }
            if sent % 25_600 == 0 { progress?("Copying the song", Double(sent) / Double(data.count)) }
        }
        guard let z = try ask([UpdateCmd.content.rawValue, 3], wait: 5), z.count >= 9, z[5] == UpdateCmd.content.rawValue, z[6] == 3, z[7] == 1 else {
            throw LinkError("Eilik didn't confirm the song. Switch it off and on, then choose Put original back.")
        }
        progress?("Done", 1)
        return robot
    }

    // MARK: Steps

    private func identify() throws -> Robot {
        progress?("Looking for Eilik", 0)
        try reopen()
        guard let r = try ask([Cmd.ping.rawValue], wait: 2), r.count >= 32, r[5] == Cmd.ping.rawValue else {
            throw LinkError("Eilik isn't answering. Is it switched on, and are RobotStudio and EnergizeLab closed?")
        }
        // reply: chip 12 bytes, model, firmware, boot version (4 bytes each), status
        let num = { (i: Int) in Int(r[i]) | Int(r[i + 1]) << 8 | Int(r[i + 2]) << 16 | Int(r[i + 3]) << 24 }
        guard num(18) == 0x1925B else { throw LinkError("This robot isn't the Eilik model this was made for, so nothing was done.") }
        // The boot version (at 26) is always 0 here: Eilik only reports it in update mode.
        guard num(22) >= 6 else { throw LinkError("Eilik has firmware \(num(22)), and this needs 6 or newer. Update it with the EnergizeLab app first.") }
        return Robot(chip: r[6..<18].map { String(format: "%02x", $0) }.joined(), firmware: num(22), status: r[30])
    }

    private func enterUpdateMode(_ robot: Robot) throws {
        // The updater only goes on when the SD card reports 0xFE (healthy).
        guard robot.status == 0xFE else {
            throw LinkError("Eilik says its memory card isn't ready (code \(robot.status)). Nothing was done. Leave it on for a minute and try again.")
        }
        progress?("Restarting Eilik into update mode", 0)
        // Its own version number is sent back, which the updater treats as "same version".
        let end = ProcessInfo.processInfo.systemUptime + 15
        while ProcessInfo.processInfo.systemUptime < end {
            do {
                if fd < 0 { try reopen() }
                if let r = try ask([UpdateCmd.enter.rawValue, 0] + u32(robot.firmware), wait: 1), r[5] == UpdateCmd.enter.rawValue { return }
            } catch { usleep(300_000) }
            close()                                 // Eilik drops off USB while it restarts
        }
        throw LinkError("Eilik didn't go into update mode. Nothing was written. Switch it off and on.")
    }

    /// Only meaningful in update mode. Asked twice if needed, like the updater does.
    private func bootVersion() throws -> Int {
        for _ in 0..<2 {
            if let r = try ask([Cmd.ping.rawValue], wait: 1), r.count >= 32, r[5] == Cmd.ping.rawValue {
                let v = Int(r[26]) | Int(r[27]) << 8 | Int(r[28]) << 16 | Int(r[29]) << 24
                if v > 0 { return v }
            }
        }
        throw LinkError("Eilik didn't report its update mode version. Nothing was written. Switch it off and on.")
    }

    // MARK: Serial

    private func u32(_ n: Int) -> [UInt8] { (0..<4).map { UInt8(n >> ($0 * 8) & 255) } }
    private func close() { if fd >= 0 { Darwin.close(fd) }; fd = -1; rx = [] }

    private func reopen() throws {
        close()
        guard let path = findPort() else { throw LinkError("Eilik isn't showing up. Switch it on and plug it in.") }
        fd = Darwin.open(path, O_RDWR | O_NOCTTY)
        guard fd >= 0, ioctl(fd, UInt(TIOCEXCL)) == 0 else { close(); throw LinkError("Another app is using Eilik. Close RobotStudio and EnergizeLab.") }
        var tty = termios()
        tcgetattr(fd, &tty)
        cfmakeraw(&tty)
        tty.c_cflag |= tcflag_t(CLOCAL | CREAD | CS8)
        tty.c_cflag &= ~tcflag_t(PARENB | CSTOPB | HUPCL)
        withUnsafeMutableBytes(of: &tty.c_cc) { $0[Int(VMIN)] = 0; $0[Int(VTIME)] = 1 }
        tcsetattr(fd, TCSANOW, &tty)
        tcflush(fd, TCIOFLUSH)
    }

    private func put(_ body: [UInt8]) throws {
        let len = body.count + 3
        var p: [UInt8] = [0xAA, 0xAA, 0xAA, UInt8(len & 255), UInt8(len >> 8)] + body
        p.append(checksum(p[3...]))
        var sent = 0
        while sent < p.count {
            let n = p[sent...].withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
            if n < 0 && (errno == EINTR || errno == EAGAIN) { continue }
            guard n > 0 else { throw LinkError("Eilik was unplugged.") }
            sent += n
        }
    }

    /// Sends once and returns the whole answer frame, or nil when none came in time.
    private func ask(_ body: [UInt8], wait: Double) throws -> [UInt8]? {
        tcflush(fd, TCIFLUSH); rx = []
        try put(body)
        let end = ProcessInfo.processInfo.systemUptime + wait
        var buf = [UInt8](repeating: 0, count: 2048)
        while ProcessInfo.processInfo.systemUptime < end {
            let n = Darwin.read(fd, &buf, buf.count)
            if n < 0 && errno != EINTR && errno != EAGAIN { throw LinkError("Eilik was unplugged.") }
            if n > 0 { rx += buf[0..<n] }
            while rx.count >= 7 {
                let len = Int(rx[3]) | Int(rx[4]) << 8
                guard rx[0] == 0xAA, rx[1] == 0xAA, rx[2] == 0xAA, (4...2100).contains(len) else { rx.removeFirst(); continue }
                guard rx.count >= len + 3 else { break }
                let f = Array(rx[0..<(len + 3)])
                if checksum(f[3..<(len + 2)]) == f[len + 2] { rx.removeFirst(len + 3); return f }
                rx.removeFirst()
            }
        }
        return nil
    }
}
