//! Lets other programs on this computer (the Minecraft mod, AI agents) control Eilik through the app.
//! Off until the user turns it on. Requests become a face, words, move or sound chosen from the app's own lists,
//! so everything still goes through the same motor limits. Robot commands can't be sent from here.
use serde_json::{json, Value};
use std::collections::HashMap;
use std::io::{BufRead, Read, Write};
use std::net::{Shutdown, SocketAddr, TcpListener, TcpStream};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::thread;
use std::time::{Duration, Instant};

pub const AGENT_PORT: u16 = 47831;

/// Answers one request (path, body) with a JSON text.
pub type Handler = Arc<dyn Fn(&str, &str) -> String + Send + Sync>;

pub struct AgentServer {
    stop: Option<(Arc<AtomicBool>, thread::JoinHandle<()>)>,
}

impl AgentServer {
    pub fn new() -> AgentServer {
        AgentServer { stop: None }
    }

    /// Returns a message for the user when it couldn't start.
    pub fn start(&mut self, port: u16, handle: Handler) -> Result<(), String> {
        if self.stop.is_some() {
            return Ok(());
        }
        // This computer only.
        let l = TcpListener::bind(SocketAddr::from(([127, 0, 0, 1], port))).map_err(|_| format!("Another program is using port {port}."))?;
        l.set_nonblocking(true).map_err(|_| "Couldn't start the connection.".to_string())?;
        let stop = Arc::new(AtomicBool::new(false));
        let flag = stop.clone();
        let t = thread::spawn(move || {
            while !flag.load(Ordering::Relaxed) {
                match l.accept() {
                    Ok((c, _)) => {
                        let h = handle.clone();
                        thread::spawn(move || serve(c, h));
                    }
                    Err(_) => thread::sleep(Duration::from_millis(20)),
                }
            }
        });
        self.stop = Some((stop, t));
        Ok(())
    }

    pub fn stop(&mut self) {
        if let Some((flag, t)) = self.stop.take() {
            flag.store(true, Ordering::Relaxed);
            let _ = t.join(); // the port is free again when this returns
        }
    }
}

fn find(hay: &[u8], needle: &[u8]) -> Option<usize> {
    hay.windows(needle.len()).position(|w| w == needle)
}

fn serve(mut c: TcpStream, handle: Handler) {
    let _ = c.set_nonblocking(false);
    let deadline = Instant::now() + Duration::from_secs(10);
    let mut all: Vec<u8> = Vec::new();
    let mut buf = [0u8; 8192];
    let (first, head, body) = loop {
        if let Some(cut) = find(&all, b"\r\n\r\n") {
            let text = String::from_utf8_lossy(&all[..cut]).to_string();
            let mut lines = text.split("\r\n");
            let first = lines.next().unwrap_or("").to_string();
            let mut head = HashMap::new();
            for l in lines {
                if let Some(i) = l.find(':') {
                    head.insert(l[..i].to_lowercase(), l[i + 1..].trim().to_string());
                }
            }
            let want: i64 = head.get("content-length").map(|v| v.parse().unwrap_or(0)).unwrap_or(0);
            if !(0..=60000).contains(&want) {
                return;
            }
            let body = &all[cut + 4..];
            if body.len() >= want as usize {
                break (first, head, String::from_utf8_lossy(&body[..want as usize]).to_string());
            }
        }
        let left = deadline.saturating_duration_since(Instant::now());
        if left.is_zero() || all.len() > 65536 || c.set_read_timeout(Some(left)).is_err() {
            return;
        }
        match c.read(&mut buf) {
            Ok(n) if n > 0 => all.extend_from_slice(&buf[..n]),
            _ => return,
        }
    };
    let mut send = |code: &str, json: &str| {
        let h = format!("HTTP/1.1 {code}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n", json.len());
        let _ = c.write_all(h.as_bytes());
        let _ = c.write_all(json.as_bytes());
        let _ = c.flush();
        let _ = c.shutdown(Shutdown::Write);
    };
    let part: Vec<&str> = first.split(' ').filter(|s| !s.is_empty()).collect();
    if part.len() != 3 {
        return send("400 Bad Request", r#"{"error":"bad request"}"#);
    }
    // Web pages must not reach Eilik: browsers send Origin, and a rebound name shows up in Host.
    let host = head.get("host").map(|h| h.split(':').next().unwrap_or("")).unwrap_or("");
    if head.contains_key("origin") || head.contains_key("sec-fetch-site") || !["127.0.0.1", "localhost"].contains(&host) {
        return send("403 Forbidden", r#"{"error":"web pages can't control Eilik"}"#);
    }
    match (part[0], part[1]) {
        ("GET", "/v1/status") | ("POST", "/v1/stop") => {}
        ("POST", "/v1/act") => {
            if !head.get("content-type").map(|t| t.starts_with("application/json")).unwrap_or(false) {
                return send("415 Unsupported Media Type", r#"{"error":"send application/json"}"#);
            }
        }
        _ => return send("404 Not Found", r#"{"error":"use GET /v1/status, POST /v1/act or POST /v1/stop"}"#),
    }
    let json = handle(part[1], &body);
    send(if json.contains("\"error\"") { "400 Bad Request" } else { "200 OK" }, &json);
}

// ---------- MCP: how Claude, Codex and other agents talk to the app ----------

/// Asks the open app. Returns the answer and whether it is an error.
fn call(port: u16, path: &str, body: Option<&Value>) -> (String, bool) {
    let closed = ("Eilik Playroom isn't reachable. Ask the user to open it and turn on \"Let Minecraft and AI apps control Eilik\" in the Agents tab.".to_string(), true);
    let Ok(mut c) = TcpStream::connect_timeout(&SocketAddr::from(([127, 0, 0, 1], port)), Duration::from_secs(8)) else { return closed };
    let _ = c.set_read_timeout(Some(Duration::from_secs(8)));
    let text = body.map(|b| b.to_string()).unwrap_or_default();
    let req = match body {
        Some(_) => format!("POST {path} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{text}", text.len()),
        None => format!("GET {path} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nConnection: close\r\n\r\n"),
    };
    if c.write_all(req.as_bytes()).is_err() {
        return closed;
    }
    let mut out = Vec::new();
    let _ = c.read_to_end(&mut out);
    let Some(cut) = find(&out, b"\r\n\r\n") else { return closed };
    let status = String::from_utf8_lossy(&out[..cut]).split(' ').nth(1).and_then(|s| s.parse::<u16>().ok()).unwrap_or(0);
    (String::from_utf8_lossy(&out[cut + 4..]).to_string(), status != 200)
}

/// Run as `eilik-playroom --mcp`. Reads one JSON message per line and passes tool calls to the open app.
pub fn run_mcp(port: u16) -> ! {
    let names = |s: &str| json!({"type": "string", "description": s});
    let joint = json!({"type": "number", "minimum": -1, "maximum": 1});
    let act = json!({"type": "object", "properties": {
        "eyes": names("Eye style, for example happy, sad, angry, scared, love, star, sleepy. eilik_status lists them all."),
        "mouth": names("Mouth style, for example smile, open, frown, wobble, o, none."),
        "extra": names("Extra on the face, for example glasses, blush, tear, zzz, none."),
        "words": names("Text to show instead of a face, up to 60 characters. Long text scrolls."),
        "drawing": {"type": "array", "items": {"type": "string"}, "description": "Your own picture instead of a face: up to 64 rows of up to 128 characters, # for lit and . for dark. 32 by 16 works well."},
        "move": names("How the body moves, for example wave, dance, cheer, panic, no, look, hug, shy, wiggle, still."),
        "pose": {"type": "object", "description": "Hold a pose instead of a move. Arms: -1 down, 1 up. Body and head: -1 to 1, turning.", "properties": {"left_arm": joint, "right_arm": joint, "body": joint, "head": joint}},
        "sound": names("Sound effect from the computer, for example hello, giggle, tada, grumpy, sad, scream, meow, boing."),
        "speed": {"type": "number", "minimum": 0.4, "maximum": 1.8},
        "seconds": {"type": "number", "minimum": 1, "maximum": 60, "description": "How long before Eilik goes back to its own mood. Default 5."}
    }});
    let none = json!({"type": "object", "properties": {}});
    let tools = json!([
        {"name": "eilik_status", "description": "Check whether the Eilik desk robot is connected, and list every eye, mouth, extra, move and sound it knows.", "inputSchema": none},
        {"name": "eilik_act", "description": "Make the user's Eilik desk robot show a face, words or drawing, move, and make a sound. Give any mix of fields.", "inputSchema": act},
        {"name": "eilik_stop", "description": "Stop, and let Eilik go back to its own mood.", "inputSchema": none}
    ]);
    let reply = |id: &Value, key: &str, value: Value| {
        let mut out = std::io::stdout().lock();
        let _ = writeln!(out, "{}", json!({"jsonrpc": "2.0", "id": id, key: value}));
        let _ = out.flush();
    };
    for line in std::io::stdin().lock().lines() {
        let Ok(line) = line else { break };
        let Ok(m) = serde_json::from_str::<Value>(&line) else { continue };
        let Some(method) = m["method"].as_str() else { continue };
        let id = &m["id"];
        if id.is_null() {
            continue; // notifications need no answer
        }
        let p = &m["params"];
        match method {
            "initialize" => reply(id, "result", json!({
                "protocolVersion": p["protocolVersion"].as_str().unwrap_or("2025-06-18"), "capabilities": {"tools": {}},
                "serverInfo": {"name": "eilik-playroom", "version": env!("CARGO_PKG_VERSION")},
                "instructions": "Controls a small Eilik desk robot next to the user, through the Eilik Playroom app."})),
            "ping" => reply(id, "result", json!({})),
            "tools/list" => reply(id, "result", json!({"tools": tools})),
            "tools/call" => {
                let r = match p["name"].as_str() {
                    Some("eilik_status") => call(port, "/v1/status", None),
                    Some("eilik_act") => {
                        let mut a = if p["arguments"].is_object() { p["arguments"].clone() } else { json!({}) };
                        a["from"] = json!("AI agent");
                        call(port, "/v1/act", Some(&a))
                    }
                    Some("eilik_stop") => call(port, "/v1/stop", Some(&json!({}))),
                    _ => ("Unknown tool".to_string(), true),
                };
                reply(id, "result", json!({"content": [{"type": "text", "text": r.0}], "isError": r.1}));
            }
            _ => reply(id, "error", json!({"code": -32601, "message": "Method not found"})),
        }
    }
    std::process::exit(0)
}
