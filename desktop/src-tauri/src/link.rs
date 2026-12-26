//! Talks to Eilik over USB. A faithful port of the Link in main.swift, without the part that watches Eilik run itself.
//! Protocol facts: https://eiliksdk.com/protocol/ (community reverse engineering, unofficial).
use std::sync::{mpsc, Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

/// The ONLY commands this app can send. Others in Eilik's table flash firmware or
/// format its SD card, so they must never be added here.
#[derive(Clone, Copy, PartialEq)]
#[repr(u8)]
enum Cmd {
    Ping = 0x01,
    ReadServos = 0xA1,
    WriteServos = 0xA2,
    WriteDisplay = 0xA4,
    ReleaseDisplay = 0xA6, // only ever sent with the value 0
}

fn checksum(bytes: &[u8]) -> u8 {
    255 - (bytes.iter().map(|&b| b as u32).sum::<u32>() % 256) as u8
}

fn packet(cmd: Cmd, data: &[u8]) -> Vec<u8> {
    let len = data.len() + 4;
    let mut p = vec![0xAA, 0xAA, 0xAA, (len & 255) as u8, (len >> 8) as u8, cmd as u8];
    p.extend_from_slice(data);
    p.push(checksum(&p[3..]));
    p
}

/// Works out from Eilik's own status answer why it can't be used, or None when all is well. Only reads.
/// Answer: chip 12 bytes, then model, firmware and boot version (4 bytes each), then a status byte.
/// The boot version is 0 in normal use, so any other number means update mode.
fn why_stuck(p: &[u8]) -> Option<String> {
    if p.len() < 25 {
        return Some("Eilik gave an answer this app doesn't understand. Switch it off and on, then try again.".into());
    }
    let num = |i: usize| u32::from_le_bytes([p[i], p[i + 1], p[i + 2], p[i + 3]]);
    let status = p[24];
    if num(12) != 0x1925B {
        return Some("This is a different robot model. Eilik Playroom only works with Eilik.".into());
    }
    if num(20) != 0 {
        let fix = "To fix it, keep Eilik plugged in, quit this app and RobotStudio, then run a normal online update in the EnergizeLab app.";
        return Some(match status {
            2..=4 => "Eilik is in update mode and still checking its memory card. Wait a minute, then connect again.".into(),
            5 => "Eilik is stuck in update mode, and it reports a problem with its memory card. Open the EnergizeLab app and see what it says. Formatting the card erases it, so ask EnergizeLab support first.".into(),
            0xFF => format!("Eilik is stuck in update mode. Its memory card is fine. {fix}"),
            _ => format!("Eilik is stuck in update mode (code {status}). {fix}"),
        });
    }
    match status {
        6..=8 => Some("Eilik is still checking its memory card. Wait a minute, then connect again.".into()),
        9 => Some("Eilik reports a problem with its memory card. Open the EnergizeLab app and see what it says. Formatting the card erases it, so ask EnergizeLab support first.".into()),
        _ => None,
    }
}

/// Motor order: right arm, left arm, body, head. The true mechanical limits are unknown, so these are cautious.
const LIMITS: [(i32, i32); 4] = [(1150, 1850), (1150, 1850), (1350, 1650), (1300, 1700)];
const MAX_STEP: i32 = 260; // per motor packet
const MOTOR_INTERVAL: f64 = 0.1; // seconds between motor packets
const UNPLUGGED: &str = "Eilik was unplugged.";

/// pose: move to the given positions. tune: small quick arm steps. game: the arms follow the player's hands.
#[derive(Clone, Copy, PartialEq)]
pub enum Mode {
    Pose,
    Tune,
    Game,
}

impl Mode {
    pub fn named(s: &str) -> Mode {
        match s {
            "tune" => Mode::Tune,
            "game" => Mode::Game,
            _ => Mode::Pose,
        }
    }
}

// ---------- The port itself ----------

#[cfg(unix)]
struct Port(i32);

#[cfg(unix)]
impl Port {
    fn open(path: &str) -> Result<Port, String> {
        let busy = "Couldn't open the USB port. Close RobotStudio and EnergizeLab, then try again.";
        let c = std::ffi::CString::new(path).map_err(|_| busy.to_string())?;
        unsafe {
            // Opened without waiting for a carrier, then switched back to waiting reads.
            let fd = libc::open(c.as_ptr(), libc::O_RDWR | libc::O_NOCTTY | libc::O_NONBLOCK);
            if fd < 0 {
                return Err(busy.into());
            }
            let port = Port(fd);
            let flags = libc::fcntl(fd, libc::F_GETFL);
            libc::fcntl(fd, libc::F_SETFL, flags & !libc::O_NONBLOCK);
            if libc::ioctl(fd, libc::TIOCEXCL as _) != 0 {
                return Err("Another app is using Eilik.".into());
            }
            let mut tty: libc::termios = std::mem::zeroed();
            libc::tcgetattr(fd, &mut tty);
            libc::cfmakeraw(&mut tty);
            tty.c_cflag |= libc::CLOCAL | libc::CREAD | libc::CS8;
            tty.c_cflag &= !(libc::PARENB | libc::CSTOPB | libc::HUPCL);
            tty.c_cc[libc::VMIN] = 0;
            tty.c_cc[libc::VTIME] = 1;
            libc::tcsetattr(fd, libc::TCSANOW, &tty);
            #[cfg(target_os = "macos")]
            {
                let speed: libc::speed_t = 125_000;
                libc::ioctl(fd, 0x8008_5402, &speed); // IOSSIOSPEED; USB ignores the rate, so failure is harmless
            }
            libc::tcflush(fd, libc::TCIOFLUSH);
            Ok(port)
        }
    }

    fn write(&mut self, p: &[u8]) -> Result<(), String> {
        let mut sent = 0;
        while sent < p.len() {
            let n = unsafe { libc::write(self.0, p[sent..].as_ptr() as *const _, p.len() - sent) };
            if n < 0 {
                let e = std::io::Error::last_os_error().kind();
                if e == std::io::ErrorKind::Interrupted || e == std::io::ErrorKind::WouldBlock {
                    continue;
                }
            }
            if n <= 0 {
                return Err(UNPLUGGED.into());
            }
            sent += n as usize;
        }
        Ok(())
    }

    /// Waits up to a tenth of a second for bytes. 0 means none came.
    fn read(&mut self, buf: &mut [u8]) -> Result<usize, String> {
        let n = unsafe { libc::read(self.0, buf.as_mut_ptr() as *mut _, buf.len()) };
        if n < 0 {
            let e = std::io::Error::last_os_error().kind();
            if e != std::io::ErrorKind::Interrupted && e != std::io::ErrorKind::WouldBlock {
                return Err(UNPLUGGED.into());
            }
            return Ok(0);
        }
        Ok(n as usize)
    }
}

#[cfg(unix)]
impl Drop for Port {
    fn drop(&mut self) {
        unsafe { libc::close(self.0) };
    }
}

#[cfg(windows)]
struct Port(Box<dyn serialport::SerialPort>);

#[cfg(windows)]
impl Port {
    fn open(path: &str) -> Result<Port, String> {
        // USB ignores the rate. Windows opens a COM port for one program only, so a second app is refused here.
        let mut p = serialport::new(path, 115_200)
            .timeout(Duration::from_millis(100))
            .open()
            .map_err(|_| "Couldn't open the USB port. Close RobotStudio and EnergizeLab, then try again.".to_string())?;
        let _ = p.write_data_terminal_ready(true);
        let _ = p.clear(serialport::ClearBuffer::All);
        Ok(Port(p))
    }

    fn write(&mut self, p: &[u8]) -> Result<(), String> {
        use std::io::Write;
        self.0.write_all(p).map_err(|_| UNPLUGGED.to_string())
    }

    fn read(&mut self, buf: &mut [u8]) -> Result<usize, String> {
        use std::io::Read;
        match self.0.read(buf) {
            Ok(n) => Ok(n),
            Err(e) if matches!(e.kind(), std::io::ErrorKind::TimedOut | std::io::ErrorKind::Interrupted | std::io::ErrorKind::WouldBlock) => Ok(0),
            Err(_) => Err(UNPLUGGED.into()),
        }
    }
}

// ---------- The link ----------

type Frame = (Vec<u8>, [i32; 4], Mode);

enum Job {
    Connect(String),
    Disconnect(Option<mpsc::Sender<()>>),
    Drain,
}

pub struct Events {
    /// "on" or "off", with a message for the user, or an empty one.
    pub state: Box<dyn Fn(&str, &str) + Send>,
    /// Where the motors really are, reported while a game is on.
    pub arms: Box<dyn Fn([i32; 4]) + Send>,
}

#[derive(Clone)]
pub struct Link {
    jobs: mpsc::Sender<Job>,
    /// The newest frame, and whether the worker is already busy with frames.
    pending: Arc<Mutex<(Option<Frame>, bool)>>,
}

impl Link {
    /// Motor music sends small arm steps often. After `tune_limit` seconds of it the motors get a rest of
    /// `tune_rest` seconds, whatever the page asks for.
    pub fn new(events: Events, tune_limit: f64, tune_rest: f64) -> Link {
        let (jobs, rx) = mpsc::channel();
        let pending = Arc::new(Mutex::new((None, false)));
        let mut w = Worker {
            port: None, rx: Vec::new(), last_fb: Vec::new(), current: [1500; 4], motors_ok: false, last_motor: 0.0, misses: 0,
            last_shown: 0.0, last_hold: 0.0, tune_limit, tune_rest, tune_used: 0.0, rest_until: 0.0, events, began: Instant::now(),
            pending: pending.clone(),
        };
        thread::spawn(move || {
            for job in rx {
                match job {
                    Job::Connect(path) => w.connect(&path),
                    Job::Disconnect(done) => {
                        w.disconnect();
                        if let Some(d) = done {
                            let _ = d.send(());
                        }
                    }
                    Job::Drain => w.drain(),
                }
            }
        });
        Link { jobs, pending }
    }

    pub fn connect(&self, path: &str) {
        let _ = self.jobs.send(Job::Connect(path.to_string()));
    }

    pub fn disconnect(&self, wait: bool) {
        if !wait {
            let _ = self.jobs.send(Job::Disconnect(None));
            return;
        }
        let (tx, rx) = mpsc::channel();
        if self.jobs.send(Job::Disconnect(Some(tx))).is_ok() {
            let _ = rx.recv_timeout(Duration::from_secs(5));
        }
    }

    /// Keeps only the newest frame, so a slow robot never builds up a backlog.
    pub fn submit(&self, fb: Vec<u8>, pos: [i32; 4], mode: Mode) {
        if fb.len() != 1024 {
            return;
        }
        let mut p = self.pending.lock().unwrap();
        p.0 = Some((fb, pos, mode));
        if !p.1 {
            p.1 = true;
            let _ = self.jobs.send(Job::Drain);
        }
    }
}

struct Worker {
    port: Option<Port>,
    rx: Vec<u8>,
    last_fb: Vec<u8>,
    current: [i32; 4],
    motors_ok: bool,
    last_motor: f64,
    misses: u32,
    last_shown: f64,
    last_hold: f64,
    tune_limit: f64,
    tune_rest: f64,
    tune_used: f64,
    rest_until: f64,
    events: Events,
    began: Instant,
    pending: Arc<Mutex<(Option<Frame>, bool)>>,
}

impl Worker {
    /// Seconds on a clock that never runs backwards. It starts well above 0, so "never" can be 0.
    fn now(&self) -> f64 {
        self.began.elapsed().as_secs_f64() + 1000.0
    }

    fn connect(&mut self, path: &str) {
        self.port = None;
        if let Err(e) = self.open(path) {
            self.port = None;
            (self.events.state)("off", &e);
        }
    }

    fn disconnect(&mut self) {
        if self.port.is_none() {
            return;
        }
        self.go_home();
        self.port = None;
        (self.events.state)("off", "");
    }

    fn drain(&mut self) {
        loop {
            let next = {
                let mut p = self.pending.lock().unwrap();
                let n = p.0.take();
                if n.is_none() {
                    p.1 = false;
                }
                n
            };
            let Some((fb, pos, mode)) = next else { return };
            if self.port.is_none() {
                continue;
            }
            if let Err(e) = self.show(fb, pos, mode) {
                self.port = None;
                (self.events.state)("off", &e);
            }
        }
    }

    fn show(&mut self, fb: Vec<u8>, pos: [i32; 4], mode: Mode) -> Result<(), String> {
        // Eilik's own system still reacts, for example when it is lifted up, and draws over the app's face.
        // Sending it again even when nothing changed takes the screen back at once.
        let now = self.now();
        if fb != self.last_fb || now - self.last_shown > 0.12 {
            self.last_shown = now;
            if self.request(Cmd::WriteDisplay, &fb)?.is_some() {
                self.last_fb = fb;
            }
        }
        if mode == Mode::Game { self.follow_hands() } else { self.move_motors(pos, mode == Mode::Tune) }
    }

    fn move_motors(&mut self, target: [i32; 4], tune: bool) -> Result<(), String> {
        let now = self.now();
        let (mut interval, mut max_step) = (MOTOR_INTERVAL, MAX_STEP);
        if tune {
            if self.tune_used >= self.tune_limit {
                self.tune_used = 0.0;
                self.rest_until = now + self.tune_rest;
            }
            if now < self.rest_until {
                return Ok(());
            }
            interval = 0.035;
            max_step = 120;
        }
        if !self.motors_ok || now - self.last_motor < interval {
            return Ok(());
        }
        // Moving time adds up; time spent still takes it away again.
        let gap = now - self.last_motor;
        if tune && gap < 0.5 { self.tune_used += gap } else { self.tune_used = (self.tune_used - gap).max(0.0) }
        let mut next = self.current;
        for i in 0..4 {
            // Eilik rests its arms beyond these limits. From there they come back in the same small steps.
            let goal = target[i].clamp(LIMITS[i].0, LIMITS[i].1);
            next[i] = self.current[i] + (goal - self.current[i]).clamp(-max_step, max_step);
        }
        if next == self.current {
            // Holding still: see whether Eilik moved itself, and bring it back in small steps.
            if tune || now - self.last_hold <= 0.3 {
                return Ok(());
            }
            self.last_hold = now;
            let Some(real) = self.read_motors()? else { return Ok(()) };
            if real.iter().any(|&v| v <= 0) {
                return Ok(());
            }
            if (0..4).any(|i| (real[i] - self.current[i]).abs() > 100) {
                self.current = real;
                return Ok(());
            }
        }
        let mut data = vec![4u8];
        for i in 0..4 {
            data.extend_from_slice(&[(i + 1) as u8, (next[i] & 255) as u8, (next[i] >> 8) as u8]);
        }
        self.last_motor = now;
        let answer = self.request(Cmd::WriteServos, &data);
        if !tune {
            self.last_motor = self.now(); // the pause counts from Eilik's answer
        }
        if answer?.is_some() {
            self.current = next;
        }
        Ok(())
    }

    fn read_motors(&mut self) -> Result<Option<[i32; 4]>, String> {
        let Some(r) = self.request(Cmd::ReadServos, &[])? else { return Ok(None) };
        if r.len() < 13 {
            return Ok(None);
        }
        // payload: count, then (id, low, high) for each motor
        let mut read = [0; 4];
        for i in 0..4 {
            let id = r[1 + i * 3] as usize;
            if (1..=4).contains(&id) {
                read[id - 1] = r[2 + i * 3] as i32 | (r[3 + i * 3] as i32) << 8;
            }
        }
        Ok(Some(read))
    }

    /// There is no known command that switches the motors off. Instead, an arm that is pushed away from its
    /// target gets its new place as the target, so it gives way. The body and head stay as they are.
    fn follow_hands(&mut self) -> Result<(), String> {
        let now = self.now();
        if !self.motors_ok || now - self.last_motor < 0.035 {
            return Ok(());
        }
        self.last_motor = now;
        let Some(read) = self.read_motors()? else { return Ok(()) };
        if read.iter().any(|&v| v <= 0) {
            self.motors_ok = false;
            (self.events.state)("on", "Eilik's motors stopped answering. Switch Eilik off and on with its power switch, then reconnect.");
            return Ok(());
        }
        (self.events.arms)(read);
        let mut data = Vec::new();
        for i in 0..2 {
            if (read[i] - self.current[i]).abs() > 25 {
                // resting arms wander by about 15
                self.current[i] = read[i];
                // Past the limit the hand is on its own: nothing pushes back.
                if (LIMITS[i].0..=LIMITS[i].1).contains(&read[i]) {
                    data.extend_from_slice(&[(i + 1) as u8, (read[i] & 255) as u8, (read[i] >> 8) as u8]);
                }
            }
        }
        if !data.is_empty() {
            let mut all = vec![(data.len() / 3) as u8];
            all.extend(data);
            self.request(Cmd::WriteServos, &all)?;
        }
        Ok(())
    }

    fn go_home(&mut self) {
        for _ in 0..4 {
            thread::sleep(Duration::from_millis(110)); // also before the first step: a normal move may have just been sent
            self.last_motor = 0.0;
            if self.move_motors([1500; 4], false).is_err() {
                return;
            }
        }
        let _ = self.request(Cmd::ReleaseDisplay, &[0]);
    }

    fn open(&mut self, path: &str) -> Result<(), String> {
        self.port = Some(Port::open(path)?);
        self.rx.clear();
        self.last_fb.clear();
        self.misses = 0;
        self.last_motor = 0.0;
        // Nothing else is sent until the device has answered like an Eilik.
        let Some(info) = self.request(Cmd::Ping, &[])? else {
            return Err("That USB device didn't answer like Eilik. Switch Eilik on, and close RobotStudio and EnergizeLab.".into());
        };
        if let Some(problem) = why_stuck(&info) {
            return Err(problem); // nothing more is sent to a stuck Eilik
        }
        self.motors_ok = false;
        if let Some(read) = self.read_motors()? {
            self.motors_ok = read.iter().all(|&v| v > 0);
            if self.motors_ok {
                self.current = read;
            }
        }
        (self.events.state)("on", if self.motors_ok { "" } else { "The face works, but Eilik's motors aren't answering. Switch Eilik off and on with its power switch, then reconnect." });
        Ok(())
    }

    /// Sends one command and waits for its answer. Overlapping commands crash the robot, so nothing skips the wait.
    /// Returns the reply payload, or None when no answer came.
    fn request(&mut self, cmd: Cmd, data: &[u8]) -> Result<Option<Vec<u8>>, String> {
        let p = packet(cmd, data);
        let Some(port) = self.port.as_mut() else { return Err(UNPLUGGED.into()) };
        port.write(&p)?;
        let deadline = Instant::now() + Duration::from_millis(600);
        let mut buf = [0u8; 2048];
        while Instant::now() < deadline {
            while let Some((echo, payload)) = self.next_frame() {
                if echo == cmd as u8 {
                    self.misses = 0;
                    return Ok(Some(payload));
                }
            }
            let n = self.port.as_mut().unwrap().read(&mut buf)?;
            self.rx.extend_from_slice(&buf[..n]);
        }
        self.misses += 1;
        self.rx.clear();
        if self.misses >= 3 {
            return Err("Eilik stopped answering. Click Connect Eilik, and the app will check why.".into());
        }
        Ok(None)
    }

    fn next_frame(&mut self) -> Option<(u8, Vec<u8>)> {
        let rx = &mut self.rx;
        while rx.len() >= 7 {
            if rx[..3] != [0xAA, 0xAA, 0xAA] {
                rx.remove(0);
                continue;
            }
            let len = rx[3] as usize | (rx[4] as usize) << 8;
            if !(4..=2100).contains(&len) {
                rx.remove(0);
                continue;
            }
            if rx.len() < len + 3 {
                return None;
            }
            if checksum(&rx[3..len + 2]) != rx[len + 2] {
                rx.remove(0);
                continue;
            }
            let frame = (rx[5], rx[6..len + 2].to_vec());
            rx.drain(..len + 3);
            return Some(frame);
        }
        None
    }
}

// ---------- Finding the robot ----------

/// Lists USB serial ports without opening any. Prusa printers are left out: opening their port can disturb a print.
pub fn find_ports() -> Vec<(String, String)> {
    let mut out = Vec::new();
    for p in serialport::available_ports().unwrap_or_default() {
        let path = p.port_name;
        if cfg!(target_os = "macos") && !path.contains("/dev/cu.usbmodem") {
            continue;
        }
        match p.port_type {
            serialport::SerialPortType::UsbPort(u) => {
                let name = u.product.clone().unwrap_or_else(|| "USB device".into());
                let words = format!("{name}{}", u.manufacturer.clone().unwrap_or_default()).to_lowercase();
                if u.vid == 0x2C99 || words.contains("prusa") {
                    continue;
                }
                // Eilik's USB chip. Other gadgets can use the same one, so connecting still checks that Eilik answers.
                let likely = u.vid == 0x28E9 && u.pid == 0x018A;
                out.push((path, if likely { "Eilik".to_string() } else { name }));
            }
            // Linux can't always say what is behind a port. Eilik shows up as ttyACM there.
            _ if cfg!(target_os = "linux") && path.contains("ttyACM") => out.push((path, "USB device".into())),
            _ => {}
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn packets_match_captured_ones() {
        let hex = |p: Vec<u8>| p.iter().map(|b| format!("{b:02X}")).collect::<String>();
        assert_eq!(hex(packet(Cmd::Ping, &[])), "AAAAAA040001FA");
        assert_eq!(hex(packet(Cmd::ReadServos, &[])), "AAAAAA0400A15A");
        assert_eq!(hex(packet(Cmd::WriteServos, &[1])), "AAAAAA0500A20157");
    }

    #[test]
    fn diagnosis() {
        let answer = |model: u32, boot: u32, status: u8| {
            let mut p = vec![0u8; 12];
            p.extend(model.to_le_bytes());
            p.extend(13u32.to_le_bytes());
            p.extend(boot.to_le_bytes());
            p.push(status);
            p
        };
        assert_eq!(why_stuck(&answer(0x1925B, 0, 0xFE)), None);
        assert!(why_stuck(&answer(0x3E9388, 0, 0xFE)).unwrap().contains("different robot"));
        assert!(why_stuck(&answer(0x1925B, 3, 0xFF)).unwrap().contains("Its memory card is fine"));
        assert!(why_stuck(&answer(0x1925B, 3, 3)).unwrap().contains("still checking"));
        assert!(why_stuck(&answer(0x1925B, 0, 9)).unwrap().contains("problem with its memory card"));
        assert!(why_stuck(&[1, 2, 3]).unwrap().contains("doesn't understand"));
    }
}
