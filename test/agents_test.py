"""Tests the local connection, the MCP connector, the Ollama script and the Minecraft mod's messages. No robot needed.
Usage: python3 test/agents_test.py "Eilik Playroom.app/Contents/MacOS/EilikPlayroom" """
import http.server, json, os, socket, subprocess, sys, threading, time

app, bad = sys.argv[1], 0
s = socket.socket(); s.bind(("127.0.0.1", 0)); PORT = s.getsockname()[1]; s.close()
p = subprocess.Popen([app, "--agenttest", str(PORT)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def check(name, ok, info=""):
    global bad
    print("PASS" if ok else "FAIL", name, "" if ok else info); bad += not ok


def http_raw(method, path, body="", **head):
    h = {"Host": f"127.0.0.1:{PORT}", "Content-Type": "application/json", "Content-Length": str(len(body.encode())), **{k.replace("_", "-"): v for k, v in head.items()}}
    c = socket.create_connection(("127.0.0.1", PORT), 5); c.settimeout(8)
    c.sendall((f"{method} {path} HTTP/1.1\r\n" + "".join(f"{k}: {v}\r\n" for k, v in h.items()) + "\r\n" + body).encode())
    out = b""
    while d := c.recv(65536): out += d
    top, _, rest = out.partition(b"\r\n\r\n")
    return int(top.split()[1]), json.loads(rest)


act = lambda **a: http_raw("POST", "/v1/act", json.dumps(a))
try:
    for _ in range(60):
        try:
            if http_raw("GET", "/v1/status")[0] == 200: break
        except OSError: pass
        time.sleep(0.25)
    code, st = http_raw("GET", "/v1/status")
    check("status lists everything", code == 200 and st["connected"] is False and "love" in st["eyes"] and "dance" in st["move"] and "meow" in st["sound"], st)
    check("act", act(eyes="love", move="hug", seconds=2, **{"from": "Test"})[1].get("showing") == "Test")
    time.sleep(2.4); check("goes back by itself", http_raw("GET", "/v1/status")[1]["showing"] == "its own mood")
    check("pose, words and drawing", all(act(**a)[0] == 200 for a in ({"pose": {"left_arm": 9, "head": -9}}, {"words": "x" * 500}, {"drawing": ["#..#", ".##."]})))
    check("stop", http_raw("POST", "/v1/stop")[1]["showing"] == "its own mood")
    check("unknown names are refused with a list", act(eyes="laser")[0] == 400 and "sleepy" in act(eyes="laser")[1]["error"])
    check("built-in object names are refused", act(eyes="constructor")[0] == 400 and act(move="__proto__")[0] == 400)
    check("bad input is refused", http_raw("POST", "/v1/act", "{oops")[0] == 400 and http_raw("POST", "/v1/act", "[1]")[0] == 400 and act(drawing="no")[0] == 400)
    check("websites are blocked", http_raw("POST", "/v1/act", "{}", Origin="https://evil.example")[0] == 403 and http_raw("GET", "/v1/status", Host="evil.example")[0] == 403)
    check("plain form posts are blocked", http_raw("POST", "/v1/act", "{}", Content_Type="text/plain")[0] == 415)
    check("nothing else is offered", http_raw("GET", "/")[0] == 404 and http_raw("POST", "/v1/update", "{}")[0] == 404)
    u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); u.connect(("192.0.2.1", 9)); ip = u.getsockname()[0]; u.close()     # sends nothing
    if ip.startswith("127."): print("SKIP not reachable from the network: this Mac is offline")
    else:
        try: socket.create_connection((ip, PORT), 2).close(); check("not reachable from the network", False)
        except OSError: check("not reachable from the network", True)

    msgs = [{"id": 1, "method": "initialize", "params": {"protocolVersion": "2025-06-18"}}, {"method": "notifications/initialized"}, {"id": 2, "method": "tools/list"},
            {"id": 3, "method": "tools/call", "params": {"name": "eilik_act", "arguments": {"eyes": "star", "move": "cheer"}}},
            {"id": 4, "method": "tools/call", "params": {"name": "eilik_act", "arguments": {"move": "fly"}}}, {"id": 5, "method": "nope"}]
    talk = lambda port: {m["id"]: m for m in map(json.loads, subprocess.run([app, "--mcp", str(port)], input="".join(json.dumps({"jsonrpc": "2.0", **m}) + "\n" for m in msgs), capture_output=True, text=True, timeout=40).stdout.splitlines())}
    r = talk(PORT)
    check("MCP: starts and lists tools", len(r) == 5 and [t["name"] for t in r[2]["result"]["tools"]] == ["eilik_status", "eilik_act", "eilik_stop"], r)
    check("MCP: act works", not r[3]["result"]["isError"] and "AI agent" in r[3]["result"]["content"][0]["text"], r[3])
    check("MCP: mistakes are explained", r[4]["result"]["isError"] and "wiggle" in r[4]["result"]["content"][0]["text"] and r[5]["error"]["code"] == -32601)
    check("MCP: says so when the app is closed", "turn on" in talk(1)[3]["result"]["content"][0]["text"])

    class Fake(http.server.BaseHTTPRequestHandler):      # stands in for Ollama
        def log_message(self, *a): pass
        def do_POST(self):
            m = json.loads(self.rfile.read(int(self.headers["Content-Length"])))["messages"]
            done = m[-1]["role"] == "tool"
            msg = {"role": "assistant", "content": "Hi there!" if done and '"ok": true' in m[-1]["content"] else "", **({} if done else {"tool_calls": [{"function": {"name": "eilik_act", "arguments": {"eyes": "happy", "move": "wave"}}}]})}
            d = json.dumps({"message": msg}).encode(); self.send_response(200); self.send_header("Content-Length", str(len(d))); self.end_headers(); self.wfile.write(d)
    f = http.server.HTTPServer(("127.0.0.1", 0), Fake); threading.Thread(target=f.serve_forever, daemon=True).start()
    o = subprocess.run([sys.executable, "-B", os.path.join(os.path.dirname(__file__), "../agents/ollama_eilik.py"), "tiny"], input="hello\n", capture_output=True, text=True, timeout=30,
                       env={**os.environ, "EILIK_URL": f"http://127.0.0.1:{PORT}", "OLLAMA_URL": f"http://127.0.0.1:{f.server_port}"})
    check("downloaded models can act", "Hi there!" in o.stdout and http_raw("GET", "/v1/status")[1]["showing"] == "tiny", o.stdout + o.stderr)

    jar = os.path.join(os.path.dirname(__file__), "../minecraft-mod")
    src = open(jar + "/src/eilikmod/Reactions.java").read()
    import re
    sent = re.findall(r'"((?:\\"\w+\\":(?:\\"[^"\\]*\\"|[\d.]+),?)+)"', src)
    ok = [act(**json.loads("{" + x.replace('\\"', '"').strip(",") + "}"))[0] for x in sent]
    check(f"all {len(sent)} Minecraft reactions are understood", len(sent) >= 14 and set(ok) == {200}, list(zip(ok, sent)))
finally:
    p.terminate(); p.wait()
print("ALL PASS" if not bad else "FAILED"); sys.exit(bool(bad))
