#!/usr/bin/env python3
"""Boot test scenarios for tb/boot/tb_boot.sv. Writes build/boot/<name>.scn (stimulus), <name>.exp (expected UART text), <name>.meta.
Images are signed with the TEST key (scripts/boot_testkey.py). LMS leaves are one-time: every signature below uses its own q (assert).
Stimulus lines: B <n> <n hex bytes>   send bytes at 16 clocks/bit | E <hex byte> one byte with a framing error | G <clocks> idle | N <count> wait until the UART text has <count> bytes
                R               reset pulse (rollback counter survives) | W <hex> wait until the mailbox equals the value."""
import sys, struct, hashlib, pathlib
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import boot_testkey as T

OUT = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "build/boot")
PAYLOAD = (OUT / "payload.bin").read_bytes()
WIN, WIN_END = 0x10001800, 0x10003800
used_q = {}

def bline(d): return "B %d %s" % (len(d), " ".join("%02x" % x for x in d))

def image(version=1, payload=PAYLOAD, load=WIN, entry=None, q=0, magic=0x31585541, fmt=1, plen=None, tag=b"main", sig_len=2508, flip=None, **kw):
    entry = load if entry is None else entry
    plen = len(payload) if plen is None else plen
    assert (tag, q) not in used_q, "LMS leaf reused: %s" % ((tag, q),)
    used_q[(tag, q)] = 1
    hdr = struct.pack("<8I", magic, fmt, version, plen, load, entry, sig_len, 0) + hashlib.sha256(payload).digest()
    sig = T.sign(hdr, q, tag)
    return hdr, sig, payload

def wire(img, tamper=None):
    hdr, sig, pl = [bytearray(x) for x in img]
    if tamper == "payload": pl[len(pl) // 2] ^= 0x10
    if tamper == "sig_y": sig[40 + 5 * 32 + 3] ^= 0x01
    if tamper == "sig_q": sig[0:4] = (2048).to_bytes(4, "big")
    if tamper == "sig_path": sig[-5] ^= 0x80
    if tamper == "hdr_version": hdr[8] ^= 0x01            # header changed after signing
    return bytes(hdr + sig + pl)

class S:
    def __init__(s, name, roll_init=0):
        s.name, s.lines, s.exp, s.roll_init, s.roll_exp = name, ["N 5", "G 3000"], "BOOT\n", roll_init, roll_init
    def send(s, data, wait_text=None):
        s.lines.append(bline(data))
        if wait_text is not None:
            s.exp += wait_text; s.lines.append("N %d" % len(s.exp))
            s.lines.append("G 3000")
    def reset(s):
        s.lines.append("R"); s.exp += "BOOT\n"; s.lines.append("N %d" % len(s.exp)); s.lines.append("G 3000")
    def finish(s, mbox, text="", roll=None):
        s.exp += text
        s.lines.append("W %08X" % mbox)
        if roll is not None: s.roll_exp = roll
        (OUT / (s.name + ".scn")).write_text("\n".join(s.lines) + "\n")
        (OUT / (s.name + ".exp")).write_text(s.exp)
        (OUT / (s.name + ".meta")).write_text("%d %d\n" % (s.roll_init, s.roll_exp))

OKT = "OK\n"; GOOD_TAIL = "OK\nPAYLOAD\nLOCKED\n"; PASS = 0x600D600D
def fail(c): return "FAIL %02X\n" % c

# 1 plain boot
s = S("ok"); s.send(wire(image(version=1, q=0))); s.finish(PASS, GOOD_TAIL, roll=1)
# 2.. single and double failures followed by a good image
def group(name, steps, version=2, roll_init=0):
    s = S(name, roll_init)
    for img, tamper, code in steps: s.send(wire(img, tamper), fail(code))
    s.send(wire(image(version=version, q=31 - len(used_q) % 1, **{}))) if False else None
    return s
qn = [1]
def nq(): v = qn[0]; qn[0] += 1; return v
def good(version): return wire(image(version=version, q=nq()))

s = S("fail_hdr1"); s.send(wire(image(magic=0x12345678, q=nq())), fail(3)); s.send(wire(image(fmt=2, q=nq())), fail(4)); s.send(good(2)); s.finish(PASS, GOOD_TAIL, roll=2)
s = S("fail_hdr2"); s.send(wire(image(plen=0, q=nq())), fail(7)); s.send(wire(image(plen=0x2001, q=nq())), fail(7)); s.send(wire(image(load=0x10003800 - 4, plen=8, payload=PAYLOAD[:8] if len(PAYLOAD) >= 8 else PAYLOAD, q=nq())), fail(5)); s.send(good(3)) if False else None
s.finish(0xB0070005, "HALT\n", roll=0)
s = S("fail_hdr3"); s.send(wire(image(entry=WIN + len(PAYLOAD), q=nq())), fail(6)); s.send(wire(image(load=WIN - 4, q=nq())), fail(5)); s.send(good(4)); s.finish(PASS, GOOD_TAIL, roll=4)
s = S("fail_auth1"); s.send(wire(image(q=nq()), "payload"), fail(8)); s.send(wire(image(q=nq()), "sig_y"), fail(9)); s.send(good(5)); s.finish(PASS, GOOD_TAIL, roll=5)
s = S("fail_auth2"); s.send(wire(image(q=nq()), "sig_q"), fail(11)); s.send(wire(image(q=nq()), "hdr_version"), fail(9)); s.send(good(6)); s.finish(PASS, GOOD_TAIL, roll=6)
s = S("fail_auth3"); s.send(wire(image(q=nq()), "sig_path"), fail(9)); s.send(wire(image(q=nq(), tag=b"other")), fail(9)); s.send(good(7)); s.finish(PASS, GOOD_TAIL, roll=7)
# address arithmetic that wraps around 2^32 must not pass the range check; then a UART framing error inside the header
s = S("fail_overflow"); s.send(wire(image(load=0xFFFFFFF8, plen=16, payload=PAYLOAD[:16], entry=0xFFFFFFF8, q=nq())), fail(5)); s.send(wire(image(load=0xFFFFFFFC, plen=0x2000, payload=PAYLOAD, entry=0xFFFFFFFC, q=nq())), fail(5)); s.send(good(3)); s.finish(PASS, GOOD_TAIL, roll=3)
w = wire(image(q=nq())); s = S("fail_rx"); s.lines.append(bline(w[:10])); s.lines.append("E %02x" % w[10]); s.lines.append(bline(w[11:])); s.exp += fail(1); s.lines.append("N %d" % len(s.exp)); s.lines.append("G 3000"); s.send(good(2)); s.finish(PASS, GOOD_TAIL, roll=2)
# three failures: terminal HALT with the last reason, payload never runs
s = S("halt"); s.send(wire(image(magic=0, q=nq())), fail(3)); s.send(wire(image(q=nq()), "payload"), fail(8)); s.send(wire(image(q=nq()), "sig_y")); s.exp += fail(9) + "HALT\n"
s.lines.append("W B0070009"); (OUT / "halt.scn").write_text("\n".join(s.lines) + "\n"); (OUT / "halt.exp").write_text(s.exp); (OUT / "halt.meta").write_text("0 0\n")
# truncated image: idle timeout, then a good image
w = wire(image(q=nq())); s = S("timeout"); s.send(w[:2000]); s.exp += fail(2); s.lines.append("N %d" % len(s.exp)); s.lines.append("G 3000"); s.send(good(2)); s.finish(PASS, GOOD_TAIL, roll=2)
# exact fit of the image window
big = PAYLOAD + bytes(0x2000 - len(PAYLOAD)); s = S("maxsize"); s.send(wire(image(payload=big, q=nq()))); s.finish(PASS, GOOD_TAIL, roll=1)
# anti-rollback across resets (the counter survives): v5, reset, v3 refused, v5 again accepted (equal is allowed), reset, v7
s = S("rollback"); s.send(good(5)); s.lines.append("W 600D600D"); s.exp += GOOD_TAIL; s.lines.append("N %d" % len(s.exp)); s.lines.append("G 3000")
s.reset(); s.send(wire(image(version=3, q=nq())), fail(10)); s.send(good(5)); s.lines.append("W 600D600D"); s.exp += GOOD_TAIL; s.lines.append("N %d" % len(s.exp)); s.lines.append("G 3000")
s.reset(); s.send(good(7)); s.finish(PASS, GOOD_TAIL, roll=7)
# counter preset at power-on: version below it refused, equal accepted
s = S("rollback_init", roll_init=9); s.send(wire(image(version=8, q=nq())), fail(10)); s.send(good(9)); s.finish(PASS, GOOD_TAIL, roll=9)
# reset in the middle of a download, then a good image: nothing was committed
w = wire(image(q=nq())); s = S("reset_mid"); s.lines.append(bline(w[:1500])); s.lines.append("G 2000"); s.reset(); s.send(good(1)); s.finish(PASS, GOOD_TAIL, roll=1)
# reset after a complete, valid download but before the hand-over finished is covered by the single commit order (counter, record, lock, jump);
# a reset in the middle of the payload download:
w = wire(image(q=nq())); s = S("reset_payload"); s.lines.append(bline(w[:2600])); s.lines.append("G 2000"); s.reset(); s.send(good(1)); s.finish(PASS, GOOD_TAIL, roll=1)
# The system demonstration as the signed payload: boot text, then the demo's own transcript (no counters: the payload variant skips them)
DEMO = (OUT / "payload_demo.bin").read_bytes(); HANG = (OUT / "payload_hang.bin").read_bytes()
DEMO_TEXT = ("AURELION-X DEMO\nID A0E10001 00000700\nOK cpu\nOK mem\nOK irq\nOK dsp\nOK noc\nOK aes\nOK tamper\nLOCKED\nDEMO PASS\n")
s = S("demo"); s.send(wire(image(payload=DEMO, q=nq()))); s.finish(PASS, "OK\n" + DEMO_TEXT, roll=1)
# the boot ROM arms the watchdog; a payload that never feeds it is reset by it and the ROM starts again (counter kept, lock cleared by the reset)
s = S("wdt_hang"); s.send(wire(image(payload=HANG, version=1, q=nq())), "OK\nHANG\n")
s.exp += "BOOT\n"; s.lines.append("N %d" % len(s.exp)); s.lines.append("G 3000")
s.send(good(2)); s.finish(PASS, GOOD_TAIL, roll=2)
# HALT keeps feeding the watchdog: 18M clocks (longer than the 16.7M timeout) must not bring a second BOOT
s = S("halt_hold"); s.send(wire(image(magic=0, q=nq())), fail(3)); s.send(wire(image(magic=0, q=nq())), fail(3)); s.send(wire(image(magic=0, q=nq()))); s.exp += fail(3) + "HALT\n"
s.lines.append("N %d" % len(s.exp)); s.lines.append("G 18000000"); s.lines.append("W B0070003")
(OUT / "halt_hold.scn").write_text("\n".join(s.lines) + "\n"); (OUT / "halt_hold.exp").write_text(s.exp); (OUT / "halt_hold.meta").write_text("0 0\n")
print("scenarios:", sorted(p.stem for p in OUT.glob("*.scn")))
