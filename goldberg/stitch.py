# Stitches the Mutopia Goldberg MIDI files into one: Aria, 30 variations, Aria da capo, two seconds apart,
# with a marker naming each movement. Usage: python3 -I goldberg/stitch.py
import struct, os, sys
here = os.path.dirname(os.path.abspath(__file__))
src = os.path.join(here, "mutopia")
names = ["Aria", "Variatio 1 a 1 Clav.", "Variatio 2 a 1 Clav.", "Variatio 3 Canone all'Unisono", "Variatio 4",
 "Variatio 5 a 1 ovvero 2 Clav.", "Variatio 6 Canone alla Seconda", "Variatio 7 al tempo di Giga", "Variatio 8 a 2 Clav.",
 "Variatio 9 Canone alla Terza", "Variatio 10 Fughetta", "Variatio 11 a 2 Clav.", "Variatio 12 Canone alla Quarta",
 "Variatio 13 a 2 Clav.", "Variatio 14 a 2 Clav.", "Variatio 15 Canone alla Quinta, andante", "Variatio 16 Ouverture",
 "Variatio 17 a 2 Clav.", "Variatio 18 Canone alla Sesta", "Variatio 19 a 1 Clav.", "Variatio 20 a 2 Clav.",
 "Variatio 21 Canone alla Settima", "Variatio 22 alla breve", "Variatio 23 a 2 Clav.", "Variatio 24 Canone all'Ottava",
 "Variatio 25 a 2 Clav., adagio", "Variatio 26 a 2 Clav.", "Variatio 27 Canone alla Nona", "Variatio 28 a 2 Clav.",
 "Variatio 29 a 1 ovvero 2 Clav.", "Variatio 30 Quodlibet", "Aria da capo"]
files = ["bwv-988-aria.mid"] + ["bwv-988-v%02d.mid" % i for i in range(1, 31)] + ["bwv-988-aria.mid"]

def read_vlq(d, i):
    v = 0
    while True:
        b = d[i]; i += 1; v = (v << 7) | (b & 0x7f)
        if not b & 0x80: return v, i

def events_in_seconds(path):
    """Note on/off events of one file as (seconds, kind, key, vel), through its own tempo map."""
    d = open(path, "rb").read()
    assert d[:4] == b"MThd"
    hlen, fmt, ntr, div = struct.unpack(">IHHH", d[4:14])
    assert div & 0x8000 == 0
    i = 14 + hlen - 6
    raw = []   # (tick, order, kind, a, b)
    for t in range(ntr):
        assert d[i:i+4] == b"MTrk"; ln = struct.unpack(">I", d[i+4:i+8])[0]; tr = d[i+8:i+8+ln]; i += 8 + ln
        j = 0; tick = 0; running = 0
        while j < len(tr):
            dt, j = read_vlq(tr, j); tick += dt
            st = tr[j]; j += 1
            if st == 0xff:
                ty = tr[j]; j += 1; n, j = read_vlq(tr, j); body = tr[j:j+n]; j += n
                if ty == 0x51: raw.append((tick, 0, "tempo", int.from_bytes(body, "big"), 0))
                if ty == 0x2f: break
                continue
            if st in (0xf0, 0xf7): n, j = read_vlq(tr, j); j += n; continue
            if st < 0x80: j -= 1; st = running
            else: running = st
            kind = st & 0xf0
            a = tr[j]; j += 1
            b = 0 if kind in (0xc0, 0xd0) else tr[j]; j += 0 if kind in (0xc0, 0xd0) else 1
            if kind == 0x90 and b > 0: raw.append((tick, 1, "on", a, b))
            elif kind in (0x80, 0x90): raw.append((tick, 1, "off", a, 0))
    raw.sort(key=lambda e: (e[0], e[1]))
    spt = 0.5 / div; last = 0; t = 0.0; out = []
    for tick, _, kind, a, b in raw:
        t += (tick - last) * spt; last = tick
        if kind == "tempo": spt = a / 1e6 / div
        else: out.append((t, kind, a, b))
    return out

def vlq(n):
    out = [n & 0x7f]; n >>= 7
    while n: out.append(0x80 | (n & 0x7f)); n >>= 7
    return bytes(reversed(out))

# Output: one track, 1000 ticks per quarter at 60 bpm, so a tick is a millisecond.
events = []   # (ms, order, bytes)
events.append((0, 0, b"\xff\x51\x03" + (1000000).to_bytes(3, "big")))
events.append((0, 0, b"\xff\x03" + vlq(len(b"Goldberg Variations BWV 988")) + b"Goldberg Variations BWV 988"))
t0 = 0.0
for name, f in zip(names, files):
    ev = events_in_seconds(os.path.join(src, f))
    first = min(e[0] for e in ev); last = max(e[0] for e in ev)
    mark = name.encode()
    events.append((int(round(t0 * 1000)), 0, b"\xff\x06" + vlq(len(mark)) + mark))
    for t, kind, key, vel in ev:
        ms = int(round((t0 + t - first) * 1000))
        events.append((ms, 1 if kind == "off" else 2, bytes([0x80 if kind == "off" else 0x90, key, vel])))
    t0 += (last - first) + 2.0
    print("%-36s %5.1f s" % (name, last - first))
events.sort(key=lambda e: (e[0], e[1]))
body = b""; last = 0
for ms, _, b in events:
    body += vlq(ms - last) + b; last = ms
body += vlq(0) + b"\xff\x2f\x00"
out = os.path.join(here, "goldberg.mid")
with open(out, "wb") as fh:
    fh.write(b"MThd" + struct.pack(">IHHH", 6, 0, 1, 1000) + b"MTrk" + struct.pack(">I", len(body)) + body)
print("wrote", out, "%d:%02d" % (t0 // 60, t0 % 60), "%d KB" % (os.path.getsize(out) // 1024))
