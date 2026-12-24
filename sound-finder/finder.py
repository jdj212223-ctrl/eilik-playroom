"""Eilik Sound Finder: watch and hear Eilik's built-in reactions on this Mac.
Reads the files that came with the EnergizeLab app. Never talks to the robot, changes nothing.
Run: python3 finder.py   then open the address it prints."""
import base64, bz2, glob, http.server, json, os, struct, sys

B = "/Applications/EnergizeLab.app/Contents/Frameworks/resource/EL/format_bz/"
BYTES_PER_SECOND = 16164 * 4
# Names are guesses from looking at the faces.
GROUPS = {"6/07": "Dance songs (sunglasses)", "2/01": "Normal mood", "2/02": "Happy mood", "2/03": "Angry mood", "2/04": "Sad mood",
          "2/11": "Normal: activities", "2/12": "Happy: activities", "2/13": "Angry: activities", "2/14": "Sad: activities",
          "0/00": "Basic faces", "0/01": "Waking, sleeping, start-up", "0/02": "Battery and charging", "0/03": "Menu", "0/04": "Settings", "0/06": "Big faces",
          "1/11": "Touch and tricks 1", "1/12": "Touch and tricks 2", "1/13": "Touch and tricks 3",
          "3/01": "With another robot 1", "3/02": "With another robot 2", "3/03": "With another robot 3", "3/04": "With another robot 4",
          "3/05": "With another robot 5", "4/01": "Touch my head game", "4/02": "Timer", "4/04": "Repeat-after-me and laughing", "4/05": "Bomb and timer game",
          "4/06": "Focus timer", "4/07": "Magic and hats", "4/08": "Shooting game", "4/09": "Fishing", "4/10": "Gifts and surprises", "4/18": "Space shooting game",
          "5/13": "Robot pair games", "5/14": "Robot pair games 2", "5/23": "Robot pair games 3", "5/24": "Robot pair games 4",
          "7/01": "Idle: normal", "7/02": "Idle: happy", "7/03": "Idle: angry", "7/04": "Idle: sad"}


def read(kind, i):
    with open(B + kind + "/" + i, "rb") as f:
        return bz2.decompress(f.read())


def face(i):
    d = read("e", i)
    if d[4]:
        return None                       # a second picture format that isn't worked out yet
    n, p, out = struct.unpack("<I", d[5:9])[0], 9, []
    for _ in range(n):
        s = struct.unpack("<H", d[p:p + 2])[0]
        q = d[p + 2:p + 2 + s]
        fb = b"".join(bytes([q[k + 1]]) * q[k] for k in range(0, s - 3, 2))
        out.append([struct.unpack("<H", q[-3:-1])[0], base64.b64encode(fb).decode()])
        p += 2 + s
    return out


def catalog():
    faces = {os.path.relpath(f, B + "e") for f in glob.glob(B + "e/*/*/*/*")}
    with open(B + "../firmware_info.json") as f:
        info = json.load(f)["resource"]
    sizes = {k[2:]: v["file_size"] for k, v in info.items() if k.startswith("w/")}
    rows = [{"id": i, "s": round(max(0, n - 44) / BYTES_PER_SECOND, 1), "face": i in faces} for i, n in sorted(sizes.items()) if os.path.exists(B + "w/" + i)]
    order = list(GROUPS)
    keys = sorted({r["id"][:4] for r in rows}, key=lambda k: (order.index(k) if k in order else 99, k))
    return [{"key": k, "name": GROUPS.get(k, "Group " + k), "items": [r for r in rows if r["id"][:4] == k]} for k in keys]


PAGE = """<!DOCTYPE html><html lang="en"><meta charset="utf-8"><title>Eilik Sound Finder</title><style>
*{box-sizing:border-box}body{margin:0;font:15px/1.4 ui-rounded,system-ui,sans-serif;color:#17263a;background:#cfe6ef;display:grid;grid-template-columns:270px 1fr;height:100vh}
nav{background:#ffca4d;overflow-y:auto;padding:16px 10px}h1{font-size:20px;margin:0 8px 12px}button{font:inherit;color:inherit;border:0;cursor:pointer;text-align:left}
nav button{display:flex;justify-content:space-between;gap:8px;width:100%;background:none;padding:8px 10px;border-radius:10px;font-weight:600}nav button[aria-current=true]{background:#fff}
main{display:grid;grid-template-rows:auto 1fr;min-height:0}#top{display:flex;gap:20px;align-items:center;padding:18px 22px}#top canvas{width:288px;height:144px;background:#0f1726;border-radius:24px;image-rendering:pixelated}
#now{font-size:20px;font-weight:700}#list{overflow-y:auto;padding:4px 22px 22px;display:grid;grid-template-columns:repeat(auto-fill,minmax(170px,1fr));gap:8px;align-content:start}
#list button{background:#fff;padding:10px 12px;border-radius:12px;border:2px solid transparent;font-weight:600;display:flex;justify-content:space-between}#list button[aria-pressed=true]{border-color:#1667c7;color:#1667c7}
button:focus-visible{outline:3px solid #1667c7}</style><nav><h1>Eilik Sound Finder</h1><div id="g"></div></nav>
<main><div id="top"><canvas id="c" width="128" height="64"></canvas><div><div id="now">Pick a reaction</div><div id="info">You'll see its face and hear its sound here, not on Eilik.</div></div></div><div id="list"></div></main>
<script>const D=__DATA__,$=i=>document.getElementById(i),au=new Audio();let tm,run=0;
const t=s=>s>=60?Math.floor(s/60)+':'+String(Math.floor(s%60)).padStart(2,'0'):s+' s';
function draw(b){const f=atob(b),x=$('c').getContext('2d'),m=x.createImageData(128,64);for(let y=0;y<64;y++)for(let i=0;i<128;i++){const X=127-i,Y=63-y,on=f.charCodeAt((Y>>3)*128+X)>>(Y&7)&1;m.data.set(on?[115,230,255,255]:[0,0,0,255],(y*128+i)*4)}x.putImageData(m,0,0)}
async function play(r,b){const me=++run;clearTimeout(tm);document.querySelectorAll('#list [aria-pressed]').forEach(e=>e.removeAttribute('aria-pressed'));b.setAttribute('aria-pressed',true);$('now').textContent=r.id;$('info').textContent=t(r.s);
 $('c').getContext('2d').clearRect(0,0,128,64);au.src='/w/'+r.id;au.play().catch(()=>{});if(!r.face){$('info').textContent+=', sound only';return}
 const f=await(await fetch('/e/'+r.id)).json();if(me!==run)return;if(!f){$('info').textContent+=', no picture available';return}let i=0;const step=()=>{if(me!==run||i>=f.length)return;draw(f[i][1]);tm=setTimeout(step,f[i++][0])};step()}
function show(g,b){document.querySelectorAll('nav [aria-current]').forEach(e=>e.removeAttribute('aria-current'));b.setAttribute('aria-current',true);
 $('list').replaceChildren(...g.items.map(r=>{const e=document.createElement('button');e.innerHTML='<span></span><span></span>';e.children[0].textContent=r.id.slice(5);e.children[1].textContent=t(r.s);e.onclick=()=>play(r,e);return e}))}
D.forEach((g,i)=>{const b=document.createElement('button');b.innerHTML='<span></span><span></span>';b.children[0].textContent=g.name;b.children[1].textContent=g.items.length;b.onclick=()=>show(g,b);$('g').append(b);if(!i)show(g,b)});</script></html>"""


def main():
    data = catalog()
    ids = {r["id"] for g in data for r in g["items"]}
    page = PAGE.replace("__DATA__", json.dumps(data)).encode()

    class H(http.server.BaseHTTPRequestHandler):
        def log_message(self, *a): pass

        def do_GET(self):
            kind, i = self.path[1:2], self.path[3:]
            try:
                if self.path == "/": body, ty = page, "text/html; charset=utf-8"
                elif kind == "w" and i in ids: body, ty = read("w", i), "audio/wav"
                elif kind == "e" and i in ids: body, ty = json.dumps(face(i)).encode(), "application/json"
                else: return self.send_error(404)
            except (OSError, struct.error, IndexError):
                return self.send_error(404)
            code, a, z = 200, 0, len(body) - 1
            rng = self.headers.get("Range", "")
            if kind == "w" and rng.startswith("bytes="):     # Safari only plays sound served in ranges
                x, _, y = rng[6:].partition("-")
                if x.isdigit(): a, z, code = int(x), min(z, int(y)) if y.isdigit() else z, 206
            self.send_response(code)
            self.send_header("Content-Type", ty); self.send_header("Accept-Ranges", "bytes"); self.send_header("Content-Length", str(max(0, z - a + 1)))
            if code == 206: self.send_header("Content-Range", f"bytes {a}-{z}/{len(body)}")
            self.end_headers()
            try: self.wfile.write(body[a:z + 1])
            except (BrokenPipeError, ConnectionResetError): pass

    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8765
    print(f"Eilik Sound Finder: http://127.0.0.1:{port}  (press Control-C to stop)", flush=True)
    http.server.ThreadingHTTPServer(("127.0.0.1", port), H).serve_forever()


if __name__ == "__main__":
    main()
