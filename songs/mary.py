# Writes songs/mary.mid: Mary Had a Little Lamb, one note at a time, for testing the motor on a plain melody.
import struct, os
def vlq(n):
    out = [n & 0x7f]; n >>= 7
    while n: out.append(0x80 | (n & 0x7f)); n >>= 7
    return bytes(reversed(out))
tpq = 480
E, D, C, G = 76, 74, 72, 79
tune = [(E,1),(D,1),(C,1),(D,1),(E,1),(E,1),(E,2),(D,1),(D,1),(D,2),(E,1),(G,1),(G,2),
        (E,1),(D,1),(C,1),(D,1),(E,1),(E,1),(E,1),(E,1),(D,1),(D,1),(E,1),(D,1),(C,4)]
name = b"Mary Had a Little Lamb"
ev = [(0, b"\xff\x03" + vlq(len(name)) + name), (0, b"\xff\x51\x03" + (600000).to_bytes(3, "big"))]   # 100 bpm
gap = tpq // 8          # a short silence between notes, so repeated notes separate
for k, beats in tune:
    ev.append((0, b"\x90" + bytes([k, 100]))); ev.append((tpq * beats - gap, b"\x80" + bytes([k, 0]))); ev.append((gap, b""))
body = b"".join(vlq(d) + b for d, b in ev if b) + vlq(0) + b"\xff\x2f\x00"
out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "mary.mid")
open(out, "wb").write(b"MThd" + struct.pack(">IHHH", 6, 0, 1, tpq) + b"MTrk" + struct.pack(">I", len(body)) + body)
print("wrote", out)
