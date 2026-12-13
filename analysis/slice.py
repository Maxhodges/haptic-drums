#!/usr/bin/env python3
"""slice.py: cuts a recording of a haptic-gen batch into one WAV per sound.

    python3 -I analysis/slice.py recording.wav gen-7.csv [slices/] [--grid 4]

The recording is the batch as a contact mic and an air mic heard it, mono or stereo (both channels are
kept), 16, 24 or 32-bit PCM (what the wave module reads; convert a float file first: afconvert -d LEI16
in.wav out.wav). The CSV is what haptic-gen wrote. The three sync clicks (12 ms of 1 kHz, 250 ms apart)
come out of the plate as a ring near 1945 Hz, so the recording is scanned for that band and for 1 kHz,
and the first place where three spikes sit 250 ms apart is the first click. The closing clicks are
looked for where the CSV says they should be, and if found the times in between are stretched to match.
Each sound is cut from its start to the next sound's start, so its ring-down is included, and written as
<index>-<class>-<seed>.wav. Slices that are near-silent are reported: the sound may not have come out,
or the alignment may be off.

--grid <seconds> also writes gen-7-grid.wav: every sound in a cell of exactly that length, in order, so a
sampler's beat or division slicing cuts it on the sounds (4 s is two bars at 120 bpm). A sound longer
than the cell is cut there with a 10 ms fade; a shorter one is padded with silence.
"""
import math
import os
import struct
import sys
import wave


def read_wav(path):
    """Returns (rate, channels, sampwidth, raw frames bytes, a list of mixed-down samples as floats -1…1)."""
    w = wave.open(path, "rb")
    rate, ch, sw, n = w.getframerate(), w.getnchannels(), w.getsampwidth(), w.getnframes()
    raw = w.readframes(n)
    w.close()
    if sw == 2:
        vals = struct.unpack("<%dh" % (n * ch), raw)
        scale = 32768.0
    elif sw == 4:
        vals = struct.unpack("<%di" % (n * ch), raw)
        scale = 2147483648.0
    elif sw == 3:
        vals = [int.from_bytes(raw[i:i + 3], "little", signed=True) for i in range(0, len(raw), 3)]
        scale = 8388608.0
    else:
        sys.exit("slice.py: %d-byte samples are not supported; convert to 16-bit PCM first." % sw)
    if ch == 1:
        mix = [v / scale for v in vals]
    else:
        mix = [sum(vals[i:i + ch]) / (scale * ch) for i in range(0, len(vals), ch)]
    return rate, ch, sw, raw, mix


def band_envelope(mix, rate, hz, win=0.008, hop=0.004):
    """Goertzel power in a band, one value per hop: how much of `hz` is in each short window."""
    n = int(rate * win)
    h = max(1, int(rate * hop))
    k = round(n * hz / rate)
    w = 2 * math.pi * k / n
    coeff = 2 * math.cos(w)
    out = []
    for s in range(0, len(mix) - n, h):
        s1 = s2 = 0.0
        for x in mix[s:s + n]:
            s0 = x + coeff * s1 - s2
            s2 = s1
            s1 = s0
        out.append(s1 * s1 + s2 * s2 - coeff * s1 * s2)
    return out, hop


def find_triplet(env, hop, near=None, window=0.5):
    """The time of the first of three spikes 250 ms apart. With `near`, the best such triplet within
    ±window seconds of it. Returns (time, score relative to the envelope's typical level) or None."""
    d = round(0.25 / hop)
    floor = sorted(env)[len(env) // 2] + 1e-12
    scores = []
    lo, hi = 0, len(env) - 2 * d
    if near is not None:
        lo = max(0, int((near - window) / hop))
        hi = min(hi, int((near + window) / hop))
    # Each spike may land a hop or two off its nominal place (frame timing, a contact mic's sharp clicks),
    # so every position is read as the strongest value within ±2 hops (±8 ms).
    tol = 2

    def at(j):
        return max(env[max(0, j - tol):j + tol + 1]) / floor

    for i in range(lo, hi):
        scores.append((min(at(i), at(i + d), at(i + 2 * d)), i))
    if not scores:
        return None
    best = max(scores)
    if best[0] < 8:
        return None
    if near is not None:
        return best[1] * hop, best[0]
    # The first triplet that is at least half as strong as the best one, so an echo or the closing clicks
    # never win over the opening ones.
    for sc, i in scores:
        if sc >= best[0] / 2:
            # refine to the strongest point within ±20 ms
            j0, j1 = max(0, i - round(0.02 / hop)), min(len(env) - 2 * d, i + round(0.02 / hop))
            j = max(range(j0, j1), key=lambda j: min(env[j], env[j + d], env[j + 2 * d]))
            return j * hop, sc
    return None


def fade_tail(data, ch, sw, frames):
    """The last `frames` frames of PCM bytes faded linearly to silence."""
    n = len(data) // (ch * sw)
    if frames <= 0 or n == 0:
        return data
    frames = min(frames, n)
    head = data[:(n - frames) * ch * sw]
    tail = bytearray(data[(n - frames) * ch * sw:])
    for f in range(frames):
        g = 1 - (f + 1) / frames
        for c in range(ch):
            o = (f * ch + c) * sw
            if sw == 2:
                v = struct.unpack_from("<h", tail, o)[0]
                struct.pack_into("<h", tail, o, int(v * g))
            elif sw == 3:
                v = int.from_bytes(tail[o:o + 3], "little", signed=True)
                tail[o:o + 3] = int(v * g).to_bytes(3, "little", signed=True)
            else:
                v = struct.unpack_from("<i", tail, o)[0]
                struct.pack_into("<i", tail, o, int(v * g))
    return head + bytes(tail)


def main():
    args = sys.argv[1:]
    grid = None
    if "--grid" in args:
        i = args.index("--grid")
        try:
            grid = float(args[i + 1])
        except (IndexError, ValueError):
            sys.exit("slice.py: --grid needs the cell length in seconds, e.g. --grid 4")
        del args[i:i + 2]
    if len(args) < 2:
        sys.exit(__doc__)
    wav, csv = args[0], args[1]
    base = os.path.splitext(os.path.basename(csv))[0]
    outdir = args[2] if len(args) > 2 else base + "-slices"
    rows, end = [], None
    for line in open(csv):
        p = line.rstrip("\n").split(",", 5)
        if p[0] == "index" or len(p) < 5:
            continue
        if p[0] == "end":
            end = float(p[3])
        else:
            rows.append(dict(index=int(p[0]), cls=p[1], seed=p[2], start=float(p[3]), dur=float(p[4]), params=p[5] if len(p) > 5 else ""))
    if not rows:
        sys.exit("slice.py: no sounds in %s" % csv)

    rate, ch, sw, raw, mix = read_wav(wav)
    print("%s: %.1f s, %d channel%s, %d Hz" % (wav, len(mix) / rate, ch, "s" if ch > 1 else "", rate))
    ring, hop = band_envelope(mix, rate, 1945)
    burst, _ = band_envelope(mix, rate, 1000)
    env = [max(a, b) for a, b in zip(ring, burst)]

    first = find_triplet(env, hop)
    if first is None:
        sys.exit("slice.py: no sync clicks found (three spikes 250 ms apart near 1945 Hz or 1 kHz).")
    t0, score = first
    stretch = 1.0
    print("first click at %.3f s (%.0f× the band's median)" % (t0, score))
    if end is not None:
        closing = find_triplet(env, hop, near=t0 + end)
        if closing is None:
            print("closing clicks not found near %.3f s; using the CSV times as they are" % (t0 + end))
        else:
            tc, sc = closing
            stretch = (tc - t0) / end
            print("closing clicks at %.3f s, expected %.3f s: %+.0f ms, times stretched by %.5f" % (tc, t0 + end, (tc - t0 - end) * 1000, stretch))

    os.makedirs(outdir, exist_ok=True)
    frame_bytes = ch * sw

    def rec_time(s):
        return t0 + s * stretch

    def rms(a, b):
        a, b = max(0, int(a * rate)), min(len(mix), int(b * rate))
        if b <= a:
            return 0.0
        return math.sqrt(sum(x * x for x in mix[a:b]) / (b - a))

    # The quiet stretch between the clicks' ring and the first sound gives the noise floor.
    floor = rms(t0 + 0.9, t0 + 1.4) + 1e-9
    quiet = []
    cells = []
    cut = 0
    for i, r in enumerate(rows):
        a = rec_time(r["start"])
        b = rec_time(rows[i + 1]["start"]) if i + 1 < len(rows) else (rec_time(end) - 0.02 if end is not None else a + r["dur"] + 1.0)
        fa, fb = max(0, int(a * rate)), min(len(mix), int(b * rate))
        name = "%d-%s-%s.wav" % (r["index"], r["cls"], r["seed"])
        w = wave.open(os.path.join(outdir, name), "wb")
        w.setnchannels(ch)
        w.setsampwidth(sw)
        w.setframerate(rate)
        w.writeframes(raw[fa * frame_bytes:fb * frame_bytes])
        w.close()
        if grid:
            n = int(grid * rate)
            cell = raw[fa * frame_bytes:min(fb, fa + n) * frame_bytes]
            if fb - fa > n:
                cell = fade_tail(cell, ch, sw, int(0.01 * rate))
                cut += 1
            cells.append(cell + bytes(n * frame_bytes - len(cell)))
        # The loudest 0.3 s of the sound: a swell's first 0.3 s is silent by design.
        level = max(rms(x, x + 0.3) for x in [a + k * 0.3 for k in range(max(1, int((r["dur"] + 0.1) / 0.3)))])
        if level < 3 * floor:
            quiet.append((name, level / floor))
    print("%d slices written to %s/" % (len(rows), outdir))
    if grid:
        name = base + "-grid.wav"
        w = wave.open(name, "wb")
        w.setnchannels(ch)
        w.setsampwidth(sw)
        w.setframerate(rate)
        w.writeframes(b"".join(cells))
        w.close()
        print("%s: %d cells of %g s, %d cut short with a fade" % (name, len(cells), grid, cut))
    for name, ratio in quiet:
        print("  near-silent: %s (%.1f× the noise floor)" % (name, ratio))


if __name__ == "__main__":
    main()
