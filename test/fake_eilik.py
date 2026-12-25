"""Pretends to be Eilik on a virtual serial port and checks everything the app sends.
Usage: python3 test/fake_eilik.py "Eilik Playroom.app/Contents/MacOS/EilikPlayroom"
"""
import math, os, pty, select, struct, subprocess, sys, time, tty

LIMITS = {1: (1150, 1850), 2: (1150, 1850), 3: (1350, 1650), 4: (1300, 1700)}
# model, firmware, boot version, status. The first was read from a real Eilik that was stuck.
STATES = {"update mode": (0x1925B, 2, 3, 0xFF), "update mode, bad card": (0x1925B, 2, 3, 5), "update mode, checking": (0x1925B, 2, 3, 3),
          "bad card": (0x1925B, 13, 0, 9), "other robot": (0x3E9388, 1, 0, 0xFE)}
SAYS = {"update mode": "stuck in update mode. Its memory card is fine", "update mode, bad card": "stuck in update mode, and it reports a problem",
        "update mode, checking": "still checking its memory card", "bad card": "Eilik reports a problem with its memory card", "other robot": "different robot model"}
ck = lambda b: 255 - sum(b) % 256


def frame(cmd, data):
    n = len(data) + 4
    body = bytes([n & 255, n >> 8, cmd]) + bytes(data)
    return b"\xaa\xaa\xaa" + body + bytes([ck(body)])


# Captured packets from the protocol page keep this fake honest.
assert frame(0x01, []) == bytes.fromhex("AAAAAA040001FA")
assert frame(0xA1, []) == bytes.fromhex("AAAAAA0400A15A")
assert frame(0xA2, [1]) == bytes.fromhex("AAAAAA0500A20157")


def run(app, mode):
    master, slave = pty.openpty()
    tty.setraw(master); tty.setraw(slave)
    tune, hands = mode == "motor music", mode == "hands on the arms"
    own = mode == "lifted up"
    gap, step, gaps = (0.03, 120, []) if tune else (0.03 if hands else 0.08, 260, [])
    p = subprocess.Popen([app, "--tunetest" if tune else "--gametest" if hands else "--holdtest" if own else "--selftest", os.ttyname(slave)], stdout=subprocess.PIPE, text=True)
    pos = {i: 0 if mode == "wedged" else 1500 for i in LIMITS}
    if mode == "arms hanging down": pos.update({1: 2260, 2: 808})      # where a real Eilik rests them
    seen, errors, buf, last_motor, last = {}, [], b"", 0, None
    began, told = time.monotonic(), []
    shown, broke, back, nextown = b"", None, [], 2.0       # lifted up every two seconds: its own system panics
    while p.poll() is None:
        if not select.select([master], [], [], 0.05)[0]:
            continue
        buf += os.read(master, 4096)
        while len(buf) >= 5:
            if buf[:3] != b"\xaa\xaa\xaa":
                errors.append("bad header"); buf = b""; break
            n = int.from_bytes(buf[3:5], "little")
            if len(buf) < n + 3:
                break
            f, buf = buf[:n + 3], buf[n + 3:]
            cmd, data = f[5], f[6:-1]
            seen[cmd] = seen.get(cmd, 0) + 1
            if own:
                at = time.monotonic() - began
                if at > nextown and nextown < 7: nextown += 2; shown = b"own"; pos[1], pos[2] = 2260, 808; broke = at
                if cmd == 0xA4: shown = data
                if broke and shown == b"\x3c" * 1024 and abs(pos[1] - 1400) < 5 and abs(pos[2] - 1600) < 5: back.append(at - broke); broke = None
            last = cmd
            if ck(f[3:-1]) != f[-1]: errors.append("bad checksum")
            if cmd not in (0x01, 0xA1, 0xA2, 0xA4, 0xA6): errors.append(f"FORBIDDEN command {cmd:#x}")
            if cmd == 0xA6 and data != b"\0": errors.append("A6 with a value other than 0")
            if cmd == 0xA4 and len(data) != 1024: errors.append("bad display size")
            if hands and cmd == 0xA1:           # someone moves the arms, also past the limits
                t = time.monotonic() - began
                if 0.6 < t < 4: pos[1], pos[2] = 1500 + int(450 * math.sin(t * 5)), 1500 + int(300 * math.sin(t * 3))
            if hands and cmd == 0xA2 and time.monotonic() - began < 4:
                for i in range(data[0]):
                    m, v = data[1 + i * 3], int.from_bytes(data[2 + i * 3:4 + i * 3], "little")
                    if m > 2: errors.append("moved the body or head")
                    elif v != pos[m]: errors.append(f"pushed against the hand: {pos[m]} to {v}")
                told.append(1)
            elif cmd == 0xA2:
                now = time.monotonic()
                if now - last_motor < gap: errors.append("motor packets too fast")
                if last_motor: gaps.append(now - last_motor)
                last_motor = now
                for i in range(data[0]):
                    m, v = data[1 + i * 3], int.from_bytes(data[2 + i * 3:4 + i * 3], "little")
                    low, high = min(LIMITS[m][0], pos[m]), max(LIMITS[m][1], pos[m])      # beyond the limits only on the way back
                    if not low <= v <= high: errors.append(f"motor {m} out of range: {v}")
                    if abs(v - pos[m]) > (260 if gaps and gaps[-1] > 0.08 else step): errors.append(f"motor {m} jumped {pos[m]} to {v}")
                    pos[m] = v
            if mode == "silent": continue
            # Overlap check: nothing may arrive while a command is still being handled.
            time.sleep(0.003)
            if buf or select.select([master], [], [], 0)[0]: errors.append("sent before the ACK")
            if cmd == 0x01:       # laid out like a real answer
                model, firmware, boot, status = STATES.get(mode, (0x1925B, 13, 0, 0xFE))
                r = frame(1, b"\x94\xda4424\x0e\0H090" + struct.pack("<IIIB", model, firmware, boot, status) + bytes(9))
            elif cmd == 0xA1: r = frame(0xA1, bytes([4]) + b"".join(bytes([i]) + v.to_bytes(2, "little") for i, v in pos.items()))
            else: r = frame(cmd, [1])
            os.write(master, r)
    out = p.stdout.read()
    print(f"[{mode}] commands:", {hex(k): v for k, v in seen.items()}, "| app said:", out.strip().replace("\n", " / "))
    if own:
        if len(back) != 3 or max(back, default=9) > 1.2: errors.append(f"did not take control back quickly: {back}")
        else: print("   back in control after", ", ".join(f"{x:.1f}s" for x in back))
    if hands:
        if len(told) < 30: errors.append("the arms did not follow")
        if set(pos.values()) != {1500}: errors.append(f"did not return to centre: {pos}")
        if int(out.split()[-1]) < 60: errors.append("too few arm reports")
    if tune:
        if set(pos.values()) != {1500}: errors.append(f"did not return to centre: {pos}")
        if seen.get(0xA2, 0) < 40: errors.append("too few motor steps")
        if not any(g > 1.3 for g in gaps): errors.append("the motors never got a rest")
    if mode in ("normal", "arms hanging down"):
        if set(pos.values()) != {1500}: errors.append(f"did not return to centre: {pos}")
        if last != 0xA6: errors.append("did not hand the screen back")
        if seen.get(0xA4, 0) < 60 or seen.get(0xA2, 0) < 15: errors.append("too few frames")
        if "state on" not in out: errors.append("never connected")
    if mode in STATES and (set(seen) != {1} or SAYS[mode] not in out or "state on" in out): errors.append("wrong diagnosis, or did more than ask")
    if mode == "silent" and (set(seen) != {1} or "didn't answer like Eilik" not in out): errors.append("talked to a silent device")
    if mode == "wedged" and (0xA2 in seen or "motors aren't answering" not in out): errors.append("missed the motor fault")
    for e in sorted(set(errors)): print("  FAIL", e, f"x{errors.count(e)}")
    return not errors


from concurrent.futures import ThreadPoolExecutor
modes = ["normal", "arms hanging down", "lifted up", "silent", "wedged", "motor music", "hands on the arms", *STATES]
with ThreadPoolExecutor(2) as pool:      # two at a time keeps the timing checks honest
    ok = list(pool.map(lambda m: run(sys.argv[1], m), modes))
print("ALL PASS" if all(ok) else "FAILED")
sys.exit(not all(ok))
