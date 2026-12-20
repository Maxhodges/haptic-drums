"""Compose in gestures: a text score becomes timed events, played live on the trackpad through haptic-server.
Record the pad as it plays; the score file is the composition.

    python3 -I score/score.py score/sketch-1.txt --dry           list the events, check the six-partial budget
    python3 -I score/score.py score/sketch-1.txt                 play it on the pad (haptic-server must be running)

Options: --seed N (default 1)  --from SECONDS  --countdown SECONDS (default 3)  --level X (default 1)
         --sync (three 1 kHz clicks before and after, for lining a recording up)  --port N (default 57120)

A score line is a time, a gesture and key=value settings; # starts a comment.

    0:06   swell  hz=160 dur=12 level=0.5 attack=4 release=4
    +4     clicks dur=5 hz=150~4000 amp=0.1~0.6 gap=1~0.15

The time is seconds, m:ss.s, or +N after the previous line's time. A value is a number; lo~hi draws at random
between them for each event; a>b ramps from a to b over the gesture's dur; the two combine:
gap=0.5~2>0.05~0.2 is a random gap whose range tightens over the gesture. Frequencies, gaps, rates and
amplitudes are drawn and ramped on a log scale, the rest linearly. Each line has its own random stream (from
--seed and the line's text), so editing one line never changes the others.

Gestures and their settings (defaults in brackets):
  click    hz amp[0.5]                                       one 8 ms click
  clicks   dur hz[1000] amp[0.3] gap[0.5] or rate (per s), stick[0] mut[0.15]
           a stream of clicks. stick is the chance a click repeats the last one nudged by up to ±mut instead
           of a fresh draw: runs of about 1 / (1 − stick). Aliases: scatter, roll.
  ratchet  from to count[16] dur[1] curve[1] decay[1] amp[1]  bursts gliding in pitch, bunching by curve
  bounce   hz first[0.2] ratio[0.8] count[40] amp[1]           a bouncing ball
  pass     hz dur level[0.4] speed[25] dist[4] at[0.5] partials[2] tilt[0.5]
           something going by: speed in m/s, closest distance in metres, at = when it is closest (0…1 of dur;
           0 = already receding, 1 = still arriving). Pitch falls through the pass by the Doppler shift, loudness
           follows distance. speed 10 is a cyclist, 30 a car, 80 a train at speed. Distance alone never gets it
           quiet, so the end is a 0.3 s cut; fade=3 fades it out over its last 3 s instead, steadily in dB
           (36 dB in all), as something driving off sounds.
  tone     hz dur level[0.5]                                  a steady sine
  sweep    from to dur level[0.5]                             a log sweep
  swell    hz dur level[0.4] attack release partials[1] tilt[0.5] undulate[0] undrate[0.2] drift[0]
  gate     hz dur level[0.5] rate[6] duty[0.5] depth[1] ramp[1] attack[0.1] release soft[0]
  wash     hz dur level[0.4] width[2] density[0.6] attack release partials[1]
  vowel    v[a] dur[2] level[0.5] glide[0.4] attack[0.08] release[0.15] note
           a voice: frames of formant tones. v is one vowel (a i u e o, or m n for a hum) or several, gone
           through in turn over dur, gliding for the last glide part of each (v=aoi). note=D5 puts F1 on a pitch.
  speak    text level[0.5] syl[0.25] gap[0.15] glide[0.4] attack[0.03] release[0.06] note
           syllables in romaji, split by - within a word and _ between words: text=yu-ku-to-shi_ku-ru-to-shi.
           A syllable may add :note and :seconds (dai:D5:1.2); write sharps as flats (Gb4), as # starts a comment. syl is each vowel's length, gap the pause
           between words; these and level, scale, jitter, frame ramp over the syllables, not over seconds.
           stammer is the chance (0…1) a syllable's start is tried 1–3 times first: "yu- yu- yuku".
  Both also take:  formants[2] (1–3)  scale[1] formant scale (0.7 bigger and darker, 1.3 smaller)
           jitter[0.03] random wobble of each formant per frame  frame[0.024] seconds per frame: the
           Magic Trackpad plays one ~11 ms burst per ~24 ms anyway, so 0.024 is its fastest; longer is grainier
           stutter  chance per frame (0…1) of a stutter: the frame frozen and chopped on and off a few times
           jump     chance per frame (0…1) of a glitch to another vowel for a few frames
           keepf1   1: with a note, play it as an extra partial and keep F1, so a and u stay apart when sung
           wander   slow smooth drift of the formants (0.15 is about ±15%), new direction every wrate[0.4] s:
                    organic, where jitter is gritty
  breath   dur[2] level[0.2] lo[900] hi[2600] attack release frame[0.024]
           a whisper: two random tones in the band each frame, frames long enough for the Magic Trackpad

Any gesture made of clicks (click, clicks, ratchet, bounce) also takes:
  metal    chance (0…1) that a click rings like struck metal: inharmonic partials for 12–24 ms
  glitch   chance (0…1) that a click glitches: half the time a dash (held for dash seconds, default 0.04~0.12),
           half the time a stutter of 3–6 quick repeats
  hat      chance (0…1) that a click becomes a hi-hat: a burst of random 2.4–4 kHz noise, hatlen seconds
           long (default 0.016~0.05), dying away; hatlo and hathi set its band (default 2400 and 4000 Hz)
  accent   chance (0…1) that a plain click is pushed: its drive times boost (default 2), up to 1
  boost    how much louder glitches (and accents) are than the click they replace (default 1 for glitches)
These draw from their own stream: adding metal= or glitch= to a line changes which clicks ring or glitch, never
when or how loud the clicks are.

Any line also takes:
  echo     how many times the line comes back (each repeat copies every event of the line)
  delay    seconds before the first repeat [0.4]; may ramp over the gesture's dur, so echoes tighten
  fb       drive each repeat keeps [0.6]: 0.7 is about -6 dB per repeat on the pad, 1 never fades
  shift    pitch ratio per repeat [1]: 0.97 sinks, 1.05 climbs
  accel    delay ratio per repeat [1]: below 1 the repeats bunch up, so an echo turns into a ratchet
  until    a hard stop, in seconds into the score: nothing from the line sounds after it, echoes included
Adding echo settings to a line never changes the line's own events.

A mix line scales whole layers: "mix drones=1.3 click=0.9" (drones = everything but taps; or name a gesture:
pass, wash, swell, gate, sweep, tone). The pad's output goes roughly as drive squared, so ×1.4 is about +6 dB.

Amplitudes and levels are absolute drive, 0…1; the server adds everything sounding and never passes 1.
"""
import hashlib, math, random, re, socket, struct, sys, time

LOG = {"hz", "from", "to", "gap", "rate", "amp", "level", "first"}

# ---------------------------------------------------------------- values

class Value:
    """n | lo~hi | a>b, each side n or lo~hi."""
    def __init__(self, text, key):
        self.log = key in LOG
        parts = text.split(">")
        if len(parts) > 2:
            raise ValueError("%s=%s: one > at most" % (key, text))
        self.ends = [self._side(p, key, text) for p in parts]
        if len(self.ends) == 1:
            self.ends.append(self.ends[0])
    @staticmethod
    def _side(p, key, text):
        lo, _, hi = p.partition("~")
        try:
            a = float(lo); b = float(hi) if hi else a
        except ValueError:
            raise ValueError("%s=%s is not a number, lo~hi or a>b" % (key, text))
        return (a, b)
    def at(self, x, rng):
        (a0, b0), (a1, b1) = self.ends
        if self.log and min(a0, b0, a1, b1) > 0:
            lo = a0 * (a1 / a0) ** x; hi = b0 * (b1 / b0) ** x
            return lo if lo == hi else lo * (hi / lo) ** rng.random()
        lo = a0 + (a1 - a0) * x; hi = b0 + (b1 - b0) * x
        return lo if lo == hi else lo + (hi - lo) * rng.random()
    def start(self, rng):
        return self.at(0, rng)

def parse_time(tok, prev):
    if tok.startswith("+"):
        return prev + float(tok[1:])
    if ":" in tok:
        m, s = tok.split(":")
        return int(m) * 60 + float(s)
    return float(tok)

# ---------------------------------------------------------------- events

class Event:
    """One server message at time t; partials and length are for the six-partial budget."""
    def __init__(self, t, cls, address, args, partials, length):
        self.t, self.cls, self.address, self.args = t, cls, address, args
        self.partials, self.length = partials, length

def clampHz(x):
    return min(4000.0, max(100.0, x))

METAL = [(1.0, 1.0, 0.024), (1.59, 0.7, 0.020), (2.14, 0.5, 0.016), (2.65, 0.35, 0.012)]   # ratio, weight, ring s

# vowel formants F1, F2, F3 in Hz (roughly Japanese vowels, adult voice); m and n are nasal hums
VOWELS = {"a": (800, 1250, 2600), "i": (300, 2300, 3000), "u": (350, 1350, 2400), "e": (500, 1900, 2600),
          "o": (500, 850, 2500), "m": (250, 900, 2400), "n": (250, 1500, 2500)}
VWEIGHT = (1.0, 0.6, 0.3)   # F1 strongest; formants above 1.6 kHz get ×3: measured, the pad plays them about 10 dB weaker
SYLLABLE = re.compile(r"^(sh|ch|ts|[kgnhbpmr]y|[kgsztdnhbpmyrwfjv]?)([aiueo]*)$")
STRING_KEYS = ("v", "text", "note")

def note_hz(s):
    m = re.match(r"^([A-Ga-g])([#b]?)(-?\d)$", s)
    if not m: return None
    n = "C D EF G A B".index(m.group(1).upper()) + {"#": 1, "b": -1, "": 0}[m.group(2)] + 12 * (int(m.group(3)) + 1)
    return 440.0 * 2 ** ((n - 69) / 12)

def expand(t0, gesture, kv, rng, fx):
    """rng draws the gesture itself; fx draws only metal and glitch, so adding those never moves a tap."""
    g = gesture.lower()
    v = lambda k, d: (kv[k] if k in kv else Value(str(d), k))
    def num(k, d): return v(k, d).start(rng)
    out = []
    span = kv["dur"].start(random.Random(0)) if "dur" in kv else 1.0
    def tone(t, hz, secs, amp):
        out.append(Event(t, "click", "/tone", [clampHz(hz), max(0.008, secs), max(0.0, min(1.0, amp))], 1, max(0.008, secs)))
    def click(t, hz, amp):
        hz = clampHz(hz); amp = max(0.0, min(1.0, amp))
        x = min(1.0, max(0.0, (t - t0) / span)) if span > 0 else 0.0
        if "glitch" in kv and fx.random() < kv["glitch"].at(x, fx):
            boost = kv["boost"].start(fx) if "boost" in kv else 1.0
            if fx.random() < 0.5:                       # a dash: the click held on
                tone(t, hz, v("dash", "0.04~0.12").at(x, fx), amp * 0.8 * boost)
            else:                                       # a stutter: a quick burst of repeats
                n = fx.randint(3, 6); gap = 0.012 + 0.018 * fx.random(); tt = t
                for k in range(n):
                    tone(tt, hz * (1 + 0.03 * (2 * fx.random() - 1)), 0.008, amp * boost * 0.85 ** k); tt += gap
            return
        if "hat" in kv and fx.random() < kv["hat"].at(x, fx):
            # a hi-hat: a short burst of noise, random high partials changing every 8 ms, dying away
            n = max(2, min(10, round(v("hatlen", "0.016~0.05").at(x, fx) / 0.008)))
            for k in range(n):
                g = amp * 1.2 * math.exp(-3.0 * k / n)
                hlo, hhi = v("hatlo", 2400).at(x, fx), v("hathi", 4000).at(x, fx)
                for _ in range(3):
                    tone(t + 0.008 * k, hlo + (hhi - hlo) * fx.random(), 0.008, g / 3)
            return
        if "metal" in kv and fx.random() < kv["metal"].at(x, fx):
            parts = [m for m in METAL if hz * m[0] <= 4000]
            if len(parts) < 3:                          # high clicks: ring below instead of above
                parts = [(1 / r, w, d) for r, w, d in METAL]
            total = sum(w for _, w, _ in parts)
            for r, w, d in parts:
                tone(t, hz * r, d, amp * 1.3 * w / total)
            return
        if "accent" in kv and fx.random() < kv["accent"].at(x, fx):
            amp = min(1.0, amp * (kv["boost"].start(fx) if "boost" in kv else 2.0))
        out.append(Event(t, "click", "/tone", [hz, 0.008, amp], 1, 0.008))
    if g == "click":
        click(t0, num("hz", 1000), num("amp", 0.5))
    elif g in ("clicks", "scatter", "roll"):
        dur = num("dur", 4)
        if dur <= 0: raise ValueError("clicks needs dur > 0")
        stick, mut = num("stick", 0), num("mut", 0.15)
        hzv, ampv = v("hz", 1000), v("amp", 0.3)
        if "rate" in kv:
            gapof = lambda x: 1.0 / max(0.1, kv["rate"].at(x, rng))
        else:
            gv = v("gap", 0.5); gapof = lambda x: gv.at(x, rng)
        t, last = 0.0, None
        while t < dur and len(out) < 20000:
            x = t / dur
            if last and rng.random() < stick:
                hz, amp, gap = (q * (1 + mut * (2 * rng.random() - 1)) for q in last)
            else:
                hz, amp, gap = hzv.at(x, rng), ampv.at(x, rng), gapof(x)
            gap = max(0.008, gap)
            click(t0 + t, hz, amp)
            last = (hz, amp, gap)
            t += gap
    elif g == "ratchet":
        a, b = clampHz(num("from", 300)), clampHz(num("to", 1800))
        n = max(1, int(num("count", 16))); dur = max(0.008, num("dur", 1))
        c = max(0.1, min(10, num("curve", 1))); dec = num("decay", 1); amp = num("amp", 1)
        for k in range(n):
            x = k / (n - 1) if n > 1 else 0
            click(t0 + dur * (k / n) ** c, a * (b / a) ** x, amp * dec ** k)
    elif g == "bounce":
        hz = num("hz", 740); dt = max(0.008, num("first", 0.2)); r = max(0.05, min(0.999, num("ratio", 0.8)))
        n = int(num("count", 40)); amp = num("amp", 1); t, k = 0.0, 0
        while k < n and dt >= 0.008 or k == 0:
            click(t0 + t, hz, amp * r ** k); t += dt; dt *= r; k += 1
            if k >= n: break
    elif g == "pass":
        # something going by: Doppler pitch and distance loudness, as a chain of 40 ms sweeps
        hz, dur, lev = num("hz", 200), max(0.2, num("dur", 6)), num("level", 0.4)
        speed = num("speed", 25); dist = max(0.5, num("dist", 4)); at = num("at", 0.5)
        parts = max(1, int(num("partials", 2))); tilt = num("tilt", 0.5); fade = num("fade", 0)
        c, seg, tc = 343.0, 0.04, at * dur
        def tail(t):   # the end: a 0.3 s cut, or with fade= a fade over the last fade seconds that falls the same
            if fade > 0:   # number of dB every second (36 dB of pad output in all): how something driving away sounds
                u = max(0.0, min(1.0, (dur - t) / fade)); return 10 ** (-(1 - u) * 36 / 40)   # output ~ drive squared
            return (dur - t) / 0.3
        def f_and_gain(t):
            x = speed * (t - tc)
            r = math.hypot(x, dist)
            toward = -speed * x / r
            edge = min(1.0, t / 0.3, tail(t)) if dur > 0.6 else 1.0
            return hz * c / (c - toward), lev * (dist / r) ** 0.6 * max(0.0, edge)   # softer than 1/r, so the approach is heard
        t = 0.0
        while t < dur - 1e-9:
            d = min(seg, dur - t)
            fa, ga = f_and_gain(t); fb, gb = f_and_gain(t + d)
            g = (ga + gb) / 2
            if g > 0.004:
                w = [tilt ** p for p in range(parts)]; tw = sum(w)
                for p in range(parts):
                    a, b = fa * (p + 1), fb * (p + 1)
                    if max(a, b) > 4000: break
                    out.append(Event(t0 + t, "pass", "/sweep", [max(100, a), max(100, b), d, g * w[p] / tw], 1, d))
            t += d
    elif g == "tone":
        hz, dur, lev = num("hz", 440), num("dur", 1), num("level", 0.5)
        out.append(Event(t0, "tone", "/tone", [hz, dur, lev], 1, dur))
    elif g == "sweep":
        a, b, dur, lev = num("from", 200), num("to", 2000), num("dur", 2), num("level", 0.5)
        out.append(Event(t0, "sweep", "/sweep", [a, b, dur, lev], 1, dur))
    elif g == "swell":
        hz, dur = num("hz", 200), num("dur", 8)
        args = [hz, dur, num("level", 0.4), num("attack", dur / 4), num("release", dur / 4), num("partials", 1),
                num("tilt", 0.5), num("undulate", 0), num("undrate", 0.2), num("drift", 0)]
        out.append(Event(t0, "swell", "/swell", args, int(args[5]), dur))
    elif g == "gate":
        hz, dur = num("hz", 400), num("dur", 4)
        args = [hz, dur, num("level", 0.5), num("rate", 6), num("duty", 0.5), num("depth", 1), num("ramp", 1),
                num("attack", 0.1), num("release", dur / 4), num("soft", 0)]
        out.append(Event(t0, "gate", "/gate", args, 1, dur))
    elif g == "wash":
        hz, dur = num("hz", 400), num("dur", 8)
        args = [hz, dur, num("level", 0.4), num("width", 2), num("density", 0.6), num("attack", dur / 3),
                num("release", dur / 3), num("partials", 1)]
        out.append(Event(t0, "wash", "/wash", args, int(args[7]), dur))
    elif g in ("vowel", "speak"):
        nf = max(1, min(3, int(num("formants", 2))))
        keepf1 = num("keepf1", 0) > 0
        def burst(t, hz, d, a):
            out.append(Event(t, "voice", "/tone", [clampHz(hz), d, max(0.0, min(1.0, a))], 1, d))
        def voice(ta, dur, shape, lev, att, rel, pitch, xat):
            """A voiced sound: every frame plays the formants shape(0…1) gives, as tones. xat(t) is where in the
            gesture a moment falls, for settings that ramp."""
            t, chop, frozen, jump = 0.0, 0, None, (None, 0)
            wk, wr = None, 0.4
            if "wander" in kv:                          # slow smooth drift: random knots every wrate s, eased between
                wr = max(0.05, num("wrate", 0.4))
                wk = [[2 * rng.random() - 1 for _ in range(3)] for _ in range(int(dur / wr) + 3)]
            while t < dur - 1e-9:
                x = xat(t)
                fl = max(0.008, v("frame", 0.024).at(x, rng))
                fs = list(shape(t / dur))
                if jump[1] > 0:
                    fs, jump = list(jump[0]), (jump[0], jump[1] - 1)
                elif "jump" in kv and fx.random() < kv["jump"].at(x, fx):   # a glitch to another vowel
                    jv = VOWELS["aiueo"[fx.randint(0, 4)]]; jump = (jv, fx.randint(1, 5)); fs = list(jv)
                if wk:
                    p = t / wr; k = int(p); u = p - k; u = u * u * (3 - 2 * u); wa = kv["wander"].at(x, rng)
                    fs = [f * math.exp(wa * (wk[k][i] * (1 - u) + wk[k + 1][i] * u)) for i, f in enumerate(fs)]
                sh, jit = v("scale", 1).at(x, rng), v("jitter", 0.03).at(x, rng)
                fs = [f * sh * math.exp(jit * (2 * rng.random() - 1)) for f in fs]
                if pitch:                               # keepf1: the note is an extra partial, so F1 still tells a from u
                    if keepf1: fs = [pitch] + fs[:nf]
                    else: fs[0] = pitch
                silent = False
                if chop > 0:                            # a stutter: the frozen frame, chopped on and off
                    fs, silent, chop = frozen, chop % 2 == 0, chop - 1
                elif "stutter" in kv and fx.random() < kv["stutter"].at(x, fx):
                    chop, frozen = fx.randint(3, 9), fs
                env = min(1.0, (t + fl) / att if att > 0 else 1.0, (dur - t) / rel if rel > 0 else 1.0)
                if not silent and env > 0:
                    if keepf1 and pitch:
                        ws = [1.0] + [VWEIGHT[i] * (3.0 if fs[i + 1] > 1600 else 1.0) for i in range(nf)]
                    else:
                        ws = [VWEIGHT[i] * (3.0 if fs[i] > 1600 else 1.0) for i in range(nf)]
                    tw = sum(ws)
                    for i in range(len(ws)): burst(ta + t, fs[i], min(fl, dur - t), lev * env * ws[i] / tw)
                t += fl
        def glide_through(seq, glide, pre=None):
            n = len(seq)
            def shape(u):
                p = min(n - 1e-9, u * n); k = int(p); f = p - k
                fs = seq[k]
                if k < n - 1 and glide > 0 and f > 1 - glide:
                    w = (f - (1 - glide)) / glide; w = w * w * (3 - 2 * w)
                    fs = tuple(a * (b / a) ** w for a, b in zip(seq[k], seq[k + 1]))
                if pre and u < 0.2:                     # y- and w- glide in from i and u
                    w = u / 0.2; w = w * w * (3 - 2 * w)
                    fs = tuple(a * (b / a) ** w for a, b in zip(pre, fs))
                return fs
            return shape
        if g == "vowel":
            word = kv.get("v", "a")
            if not word or any(c not in VOWELS for c in word): raise ValueError("v= takes vowels: a i u e o, m or n")
            dur = num("dur", 2)
            pitch = note_hz(kv["note"]) if "note" in kv else None
            if "note" in kv and pitch is None: raise ValueError("note=%s is not a note like D5 or F#4" % kv["note"])
            voice(t0, dur, glide_through([VOWELS[c] for c in word], num("glide", 0.4)), num("level", 0.5),
                  num("attack", 0.08), num("release", 0.15), pitch, lambda t: min(1.0, t / dur))
        else:
            text = kv.get("text", "")
            words = [w for w in text.split("_") if w]
            if not words: raise ValueError("speak needs text=, syllables split by - and words by _, e.g. yu-ku_to-shi")
            syls = [(wi, s) for wi, w in enumerate(words) for s in w.split("-") if s]
            def hiss(t, lo, hi, d, a):
                k = 0
                while k * 0.016 < d:
                    for _ in range(2): burst(t + k * 0.016, lo + (hi - lo) * rng.random(), 0.016, a / 2)
                    k += 1
            def cons(t, c, a, sh):
                """A consonant from t; returns how long it lasts."""
                c0 = c[0] if c else ""
                if c0 == "k": burst(t, 2600 * sh, .012, a * .9); burst(t, 1700 * sh, .012, a * .4); return .05
                if c0 == "g": burst(t, 1500 * sh, .012, a * .8); burst(t, 300, .03, a * .3); return .05
                if c == "t": burst(t, 3600 * sh, .010, a); return .045
                if c == "d": burst(t, 2700 * sh, .010, a * .9); burst(t, 300, .025, a * .3); return .04
                if c0 == "p": burst(t, 900 * sh, .012, a); burst(t, 1300 * sh, .012, a * .5); return .05
                if c0 == "b": burst(t, 700 * sh, .012, a); burst(t, 250, .03, a * .3); return .045
                if c == "s": hiss(t, 2800, 4000, .11, a * .7); return .11
                if c in ("sh", "hy"): hiss(t, 1800, 3300, .12, a * .7); return .12
                if c in ("ch", "ts"):
                    burst(t, 3400 * sh, .010, a); hiss(t + .016, 2000 if c == "ch" else 2800, 3800, .07, a * .6); return .09
                if c in ("z", "j"): hiss(t, 2000, 3800, .08, a * .5); burst(t, 250, .08, a * .3); return .08
                if c in ("h", "f"): hiss(t, 1000, 2800, .06, a * .35); return .06
                if c0 == "m": burst(t, 250, .07, a * .5); burst(t, 900, .07, a * .15); return .07
                if c0 == "n": burst(t, 250, .07, a * .5); burst(t, 1500, .07, a * .15); return .07
                if c0 == "r": burst(t, 1500 * sh, .008, a * .6); return .035
                return 0.0                              # y, w, v: glides into the vowel
            t, last_word = t0, 0
            for i, (wi, s) in enumerate(syls):
                x = i / max(1, len(syls) - 1)
                if wi != last_word: t += max(0.0, v("gap", 0.15).at(x, rng)); last_word = wi
                tok, *opts = s.split(":")
                m = SYLLABLE.match(tok.lower())
                if not m: raise ValueError("can't say %s: write it in romaji, like ka, shi, tsu, kyo, n" % tok)
                c, vv = m.group(1), m.group(2)
                if not vv:                              # n or m alone: a hum
                    if c not in ("n", "m"): raise ValueError("can't say %s: it needs a vowel" % tok)
                    c, vv = "", c
                pitch, length = None, v("syl", 0.25).at(x, rng)
                for o in opts:
                    if note_hz(o): pitch = note_hz(o)
                    else:
                        try: length = float(o)
                        except ValueError: raise ValueError("%s: after : comes a note like D5 or a length in seconds" % s)
                if pitch is None and "note" in kv: pitch = note_hz(kv["note"])
                lev, sh = v("level", 0.5).at(x, rng), v("scale", 1).at(x, rng)
                pre = VOWELS["i"] if (c == "y" or (len(c) == 2 and c[1] == "y")) else VOWELS["u"] if c == "w" else None
                shape = glide_through([VOWELS[q] for q in vv], v("glide", 0.4).at(x, rng), pre)
                xat = lambda _t, x=x: x
                reps = 0
                if "stammer" in kv and fx.random() < kv["stammer"].at(x, fx): reps = fx.randint(1, 3)
                for _ in range(reps):                   # the start of the syllable, tried and dropped
                    t += cons(t, c, lev, sh); short = 0.05 + 0.06 * fx.random()
                    voice(t, short, shape, lev * 0.8, 0.01, 0.02, pitch, xat); t += short + 0.04 + 0.08 * fx.random()
                t += cons(t, c, lev, sh)
                voice(t, length, shape, lev, num("attack", 0.03), min(length / 2, num("release", 0.06)), pitch, xat)
                t += length
    elif g == "breath":
        # a whisper: two random tones in a band each frame; frames of at least 24 ms, which the pad plays
        dur, lev = num("dur", 2), v("level", 0.2)
        lo, hi = num("lo", 900), num("hi", 2600)
        att, rel = num("attack", dur / 3), num("release", dur / 2)
        t = 0.0
        while t < dur - 1e-9:
            x = t / dur; fl = max(0.024, v("frame", 0.024).at(x, rng)); d = min(fl, dur - t)
            env = min(1.0, (t + fl) / att if att > 0 else 1.0, (dur - t) / rel if rel > 0 else 1.0)
            a = max(0.0, min(1.0, lev.at(x, rng) * env / 2))
            for _ in range(2):
                out.append(Event(t0 + t, "voice", "/tone", [clampHz(lo * (hi / lo) ** rng.random()), d, a], 1, d))
            t += fl
    else:
        raise ValueError("no gesture called %s" % gesture)
    return out

# where each message keeps its frequencies, level and length
FREQS = {"/tone": (0,), "/sweep": (0, 1), "/swell": (0,), "/gate": (0,), "/wash": (0,)}
LEVEL = {"/tone": 2, "/sweep": 3, "/swell": 2, "/gate": 2, "/wash": 2}
LENGTH = {"/tone": 1, "/sweep": 2, "/swell": 1, "/gate": 1, "/wash": 1}

def echoes(t0, kv, src, rng):
    """Repeats of a line's events: echo count, delay seconds before the first, fb drive kept per repeat
    (0.7 is about -6 dB on the pad; 1 never fades), shift pitch ratio per repeat, accel delay ratio per repeat
    (below 1 the repeats bunch up into a ratchet). delay, fb and shift may ramp over the gesture's dur."""
    n = max(0, int(kv["echo"].start(rng)))
    span = kv["dur"].start(random.Random(0)) if "dur" in kv else 1.0
    get = lambda k, d, x: (kv[k].at(x, rng) if k in kv else d)
    out = []
    for e in src:
        x = min(1.0, max(0.0, (e.t - t0) / span)) if span > 0 else 0.0
        delay, fb, shift, accel = max(0.008, get("delay", 0.4, x)), get("fb", 0.6, x), get("shift", 1.0, x), get("accel", 1.0, x)
        dt, gain, ratio = 0.0, 1.0, 1.0
        for k in range(n):
            dt += delay * accel ** k; gain *= fb; ratio *= shift
            args = list(e.args)
            args[LEVEL[e.address]] = min(1.0, args[LEVEL[e.address]] * gain)
            if args[LEVEL[e.address]] < 0.004: break
            for i in FREQS[e.address]: args[i] = clampHz(args[i] * ratio)
            out.append(Event(e.t + dt, e.cls, e.address, args, e.partials, e.length))
    return out

def cut(events, until):
    """Nothing from a line sounds at or after until (seconds into the score): a hard stop, echoes included."""
    out = []
    for e in events:
        if e.t >= until: continue
        if e.t + e.length > until:
            e.length = until - e.t; e.args[LENGTH[e.address]] = e.length
        out.append(e)
    return out

def read_score(path, seed):
    events, prev, mix = [], 0.0, {}
    for n, raw in enumerate(open(path), 1):
        line = raw.split("#", 1)[0].strip()
        if not line:
            continue
        toks = line.split()
        if toks[0].lower() == "mix":
            for tok in toks[1:]:
                k, _, val = tok.partition("=")
                try: mix[k.lower()] = float(val)
                except ValueError: sys.exit("%s line %d: mix takes class=number, e.g. mix drones=1.3\n    %s" % (path, n, raw.rstrip()))
            continue
        try:
            t = parse_time(toks[0], prev)
            if len(toks) < 2: raise ValueError("a time needs a gesture after it")
            kv = {}
            for tok in toks[2:]:
                k, eq, val = tok.partition("=")
                if not eq: raise ValueError("%s is not key=value" % tok)
                kv[k.lower()] = val if k.lower() in STRING_KEYS else Value(val, k.lower())
            # the gesture's own stream comes from the line without metal/glitch/dash, so adding those keeps every tap
            base = line
            for tok in toks[2:]:
                if tok.split("=")[0].lower() in ("metal", "glitch", "dash", "hat", "hatlen", "hatlo", "hathi", "accent", "boost",
                                                    "stutter", "jump", "stammer", "echo", "delay", "fb", "shift", "accel", "until"):
                    base = re.sub(r"\s+" + re.escape(tok) + r"(?=\s|$)", "", base, count=1)
            h = hashlib.sha256(("%d|%s" % (seed, base)).encode()).digest()
            hf = hashlib.sha256(("%d|fx|%s" % (seed, line)).encode()).digest()
            mine = expand(t, toks[1], kv, random.Random(int.from_bytes(h[:8], "big")),
                          random.Random(int.from_bytes(hf[:8], "big")))
            if "echo" in kv:
                he = hashlib.sha256(("%d|echo|%s" % (seed, line)).encode()).digest()
                mine += echoes(t, kv, mine, random.Random(int.from_bytes(he[:8], "big")))
            if "until" in kv:
                mine = cut(mine, kv["until"].start(random.Random(0)))
            for e in mine: e.line = n                  # which score line made it (the portal's follow-along view)
            events += mine
        except ValueError as e:
            sys.exit("%s line %d: %s\n    %s" % (path, n, e, raw.rstrip()))
        prev = t
    if mix:   # a mixer: scale each layer's level. drones = everything but the taps
        where = {"/tone": 2, "/sweep": 3, "/swell": 2, "/gate": 2, "/wash": 2}
        for e in events:
            m = mix.get(e.cls, mix.get("drones", 1.0) if e.cls != "click" else 1.0)
            if m != 1.0 and e.address in where:
                i = where[e.address]; e.args[i] = min(1.0, e.args[i] * m)
    events.sort(key=lambda e: e.t)
    return events

def budget(events):
    """The most partials sounding at once (the server keeps the six loudest), and when."""
    edges = []
    for e in events:
        edges.append((e.t, e.partials)); edges.append((e.t + e.length, -e.partials))
    edges.sort(key=lambda p: (p[0], p[1]))
    cur = peak = 0; at = 0.0; over = 0.0; last = None
    for t, d in edges:
        if last is not None and cur > 6: over += t - last
        cur += d; last = t
        if cur > peak: peak, at = cur, t
    return peak, at, over

# ---------------------------------------------------------------- OSC

def pad4(b): return b + b"\0" * (-len(b) % 4)
def osc(addr, args):
    out = pad4(addr.encode() + b"\0") + pad4(("," + "f" * len(args)).encode() + b"\0")
    return out + b"".join(struct.pack(">f", float(a)) for a in args)
def ntp(unix):
    sec = int(unix); return ((sec + 2208988800) << 32) | int((unix - sec) * 4294967296)
def bundle(unix, msgs):
    body = b"".join(struct.pack(">i", len(m)) + m for m in msgs)
    return pad4(b"#bundle\0")[:8] + struct.pack(">Q", ntp(unix)) + body

def play(events, port, countdown, level, sync, start_at):
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    dest = ("127.0.0.1", port)
    s.sendto(osc("/level", [level]), dest)
    evs = [e for e in events if e.t >= start_at]
    if sync:
        first = (evs[0].t if evs else start_at) - 1.5
        last = max((e.t + e.length for e in evs), default=start_at) + 1.0
        for base in (first, last):
            for k in range(3):
                evs.append(Event(base + 0.25 * k, "sync", "/tone", [1000, 0.012, 1.0], 1, 0.012))
        evs.sort(key=lambda e: e.t)
    if not evs:
        return print("nothing to play after %.1f s" % start_at)
    for k in range(int(countdown), 0, -1):
        print("  %d…" % k, flush=True); time.sleep(1)
    origin = time.time() + 0.3 - (evs[0].t if sync else start_at)
    end = max(e.t + e.length for e in evs)
    print("  playing %d events, %.1f s" % (len(evs), end - evs[0].t), flush=True)
    i, ahead = 0, 0.25
    try:
        while i < len(evs):
            now = time.time()
            group = []
            while i < len(evs) and origin + evs[i].t <= now + ahead and len(group) < 40:
                group.append(evs[i]); i += 1
            if group:
                for e in group:   # one bundle per event, so each keeps its own time
                    s.sendto(bundle(origin + e.t, [osc(e.address, e.args)]), dest)
            else:
                time.sleep(0.01)
        while time.time() < origin + end:
            time.sleep(0.05)
    except KeyboardInterrupt:
        s.sendto(osc("/stop", []), dest); print("  stopped"); return
    print("  done")

# ---------------------------------------------------------------- main

def main(argv):
    args, opts = [], {"seed": 1, "from": 0.0, "countdown": 3, "level": 1.0, "port": 57120}
    flags = set()
    it = iter(argv)
    for a in it:
        if a in ("--dry", "--sync"): flags.add(a[2:])
        elif a[2:] in opts: opts[a[2:]] = type(opts[a[2:]])(next(it))
        elif a in ("-h", "--help"): sys.exit(__doc__)
        else: args.append(a)
    if not args: sys.exit(__doc__)
    events = read_score(args[0], int(opts["seed"]))
    if not events: sys.exit("the score has no events")
    end = max(e.t + e.length for e in events)
    counts = {}
    for e in events: counts[e.cls] = counts.get(e.cls, 0) + 1
    peak, at, over = budget(events)
    print("%s: %d events over %.1f s (%s)" % (args[0], len(events), end,
          ", ".join("%s %d" % kv for kv in sorted(counts.items()))))
    print("  most partials at once: %d at %.2f s%s" % (peak, at,
          "" if peak <= 6 else "; over six for %.1f s, the server keeps the six loudest" % over))
    if "dry" in flags:
        for e in events:
            print("  %8.3f  %-6s %s %s" % (e.t, e.cls, e.address, " ".join("%g" % round(a, 3) for a in e.args)))
    if "dry" not in flags:
        play(events, int(opts["port"]), opts["countdown"], opts["level"], "sync" in flags, opts["from"])

if __name__ == "__main__":
    main(sys.argv[1:])
