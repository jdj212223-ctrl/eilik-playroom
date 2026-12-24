"""A pretend Eilik for the "Eilik's own speaker" feature. Never touches a real robot.
Usage: python3 test/fake_speaker.py "Eilik Playroom.app/Contents/MacOS/EilikPlayroom" [mode ...]"""
import bz2, json, os, pty, select, struct, subprocess, sys, time, tty

C = "/Applications/EnergizeLab.app/Contents/Frameworks/resource/EL/"
SONG = "w/6/07/03/01"
ORIGINAL = bz2.decompress(open(C + "format_bz/" + SONG, "rb").read())
ck = lambda b: ~sum(b) & 255


def frame(*d):
    b = struct.pack("<H", len(d) + 3) + bytes(d)
    return b"\xaa\xaa\xaa" + b + bytes([ck(b)])


def run(app, mode):
    m, s = pty.openpty(); tty.setraw(m); tty.setraw(s)
    p = subprocess.Popen([app, "--speakertest", os.ttyname(s)], stdout=subprocess.PIPE, text=True)
    files, history, errors, cmds = {SONG: (b"\xe7\x07\x0b\x16\x11\x28\x2f", ORIGINAL)}, [], [], {}
    update, asks, blocks, cur, buf, last = False, 0, 0, None, b"", time.monotonic()
    model = 0x1111 if mode == "wrong robot" else 0x1925B
    status = 9 if mode == "bad card" else 0xFE
    while p.poll() is None:
        if not select.select([m], [], [], 0.05)[0]: continue
        now = time.monotonic()
        pause = now - last
        buf += os.read(m, 65536); last = time.monotonic()
        while len(buf) >= 5:
            n = struct.unpack("<H", buf[3:5])[0] + 3
            if buf[:3] != b"\xaa\xaa\xaa": errors.append("bad header"); buf = b""; break
            if len(buf) < n: break
            f, buf = buf[:n], buf[n:]
            cmd, d, r = f[5], f[6:-1], None
            cmds[hex(cmd)] = cmds.get(hex(cmd), 0) + 1
            if ck(f[3:-1]) != f[-1]: errors.append("bad checksum")
            if cmd not in (1, 2, 3, 0xA1): errors.append(f"FORBIDDEN command {cmd:#x}"); continue
            # Every step starts with a ping after a pause: that is when "someone used the power switch".
            if cmd == 1 and pause > 0.3 and mode != "stuck": update, asks = False, 0
            if cmd == 1:                  # like a real one: the boot version is 0 outside update mode
                boot = 0 if not update or mode == "no boot version" else 1 if mode == "old boot" else 3
                r = frame(1, *(b"\x94\xda4424\x0e\0H090" + struct.pack("<III", model, 5 if mode == "old firmware" else 13, boot)), status, *bytes(9))
            if cmd == 0xA1 and not update: r = frame(0xA1, 4, *b"".join(bytes([i, 0xDC, 5]) for i in (1, 2, 3, 4)))
            if cmd == 2:
                if struct.unpack("<i", d[1:5])[0] != 13: errors.append("sent a different firmware version")
                asks += 1; update = True
                if asks > 1: r = frame(2)                                        # the first request only restarts it
            if cmd == 3:
                if not update: errors.append("wrote outside update mode")
                if d[0] == 1:
                    t = d[1:8]
                    if mode == "old boot": size, name = len(ORIGINAL), d[8:].decode("latin1")
                    else: size, name = struct.unpack("<I", d[8:12])[0], d[12:].decode("latin1")
                    if name != SONG: errors.append("touched another file " + name)
                    old = files.get(name)
                    same = old and old[0] == t and len(old[1]) == size
                    cur = None if same else [name, t, size, bytearray()]
                    r = frame(3, 1, 1 if same else 0)
                elif d[0] == 2:
                    blocks += 1; cur[3] += d[5:]
                    if len(cur[3]) != struct.unpack("<i", d[1:5])[0]: errors.append("blocks out of order")
                elif d[0] == 3:
                    good = len(cur[3]) == cur[2] and mode != "no confirm"
                    files[cur[0]] = (bytes(cur[1]), bytes(cur[3])); history.append(files[cur[0]])
                    r = frame(3, 3, 1 if good else 0)
                else: errors.append("unknown step")
            if r: os.write(m, r)
    out = p.stdout.read().strip().split("\n")
    print(f"[{mode}] {cmds}"); [print("   ", l) for l in out]
    has = lambda t: any(t in l for l in out)
    if mode in ("normal", "old boot"):
        if out != [x + ": ok" for x in ("check", "awake", "put", "awake", "restore", "awake")]: errors.append("a step failed")
        if len(history) != 2: errors.append("expected two writes")
        else:
            mine, back = history[0][1], history[1]
            if len(mine) != len(ORIGINAL) or mine[:44] != ORIGINAL[:44] or mine == ORIGINAL: errors.append("song file is wrong")
            if any(mine[44 + 5 * 16164 * 4:]): errors.append("the gap after a short song isn't silent")
            if back != (b"\xe7\x07\x0b\x16\x11\x28\x2f", ORIGINAL): errors.append("restore isn't identical")
    if mode == "stuck" and not has("awake: Eilik is still in update mode"): errors.append("missed being stuck")
    if mode == "old firmware" and not has("check: Eilik has firmware 5"): errors.append("accepted old firmware")
    if mode == "no boot version" and ("0x3" in cmds or not has("put: Eilik didn't report")): errors.append("wrote without knowing the boot version")
    if mode in ("wrong robot", "bad card", "old firmware") and (set(cmds) - {"0x1", "0xa1"}): errors.append("did something to the wrong or unready robot")
    if mode == "no confirm" and not has("put: Eilik didn't confirm"): errors.append("missed a failed write")
    for e in sorted(set(errors)): print("    FAIL", e)
    return not errors


if __name__ == "__main__":
    modes = sys.argv[2:] or ["normal", "old boot", "stuck", "wrong robot", "bad card", "no confirm", "old firmware", "no boot version"]
    ok = [run(sys.argv[1], m) for m in modes]
    print("ALL PASS" if all(ok) else "FAILED")
    sys.exit(not all(ok))
