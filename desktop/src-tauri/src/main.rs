// Eilik Playroom for Windows and Linux: a small window that shows web/index.html and talks to Eilik over USB.
// It does what main.swift does on the Mac, except letting Eilik run itself and play Minecraft.
#![cfg_attr(all(not(debug_assertions), windows), windows_subsystem = "windows")]

mod agents;
mod link;

use base64::Engine;
use link::{Events, Link, Mode};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::io::Write;
use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{mpsc, Arc, Mutex};
use std::thread;
use std::time::Duration;
use tauri::{AppHandle, Manager, State};
use tauri_plugin_dialog::DialogExt;

const B64: base64::engine::GeneralPurpose = base64::engine::general_purpose::STANDARD;
const AUDIO: [&str; 11] = ["mp3", "m4a", "aac", "wav", "flac", "ogg", "oga", "opus", "aiff", "aif", "wma"];

struct App {
    link: Link,
    agents: Mutex<agents::AgentServer>,
    /// Answers the page still owes to a waiting agent request.
    asked: Arc<Mutex<HashMap<u64, mpsc::Sender<String>>>>,
    next: AtomicU64,
    clipboard: Mutex<Option<arboard::Clipboard>>,
    save_file: PathBuf,
    /// Set by --agenttest: no window, own port, own save file.
    test_port: Option<u16>,
    /// Set by --ticktest: nothing is kept.
    scratch: bool,
}

/// Hands a message to the page, the same way the Mac app does.
fn tell(app: &AppHandle, o: Value) {
    if let Some(w) = app.get_webview_window("main") {
        let _ = w.eval(format!("fromMac({o})"));
    }
}

/// Works something out in the page and waits for the text it gives. None when the page didn't answer.
fn ask(app: &AppHandle, js: &str) -> Option<String> {
    let (w, state) = (app.get_webview_window("main")?, app.try_state::<App>()?);
    let id = state.next.fetch_add(1, Ordering::Relaxed);
    let (tx, rx) = mpsc::channel();
    state.asked.lock().unwrap().insert(id, tx);
    let js = format!("(()=>{{let r;try{{r=String({js})}}catch(e){{r=''}}window.__TAURI_INTERNALS__.invoke('agent_reply',{{id:{id},json:r}})}})()");
    let answer = if w.eval(js).is_ok() { rx.recv_timeout(Duration::from_secs(5)).ok() } else { None };
    state.asked.lock().unwrap().remove(&id);
    answer.filter(|a| !a.is_empty())
}

/// Lets the page answer a request from an agent or Minecraft.
fn ask_page(app: &AppHandle, path: &str, body: &str) -> String {
    ask(app, &format!("JSON.stringify(agent({},{}))", json!(path), json!(body))).unwrap_or_else(|| r#"{"error":"the app couldn't do that"}"#.into())
}

/// --ticktest hidden|minimized: says how fast the page animates while nobody can see it, then quits.
/// Eilik is driven by the page, so a page that the system puts to sleep would leave Eilik frozen.
fn tick_test(app: AppHandle, minimized: bool) {
    thread::spawn(move || {
        thread::sleep(Duration::from_secs(3));
        if minimized {
            if let Some(w) = app.get_webview_window("main") {
                let _ = w.minimize();
            }
            thread::sleep(Duration::from_secs(2));
        }
        let phase = |app: &AppHandle| ask(app, "phase").and_then(|p| p.parse::<f64>().ok());
        let a = phase(&app);
        thread::sleep(Duration::from_secs(4));
        match (a, phase(&app)) {
            (Some(a), Some(b)) => say(format!("ticking at {:.0}% of full speed while {}", (b - a) / 4.0 * 100.0, if minimized { "minimized" } else { "hidden" })),
            _ => say("the page did not answer".into()),
        }
        app.exit(0);
    });
}

#[tauri::command]
fn agent_reply(state: State<App>, id: u64, json: String) {
    if let Some(tx) = state.asked.lock().unwrap().remove(&id) {
        let _ = tx.send(json);
    }
}

fn ports() -> Value {
    Value::Array(link::find_ports().into_iter().map(|(path, name)| json!({"path": path, "name": name})).collect())
}

/// Where this program is, for the commands the Agents tab shows. An AppImage runs from a folder that goes away again.
fn own_path() -> String {
    std::env::var("APPIMAGE").ok().or_else(|| std::env::current_exe().ok().map(|p| p.to_string_lossy().to_string())).unwrap_or_default()
}

/// Hands a song's bytes to the page. Only audio files are ever read.
fn send_song(app: AppHandle, path: String, id: i64) {
    thread::spawn(move || {
        let gone = "That song was moved or can't be read.";
        let p = PathBuf::from(&path);
        let audio = p.extension().map(|e| AUDIO.contains(&e.to_string_lossy().to_lowercase().as_str())).unwrap_or(false);
        let mut reply = json!({"t": "songData", "id": id});
        match std::fs::metadata(&p) {
            Ok(m) if audio && m.is_file() => {
                if m.len() > 80_000_000 {
                    reply["error"] = json!("That song is too big. Try one under 80 MB.");
                } else if let Ok(d) = std::fs::read(&p) {
                    reply["data"] = json!(B64.encode(d));
                } else {
                    reply["error"] = json!(gone);
                }
            }
            _ => reply["error"] = json!(gone),
        }
        tell(&app, reply);
    });
}

/// Everything the page asks for. The names are the ones the Mac app uses.
#[tauri::command]
fn eilik(app: AppHandle, state: State<App>, m: Value) {
    match m["t"].as_str().unwrap_or("") {
        "ready" => {
            tell(&app, json!({"t": "load", "json": std::fs::read_to_string(&state.save_file).unwrap_or_default()}));
            tell(&app, json!({"t": "app", "path": own_path()}));
            tell(&app, json!({"t": "ports", "ports": ports()}));
            if state.test_port.is_some() {
                tell(&app, json!({"t": "agentsOn"}));
            }
        }
        "addSongs" => {
            let a = app.clone();
            app.dialog().file().set_title("Add songs").add_filter("Music", &AUDIO).pick_files(move |picked| {
                let songs: Vec<Value> = picked.unwrap_or_default().into_iter().filter_map(|f| f.into_path().ok())
                    .map(|p| json!({"name": p.file_stem().map(|s| s.to_string_lossy().to_string()).unwrap_or_default(), "path": p.to_string_lossy()})).collect();
                if !songs.is_empty() {
                    tell(&a, json!({"t": "songs", "songs": songs}));
                }
            });
        }
        "song" => {
            if let (Some(p), Some(id)) = (m["path"].as_str(), m["id"].as_i64()) {
                send_song(app, p.to_string(), id);
            }
        }
        "scan" => tell(&app, json!({"t": "ports", "ports": ports()})),
        "connect" => {
            // Only connect to a port that the filtered list contains right now.
            match m["path"].as_str() {
                Some(p) if link::find_ports().iter().any(|(path, _)| path == p) => state.link.connect(p),
                _ => tell(&app, json!({"t": "state", "state": "off", "message": "Eilik was unplugged."})),
            }
        }
        "agents" => {
            let mut server = state.agents.lock().unwrap();
            if m["on"].as_bool() == Some(true) {
                let a = app.clone();
                let started = server.start(state.test_port.unwrap_or(agents::AGENT_PORT), Arc::new(move |path, body| ask_page(&a, path, body)));
                tell(&app, json!({"t": "agents", "on": started.is_ok(), "message": started.err().unwrap_or_default()}));
            } else {
                server.stop();
                tell(&app, json!({"t": "agents", "on": false, "message": ""}));
            }
        }
        "play" => {
            if m["on"].as_bool() == Some(true) {
                tell(&app, json!({"t": "play", "on": false, "phase": "", "message": "Letting Eilik be itself works only in the Mac app for now."}));
            }
        }
        "copy" => {
            if let Some(s) = m["text"].as_str() {
                let mut c = state.clipboard.lock().unwrap(); // kept: on Linux the text is gone when its owner is
                if c.is_none() {
                    *c = arboard::Clipboard::new().ok();
                }
                if let Some(c) = c.as_mut() {
                    let _ = c.set_text(s);
                }
            }
        }
        "disconnect" => state.link.disconnect(false),
        "frame" => {
            let fb = m["fb"].as_str().and_then(|s| B64.decode(s).ok());
            let pos: Option<Vec<i32>> = m["pos"].as_array().map(|a| a.iter().filter_map(|v| v.as_f64().map(|f| f as i32)).collect());
            if let (Some(fb), Some(pos)) = (fb, pos) {
                if let Ok(pos) = <[i32; 4]>::try_from(pos) {
                    state.link.submit(fb, pos, Mode::named(m["mode"].as_str().unwrap_or("")));
                }
            }
        }
        "save" => {
            if let Some(j) = m["json"].as_str() {
                let done = state.save_file.parent().map(std::fs::create_dir_all).unwrap_or(Ok(())).and_then(|_| {
                    let tmp = state.save_file.with_extension("json.new"); // written whole, then swapped in
                    std::fs::write(&tmp, j).and_then(|_| std::fs::rename(&tmp, &state.save_file))
                });
                if let Err(e) = done {
                    tell(&app, json!({"t": "toast", "message": format!("Couldn't save your moods: {e}")}));
                }
            }
        }
        _ => {}
    }
}

// ---------- Self-test modes, used by test/. They do what the Mac app's do. ----------

fn say(s: String) {
    println!("{s}");
    let _ = std::io::stdout().flush();
}

fn test_link(print: bool, reports: Arc<AtomicU64>, tune_limit: f64, tune_rest: f64) -> Link {
    Link::new(
        Events {
            state: Box::new(move |state, message| {
                if print {
                    say(format!("state {state} {message}"));
                }
            }),
            arms: Box::new(move |_| {
                reports.fetch_add(1, Ordering::Relaxed);
            }),
        },
        tune_limit,
        tune_rest,
    )
}

fn self_test(kind: &str, port: &str) -> ! {
    let reports = Arc::new(AtomicU64::new(0));
    let sleep = |ms| thread::sleep(Duration::from_millis(ms));
    match kind {
        "--selftest" => {
            let link = test_link(true, reports, 90.0, 30.0);
            link.connect(port);
            for i in 0..120 {
                // Deliberately asks for impossible positions: the link has to clamp them.
                let wild = if i % 20 < 10 { [5000, -900, 9999, 0] } else { [0, 9000, 0, 9999] };
                link.submit(vec![i as u8; 1024], wild, Mode::Pose);
                sleep(33);
            }
            link.disconnect(true);
        }
        "--gametest" => {
            let link = test_link(false, reports.clone(), 90.0, 30.0);
            link.connect(port);
            for i in 0..120 {
                link.submit(vec![i as u8; 1024], [5000, 0, 5000, 0], Mode::Game);
                sleep(40);
            }
            link.disconnect(true);
            say(format!("reports {}", reports.load(Ordering::Relaxed)));
        }
        "--holdtest" => {
            let link = test_link(false, reports, 90.0, 30.0);
            link.connect(port);
            for _ in 0..200 {
                link.submit(vec![0x3C; 1024], [1400, 1600, 1500, 1500], Mode::Pose); // one face, one pose
                sleep(40);
            }
            link.disconnect(true);
        }
        _ => {
            let link = test_link(true, reports, 2.0, 1.5);
            link.connect(port);
            for i in 0..300 {
                // Asks for far bigger steps than allowed, at 100 a second.
                let up = i % 40 < 20;
                link.submit(vec![(i / 10) as u8; 1024], [if up { 5000 } else { 0 }, if up { 0 } else { 5000 }, 1500, 1500], Mode::Tune);
                sleep(15);
            }
            link.disconnect(true);
        }
    }
    std::process::exit(0)
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let flag = args.get(1).map(String::as_str).unwrap_or("");
    if args.len() == 3 && ["--selftest", "--gametest", "--holdtest", "--tunetest"].contains(&flag) {
        self_test(flag, &args[2]);
    }
    if flag == "--mcp" {
        agents::run_mcp(args.get(2).and_then(|p| p.parse().ok()).unwrap_or(agents::AGENT_PORT));
    }
    let test_port: Option<u16> = if args.len() == 3 && flag == "--agenttest" { args[2].parse().ok() } else { None };
    let tick: Option<bool> = if args.len() == 3 && flag == "--ticktest" { Some(args[2] == "minimized") } else { None };

    let app = tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .invoke_handler(tauri::generate_handler![eilik, agent_reply])
        .setup(move |app| {
            let (a, b) = (app.handle().clone(), app.handle().clone());
            let link = Link::new(
                Events {
                    state: Box::new(move |state, message| tell(&a, json!({"t": "state", "state": state, "message": message}))),
                    arms: Box::new(move |p| tell(&b, json!({"t": "arms", "pos": p}))),
                },
                90.0,
                30.0,
            );
            let save_file = match test_port.or(tick.map(|_| 0)) {
                Some(_) => std::env::temp_dir().join(format!("eilik-agenttest-{}.json", std::process::id())),
                None => app.path().app_data_dir()?.join("moods.json"),
            };
            app.manage(App {
                link, agents: Mutex::new(agents::AgentServer::new()), asked: Arc::new(Mutex::new(HashMap::new())), next: AtomicU64::new(1),
                clipboard: Mutex::new(None), save_file, test_port, scratch: tick.is_some(),
            });
            // The page draws Eilik's face and moves on a timer, and systems slow the timers of windows nobody can see.
            // This keeps it going at full speed: the page ignores the nudge while its own timer is on time.
            let nudge = app.handle().clone();
            thread::spawn(move || loop {
                thread::sleep(Duration::from_millis(40));
                match nudge.get_webview_window("main") {
                    Some(w) => drop(w.eval("window.hostTick&&hostTick()")),
                    None => return,
                }
            });
            if let Some(minimized) = tick {
                tick_test(app.handle().clone(), minimized);
            }
            if test_port.is_none() && tick != Some(false) {
                if let Some(w) = app.get_webview_window("main") {
                    w.show()?;
                    let _ = w.set_focus();
                }
            }
            Ok(())
        })
        .build(tauri::generate_context!())
        .expect("Eilik Playroom couldn't start");
    app.run(|app, event| {
        if let tauri::RunEvent::Exit = event {
            if let Some(state) = app.try_state::<App>() {
                state.agents.lock().unwrap().stop();
                state.link.disconnect(true); // arms back to the middle, and the screen handed back
                if state.test_port.is_some() || state.scratch {
                    let _ = std::fs::remove_file(&state.save_file);
                }
            }
        }
    });
}
