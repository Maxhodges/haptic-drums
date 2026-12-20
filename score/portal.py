"""The project portal: one local page with every score (play buttons on the pad), the set for 12/26, the
gestures and their settings, the commands and tools, what we've learned about the pad, and the recordings.

    python3 -I score/portal.py                 then open http://localhost:8780
    python3 -I score/portal.py --web 8781 --port 57120 --seed 1 --level 1

haptic-server must be running for the play buttons (./haptic-server --external for the Magic Trackpad).
Everything is read fresh on each page load, so a new or edited score shows up when you reload.
"""
import html, json, os, re, socket, sys, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

SCORE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(SCORE)
sys.path.insert(0, SCORE)
import score as S

OPTS = {"port": 57120, "web": 8780, "seed": 1, "level": 1.0}
args = iter(sys.argv[1:])
for a in args:
    k = a.lstrip("-")
    if k in OPTS: OPTS[k] = type(OPTS[k])(next(args))
    else: sys.exit(__doc__)
DEST = ("127.0.0.1", OPTS["port"])
SOCK = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)

# Notes on particular scores: what was picked, what's waiting.
NOTES = {
    "sketch-voice-v6.txt": ("picked", "Max's pick for the voice: the Iroha, clean"),
    "sketch-voice-ending-v2.txt": ("picked", "the ending: yoi otoshi o, rainen mo yoroshiku"),
    "mvmt-1-v2.txt": ("", "pepper on water, first go: too sparse at the start, peaks too hard in wave 1, taps under the big sounds"),
    "mvmt-1-v3.txt": ("picked", "Max's pick for movement 1: pepper on water in waves"),
    "mvmt-2-v5.txt": ("", "runs 2:38: cut to 1:56 in v6"),
    "mvmt-2-v6.txt": ("", "v5 cut to 1:56: every layer kept, each section shorter"),
    "mvmt-2-v7.txt": ("", "v6 with the heavy pass at 0:24 fading all the way out"),
    "mvmt-2-v8.txt": ("", "varied traffic from Max's mouth sounds; too many passes 0:24-1:00, relentless"),
    "mvmt-2-v9.txt": ("", "v8 with four passes between 0:24 and 1:00 instead of seven: Max could go with this"),
    "mvmt-2-v10.txt": ("", "v9 in a canyon: each pass leaves a backfire, woot or whine behind, echoing off the walls"),
    "mvmt-2-v11.txt": ("", "v10 with the after-sounds 0.6 s after each pass's peak, so they belong to it: good, but the after-sounds too alike"),
    "mvmt-2-v12.txt": ("", "v11 with a different after-sound per pass: the siren and the misfiring stutter are great; the bounce got lost"),
    "mvmt-2-v13.txt": ("", "v12 with a downshift after the last pass: sounded like an accident, not a gesture"),
    "mvmt-2-v14.txt": ("", "v13 with a high fading trill after the last pass (an alternative to v15)"),
    "mvmt-2-v15.txt": ("picked", "Max's pick for movement 2: the street, its passes in a canyon (backfire, siren, misfire, ambulance)"),
    "mvmt-3.txt": ("", "runs 2:49; Max likes it as it is, apart from the ending"),
    "mvmt-3-v2.txt": ("picked", "Max's pick for Memory, now the closing piece: the motif at 2:13, then the far-off memory fading out; ends 2:25"),
}
# The proposed set. The order is not settled yet.
SET = [("1", "Pepper on water", "taps gather; big sounds scatter them; they come back bolder", ["mvmt-1-v3.txt"]),
       ("2", "Street", "tiny metal, things passing, glitter, shimmer", ["mvmt-2-v15.txt"]),
       ("3", "The scan", "the MRI clips, to be joined into one piece", None),
       ("4", "Voice", "the Iroha, then a spoken goodbye to the year", ["sketch-voice-v6.txt", "sketch-voice-ending-v2.txt"]),
       ("5", "Memory", "a motif whose echoes run away; it closes the set", ["mvmt-3-v2.txt"])]

GROUPS = [("piece", "Movements", lambda f: f.startswith("mvmt-")),
          ("voice", "Voice", lambda f: f.startswith("sketch-voice")),
          ("sketches", "Sketches", lambda f: f.startswith("sketch-")),
          ("demos", "Demos and tests", lambda f: True)]

_cache = {}
def info(path):
    """Title (first comment line) and length of a score, cached by modification time."""
    st = os.stat(path).st_mtime
    if path in _cache and _cache[path][0] == st: return _cache[path][1]
    first = ""
    for line in open(path):
        if line.startswith("#"):
            first = line.lstrip("# ").strip(); break
    first = re.sub(r"^[\w\-. ]+?(,\s*v\d+[a-z]?)?:\s*", "", first, count=1) if ":" in first[:40] else first
    try:
        ev = S.read_score(path, OPTS["seed"]); secs, err = (max(e.t + e.length for e in ev) if ev else 0), None
    except SystemExit as e:
        secs, err = 0, str(e)
    d = dict(title=first, seconds=round(secs, 1), error=err, mtime=st)
    _cache[path] = (st, d)
    return d

def family(name):
    return re.sub(r"(-v\d+[a-z]?)?\.txt$", "", name)

def scores():
    out = []
    names = sorted(f for f in os.listdir(SCORE) if f.endswith(".txt"))
    vers = {}
    for f in names:
        m = re.search(r"-v(\d+)[a-z]?\.txt$", f); vers.setdefault(family(f), []).append((int(m.group(1)) if m else 1, f))
    latest = {max(v)[1] for v in vers.values() if len(v) > 1}
    for f in names:
        g = next(k for k, _, test in GROUPS if test(f))
        tag, note = NOTES.get(f, ("", ""))
        out.append(dict(id=f, name=f[:-4], group=g, latest=f in latest, tag=tag, note=note, **info(os.path.join(SCORE, f))))
    mri = os.path.join(SCORE, "mri")
    if os.path.isdir(mri):
        for f in sorted(os.listdir(mri)):
            if f.endswith(".txt") and f[:2].isdigit():
                out.append(dict(id="mri/" + f, name=f[3:-4], group="mri", latest=False, tag="", note="",
                                **info(os.path.join(mri, f))))
    return out

def score_path(sid):
    known = {s["id"] for s in scores()}
    return os.path.join(SCORE, sid) if sid in known else None

AUDIO_DIRS = ["", "recordings"]
def recordings():
    out = []
    for d in AUDIO_DIRS:
        p = os.path.join(ROOT, d)
        for f in os.listdir(p):
            if f.lower().endswith((".wav", ".mp3", ".m4a")):
                full = os.path.join(p, f)
                out.append(dict(id=os.path.join(d, f) if d else f, mtime=os.stat(full).st_mtime,
                                mb=round(os.stat(full).st_size / 1e6, 1)))
    # where a wav has an mp3 twin, list the mp3 only: smaller, same take
    ids = {r["id"] for r in out}
    out = [r for r in out if not (r["id"].lower().endswith(".wav") and r["id"][:-4] + ".mp3" in ids)]
    return sorted(out, key=lambda r: -r["mtime"])

DOCS = ["README.md", "MANUAL.md", "TODO.md", "score/README.md", "score/mri/README.md", "pd/README.md",
        "strudel/README.md", "analysis/README.md"]

def server_running():
    """haptic-server holds UDP 57120: if we can't bind it, something is listening."""
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.bind(("0.0.0.0", OPTS["port"])); return False
    except OSError:
        return True
    finally:
        s.close()

class Player:
    def __init__(self):
        self.lock = threading.Lock(); self.stop_ev = None; self.thread = None
        self.state = dict(playing=False, file=None, started=0.0, seconds=0.0, queue=[], loop=False)
    def stop(self):
        with self.lock:
            if self.stop_ev: self.stop_ev.set()
            th = self.thread
        if th: th.join(timeout=2)
        SOCK.sendto(S.osc("/stop", []), DEST)
        self.state.update(playing=False, file=None, queue=[])
    def start(self, ids, gap, loop=False, frm=0.0, to=None):
        self.stop()
        ev = threading.Event()
        th = threading.Thread(target=self._run, args=(ids, gap, ev, loop, frm, to), daemon=True)
        with self.lock: self.stop_ev, self.thread = ev, th
        th.start()
    def _run(self, ids, gap, stop, loop=False, frm=0.0, to=None):
        # frm/to play only a section: events from frm to to (seconds into the score); one already sounding at frm
        # (a long swell or wash) is not heard, and at to everything is cut, so a looped section starts clean
        SOCK.sendto(S.osc("/level", [OPTS["level"]]), DEST)
        self.state.update(playing=True, queue=list(ids), loop=loop)
        seq = (sid for _ in iter(int, 1) for sid in ids) if loop else iter(ids)   # loop: round and round
        for n, sid in enumerate(seq):
            if stop.is_set(): break
            events = S.read_score(os.path.join(SCORE, sid), OPTS["seed"])
            end = max(e.t + e.length for e in events)
            a = max(0.0, min(frm or 0.0, end)); b = end if not to or to <= a else min(to, end)
            events = [e for e in events if a <= e.t < b]
            origin = time.time() + 0.3 - a            # score time: the timer shows where in the score you are
            self.state.update(file=sid, started=origin, seconds=b)
            end = b
            i = 0
            while not stop.is_set() and (i < len(events) or time.time() < origin + end):
                now = time.time()
                while i < len(events) and origin + events[i].t <= now + 0.25:
                    e = events[i]; i += 1
                    SOCK.sendto(S.bundle(origin + e.t, [S.osc(e.address, e.args)]), DEST)
                time.sleep(0.005)
            if b < max(e.t + e.length for e in events or [S.Event(0, "", "", [], 0, 0)]) or a > 0:
                SOCK.sendto(S.osc("/stop", []), DEST); SOCK.sendto(S.osc("/level", [OPTS["level"]]), DEST)
            t_gap = time.time() + gap
            while not stop.is_set() and (loop or n < len(ids) - 1) and time.time() < t_gap: time.sleep(0.02)
        if not stop.is_set(): self.state.update(playing=False, file=None, queue=[])

P = Player()

def gestures_html():
    doc = S.__doc__ or ""
    i = doc.find("Gestures and their settings")
    text = html.escape(doc[i:] if i >= 0 else doc)
    names = r"click|clicks|ratchet|bounce|pass|tone|sweep|swell|gate|wash|vowel|speak|breath"
    text = re.sub(r"(?m)^  (%s)\b" % names, r'  <b class="g" id="g-\1">\1</b>', text)
    text = re.sub(r"(?m)^(           )(metal|glitch|hat|accent|boost|echo|delay|fb|shift|accel|until|stutter|jump|keepf1|wander)\b"
                  .replace("(           )", "(  |           )"), r'\1<b>\2</b>', text)
    return '<pre class="ref">%s</pre>' % text

class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def send(self, code, body, ctype="application/json", extra=None):
        b = body if isinstance(body, bytes) else body.encode()
        self.send_response(code); self.send_header("Content-Type", ctype)
        for k, v in (extra or {}).items(): self.send_header(k, v)
        self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def do_GET(self):
        path = self.path.split("?")[0]
        if path == "/":
            return self.send(200, PAGE.replace("{{GESTURES}}", gestures_html()), "text/html; charset=utf-8")
        if path == "/data":
            return self.send(200, json.dumps(dict(scores=scores(), set=SET, recordings=recordings(),
                                                  docs=[d for d in DOCS if os.path.exists(os.path.join(ROOT, d))])))
        if path == "/status":
            s = dict(P.state); s["elapsed"] = max(0.0, time.time() - s["started"]) if s["playing"] else 0
            s["server"] = server_running()
            return self.send(200, json.dumps(s))
        if path.startswith("/doc/"):
            d = path[5:]
            if d in DOCS and os.path.exists(os.path.join(ROOT, d)):
                return self.send(200, open(os.path.join(ROOT, d), "rb").read(), "text/plain; charset=utf-8")
        if path.startswith("/audio/"):
            rid = path[7:].replace("%20", " ")
            if rid in {r["id"] for r in recordings()}:
                return self.audio(os.path.join(ROOT, rid))
        if path.startswith("/score/"):
            p = score_path(path[7:])
            if p: return self.send(200, open(p, "rb").read(), "text/plain; charset=utf-8")
        self.send(404, "{}")
    def audio(self, p):
        size = os.path.getsize(p)
        ctype = {"wav": "audio/wav", "mp3": "audio/mpeg", "m4a": "audio/mp4"}[p.rsplit(".", 1)[1].lower()]
        rng = self.headers.get("Range")
        a, b = 0, size - 1
        if rng and rng.startswith("bytes="):
            lo, _, hi = rng[6:].partition("-")
            a = int(lo) if lo else size - int(hi); b = int(hi) if (hi and lo) else size - 1
        with open(p, "rb") as f:
            f.seek(a); data = f.read(b - a + 1)
        if rng:
            return self.send(206, data, ctype, {"Content-Range": "bytes %d-%d/%d" % (a, b, size), "Accept-Ranges": "bytes"})
        self.send(200, data, ctype, {"Accept-Ranges": "bytes"})
    def do_POST(self):
        n = int(self.headers.get("Content-Length") or 0)
        body = json.loads(self.rfile.read(n) or b"{}")
        if self.path == "/play":
            known = {s["id"] for s in scores() if not s["error"]}
            ids = [i for i in body.get("ids") or [] if i in known]
            if not ids: return self.send(400, '{"error":"no such score"}')
            P.start(ids, float(body.get("gap", 3)), bool(body.get("loop")),
                    float(body.get("from") or 0), float(body.get("to") or 0) or None)
            return self.send(200, "{}")
        if self.path == "/stop":
            P.stop(); return self.send(200, "{}")
        self.send(404, "{}")

PAGE = r"""<!doctype html><html lang="en"><head><meta charset="utf-8"><title>haptic-drums · portal</title>
<meta name="viewport" content="width=device-width,initial-scale=1">
<style>
:root{color-scheme:dark;--bg:#0f0e0d;--panel:#171513;--line:#2a2724;--fg:#e8e2da;--dim:#968e84;--on:#e25d33;--ok:#7fb069;--warn:#e0a83a}
*{box-sizing:border-box}
body{background:var(--bg);color:var(--fg);font:15px/1.5 -apple-system,system-ui,sans-serif;margin:0}
a{color:inherit}
header{position:sticky;top:0;z-index:5;background:rgba(15,14,13,.94);backdrop-filter:blur(8px);border-bottom:1px solid var(--line)}
.bar{max-width:1080px;margin:0 auto;padding:10px 24px;display:flex;gap:18px;align-items:center;flex-wrap:wrap}
.brand{font-weight:650;letter-spacing:.02em}
nav{display:flex;gap:14px;flex-wrap:wrap;font-size:13px}nav a{color:var(--dim);text-decoration:none}nav a:hover{color:var(--fg)}
.status{margin-left:auto;display:flex;gap:12px;align-items:center;font-size:13px;color:var(--dim)}
.dot{width:8px;height:8px;border-radius:50%;display:inline-block;margin-right:6px;background:#555}
.dot.ok{background:var(--ok)}.dot.no{background:var(--on)}
.now{color:var(--on);font-variant-numeric:tabular-nums;min-width:0}
.timer{display:none;align-items:baseline;gap:10px;font-variant-numeric:tabular-nums;color:var(--fg)}
.timer.on{display:flex}.timer .up{font-size:26px;font-weight:700;color:var(--on)}.timer .down{font-size:18px;color:var(--dim)}
.timer .of{font-size:12px;color:var(--dim)}
main{max-width:1080px;margin:0 auto;padding:8px 24px 80px}
section{padding-top:28px}
h1{font-size:30px;margin:28px 0 4px;letter-spacing:-.01em}h2{font-size:19px;margin:0 0 4px}
.lede{color:var(--dim);margin:0 0 6px;max-width:760px}
.card{background:var(--panel);border:1px solid var(--line);border-radius:10px;padding:16px 18px;margin-top:12px}
.gig{display:grid;grid-template-columns:auto 1fr;gap:6px 22px;align-items:baseline}
.big{font-size:40px;font-weight:700;color:var(--on);line-height:1}
.muted{color:var(--dim)}.small{font-size:13px}
input.sec{width:52px;font:inherit;font-size:13px;padding:2px 5px;border-radius:5px;border:1px solid var(--line,#444);background:transparent;color:inherit}
button{background:#24211e;color:var(--fg);border:1px solid #3a3632;border-radius:7px;padding:5px 11px;font:inherit;font-size:13px;cursor:pointer;white-space:nowrap}
button:hover{border-color:#6a645c}button.primary{background:var(--on);border-color:var(--on);color:#fff}
button.stop{border-color:var(--on);color:var(--on)}
.row{display:grid;grid-template-columns:1fr auto auto;gap:14px;align-items:center;padding:9px 4px;border-top:1px solid var(--line);position:relative}
.row:first-child{border-top:0}.row.playing{background:#2a1a14;border-radius:6px}
.row .n{font-weight:600}.row .d{color:var(--dim);font-size:13px}
.prog{position:absolute;left:0;bottom:0;height:2px;background:var(--on);width:0}
.len{color:var(--dim);font-variant-numeric:tabular-nums;font-size:13px}
.tag{font-size:11px;border:1px solid var(--line);border-radius:20px;padding:1px 7px;margin-left:6px;color:var(--dim);vertical-align:1px}
.tag.picked{border-color:var(--ok);color:var(--ok)}.tag.latest{border-color:#6a645c}.tag.err{border-color:var(--on);color:var(--on)}
.note{color:var(--warn);font-size:12.5px}
.set{display:grid;grid-template-columns:34px 1fr auto auto;gap:12px;align-items:center;padding:10px 4px;border-top:1px solid var(--line)}
.set:first-of-type{border-top:0}.num{font-size:22px;font-weight:700;color:var(--on)}
.cmd{display:flex;gap:10px;align-items:flex-start;padding:7px 0;border-top:1px solid var(--line)}.cmd:first-child{border-top:0}
code,pre{font:12.5px/1.5 ui-monospace,SFMono-Regular,Menlo,monospace}
.cmd code{background:#0b0a09;border:1px solid var(--line);border-radius:6px;padding:5px 9px;display:block;white-space:pre-wrap;word-break:break-all;flex:1}
.cmd .what{width:230px;flex:none;color:var(--dim);font-size:13px;padding-top:5px}
pre.ref{background:#0b0a09;border:1px solid var(--line);border-radius:8px;padding:14px 16px;overflow:auto;white-space:pre;max-height:640px}
pre.ref b{color:var(--fg)}pre.ref b.g{color:var(--on)}
.grid2{display:grid;grid-template-columns:repeat(auto-fill,minmax(310px,1fr));gap:12px}
.tool h3{margin:0 0 4px;font-size:15px}.tool p{margin:0 0 8px;color:var(--dim);font-size:13.5px}
ul.facts{margin:6px 0 0;padding-left:18px}ul.facts li{margin:6px 0}
.rec{display:grid;grid-template-columns:1fr auto 300px;gap:12px;align-items:center;padding:6px 0;border-top:1px solid var(--line);font-size:13.5px}
.rec audio{width:300px;height:32px}
.tabs{display:flex;gap:6px;flex-wrap:wrap;margin:10px 0 2px}.tabs button.on{border-color:var(--on);color:var(--on)}
details summary{cursor:pointer;color:var(--dim)}
</style></head><body>
<header><div class="bar">
 <span class="brand">haptic-drums</span>
 <nav><a href="#gig">Gig</a><a href="#start">Start</a><a href="#scores">Scores</a><a href="#gestures">Gestures</a><a href="#tools">Tools</a><a href="#learned">Learned</a><a href="#recordings">Recordings</a><a href="#docs">Docs</a></nav>
 <div class="timer" id="timer" title="elapsed, and time left in this score"><span class="up" id="t-up">0:00</span><span class="down" id="t-down">−0:00</span><span class="of" id="t-of"></span></div>
 <div class="status"><span id="srv"><span class="dot"></span>server</span><span class="now" id="now"></span><label class="small" title="play only this part of a score, e.g. from 0:24 to 0:58 (empty: the whole score). Not used by Play the set">from <input id="from" class="sec" placeholder="0:00"> to <input id="to" class="sec" placeholder="end"></label><label class="small" title="play the score round and round, 2 s apart"><input type="checkbox" id="loop"> Loop</label><button class="stop" onclick="stop()">■ Stop</button></div>
</div></header>
<main>
<h1>The trackpad, played</h1>
<p class="lede">Everything we've made in one place. Play buttons send the score to haptic-server, so the pad plays it; reload the page and new or edited scores appear. Space or Esc stops.</p>

<section id="gig"><div class="card gig">
 <div class="big" id="days">–</div>
 <div><b>Sat 26 Dec · Sawa's bonenkai</b> · やまのうえ YUKUTOSHI KURUTOSHI 大忘年インプロ大会, Yokohama 山元町<br>
 <span class="muted small">Open 18:00–23:00 · session 19:00–21:00 · five movements of 60–120 s each</span></div>
</div>
<div class="card"><h2>The set <span class="tag">order not settled yet</span></h2>
 <p class="lede small">The proposed order: an object, the city, the body, a voice that learns to speak and says goodbye to the year, and memory to close.</p>
 <div id="set"></div>
 <div style="margin-top:10px;display:flex;gap:10px;align-items:center"><button class="primary" onclick="playSet()">▶ Play the set on the pad</button><span class="muted small">movements with a score, in order, 4 s apart · Movement 4 is skipped until its clips are joined</span></div>
</div></section>

<section id="start"><h2>Start a session</h2><p class="lede">Start the server first, then the portal, each in its own terminal tab, from the repo folder <code>haptic-drums/haptic-drums</code>. The rest are commands for the terminal.</p>
<div class="card" id="cmds"></div></section>

<section id="scores"><h2>Scores</h2><p class="lede">Each file in <code>score/</code> is a piece written in gestures. Newer versions never overwrite older ones: every revision is a new <code>-vN</code> file.</p>
<div class="tabs" id="tabs"></div><div class="card" id="list"></div></section>

<section id="gestures"><h2>Gestures</h2><p class="lede">The vocabulary of a score: a line is a time, a gesture and key=value settings. Read live from <code>score/score.py</code>, so it's always current. An example line:</p>
<div class="card"><code>0:12   roll  dur=3 hz=900&gt;1600 amp=0.2&gt;0.7 gap=0.25&gt;0.03</code><br><span class="muted small"><code>a&gt;b</code> ramps over the gesture · <code>lo~hi</code> draws at random · <code>+4</code> is 4 s after the previous line · <code>#</code> starts a comment</span></div>
<div class="card"><details open><summary>Every gesture and setting</summary>{{GESTURES}}</details></div></section>

<section id="tools"><h2>Tools</h2><p class="lede">The programs in the repo. Build them with <code>./build.sh</code>; add <code>--external</code> to play the Magic Trackpad.</p>
<div class="grid2" id="toolgrid"></div></section>

<section id="learned"><h2>What we've learned about the pad</h2><div class="card"><ul class="facts">
<li><b>The Magic Trackpad plays ~11 ms bursts on a ~24 ms grid.</b> It can't hold a clean tone; everything sustained carries a 42 Hz buzz, like vocal fry.</li>
<li><b>Sung pitches snap to steps of 41.67 Hz.</b> D4, E4, B4 and D5 land within 20 cents; G4 is 77 cents flat and A4 about a semitone off. Keep melodies between D4 and D5.</li>
<li><b>Loudness goes as drive squared:</b> halving the drive costs about 12 dB. There's a 13 dB cliff between 1.6 and 2 kHz, so high taps need drive 0.5 or more to be heard.</li>
<li><b>Never drive past 1.</b> Full drive on the Magic Trackpad is painfully loud; tone shape stays the same from 0.25 to 0.7, and 1.0 breaks up.</li>
<li><b>Pairs of tones make difference tones</b> down to about 167 Hz, not below about 100 Hz.</li>
<li><b>Dry beats the BOUM:</b> in a loudness-matched A/B, dry had more detail, presence and clarity. Plan: AudioFuse, dry track plus a BOUM send.</li>
<li><b>The contact mic is the main signal</b>, the air mic a crisper second. Plug it straight in: the patch bay caused 50 Hz hum.</li>
<li><b>Record with sox, never ffmpeg</b> (ffmpeg drops about 10% of the audio). Volt 2 input 1, the left channel, is the contact mic.</li>
<li><b>Voices:</b> the clean, sung Iroha (sketch-voice-v6) works best; spoken words are clearer than sung ones. Machine speech recognition (Whisper) hears no speech yet.</li>
<li><b>Export raw for analysis:</b> a peak of exactly −10.00 dBFS means the export went through effects.</li>
</ul></div></section>

<section id="recordings"><h2>Recordings</h2><p class="lede">Takes in the repo folder and <code>recordings/</code>, newest first. These play in the browser, not on the pad.</p>
<div class="card" id="recs"></div></section>

<section id="docs"><h2>Docs</h2><div class="card" id="doclist"></div></section>
</main>
<script>
const CMDS=[
 ["The motor server, for the Magic Trackpad","./haptic-server --external"],
 ["This portal","python3 -I score/portal.py      # then open http://localhost:8780"],
 ["Play a score from the terminal","python3 -I score/score.py score/sketch-voice-v6.txt --countdown 5"],
 ["Set a reverb: loop the 14 s test","tick Loop at the top of this page, then ▶ Pad on reverb-check (Scores → Demos and tests)"],
 ["Print a blank listening sheet (one page, 8 listens)","python3 -I score/listensheet.py   (makes score/cuesheets/listening-sheet.pdf)"],
 ["Print a movement's cue sheet","python3 -I score/cuesheet.py score/mvmt-1-v3.txt   (makes score/cuesheets/mvmt-1-v3.pdf)"],
 ["Check a score without playing","python3 -I score/score.py score/mvmt-3.txt --dry | head -3"],
 ["Start partway through","python3 -I score/score.py score/mvmt-3.txt --from 85"],
 ["Record the contact mic (60 s)",'sox -q -t coreaudio "Volt 2" -c 2 -r 48000 -b 24 take.wav trim 0 60'],
 ["Check a recording's length","soxi -D take.wav"],
 ["The MRI clips with their originals","python3 -I score/mri/player.py      # http://localhost:8765"],
 ["Sing a song through say + formants","./haptic-sing songs/daisy.txt --external"],
 ["Play a tune file, pitch-corrected","python3 play-tune.py songs/daisy-trackpad-v1.txt"]];
const TOOLS=[
 ["haptic-drums","The six-track, sixteen-step drum machine in the terminal, with a sound lab.","./haptic-drums --external"],
 ["haptic-server","Keeps the motor open and plays OSC from score.py, Strudel, Pure Data or Python on UDP 57120.","./haptic-server --external"],
 ["score/score.py","Plays a text score of gestures live on the pad. The composition tool for the set.","python3 -I score/score.py <file> --dry"],
 ["score/portal.py","This page.","python3 -I score/portal.py"],
 ["score/mri/player.py","The MRI clips, each next to its original recording.","python3 -I score/mri/player.py"],
 ["haptic-sing","Sings words to a tune: macOS say, then two formants per frame (nospeaker's method).","./haptic-sing songs/daisy.txt --external"],
 ["play-tune.py","A tune file played with pitch correction from pitch-calibration.json.","python3 play-tune.py songs/daisy-trackpad-v1.txt"],
 ["haptic-hex","The trackpad as a hexagon of six strings: cross an edge to pluck. Live view at 127.0.0.1:8765.","./haptic-hex --external"],
 ["haptic-midi","Plays a MIDI file: the six loudest notes every 8 ms. The Goldberg Variations are in goldberg/.","./haptic-midi goldberg/<file>.mid"],
 ["haptic-gen","Batches of random sounds to record and slice into a sampler.","./haptic-gen --batch 60 --seed 7 --external"],
 ["haptic-sweep","Measures the motor: sweeps, impulses and levels for calibration.","./haptic-sweep --help"],
 ["Strudel and Pure Data","Live-coding front ends that send OSC to haptic-server. See strudel/ and pd/.","python3 strudel/send.py"]];
let D={scores:[],set:[],recordings:[],docs:[]},TAB='piece';
const GROUPN={piece:'Movements',voice:'Voice',sketches:'Sketches',demos:'Demos and tests',mri:'MRI clips'};
const esc=s=>String(s).replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]));
const mmss=s=>Math.floor(s/60)+':'+String(Math.round(s%60)).padStart(2,'0');
async function load(){D=await (await fetch('/data')).json();render()}
function render(){
 const byId=Object.fromEntries(D.scores.map(s=>[s.id,s]));
 document.getElementById('set').innerHTML=D.set.map(([n,t,d,ids])=>{const len=ids?ids.reduce((a,i)=>a+(byId[i]?byId[i].seconds:0),0):0;
  return `<div class="set"><span class="num">${n}</span><div><b>${t}</b> <span class="muted small">· ${d}</span><div class="small muted">${ids?ids.map(i=>'<code>'+esc(i)+'</code>').join(' + '):'<span class="note">not joined yet: score/mri/</span>'}</div></div>
  <span class="len">${ids?mmss(len):''}</span>${ids?`<button onclick='play(${JSON.stringify(ids)})'>▶ Pad</button>`:'<span></span>'}</div>`}).join('');
 document.getElementById('cmds').innerHTML=CMDS.map(([w,c])=>`<div class="cmd"><span class="what">${w}</span><code>${esc(c)}</code><button onclick="copy(this)">Copy</button></div>`).join('');
 const groups=Object.keys(GROUPN).filter(g=>D.scores.some(s=>s.group===g));
 document.getElementById('tabs').innerHTML=groups.map(g=>`<button class="${g===TAB?'on':''}" onclick="TAB='${g}';render()">${GROUPN[g]} <span class="muted">${D.scores.filter(s=>s.group===g).length}</span></button>`).join('');
 document.getElementById('list').innerHTML=D.scores.filter(s=>s.group===TAB).map(s=>`<div class="row" data-id="${esc(s.id)}">
  <div><span class="n">${esc(s.name)}</span>${s.tag?`<span class="tag ${s.tag}">${s.tag}</span>`:''}${s.latest&&!s.tag?'<span class="tag latest">latest</span>':''}${s.error?'<span class="tag err">error</span>':''}
  <div class="d">${esc(s.title)}</div>${s.note?`<div class="note">${esc(s.note)}</div>`:''}${s.error?`<div class="note">${esc(s.error)}</div>`:''}<div class="prog"></div></div>
  <span class="len">${mmss(s.seconds)}</span>
  <span><a class="small muted" href="/score/${esc(s.id)}" target="_blank">text</a> &nbsp;<button onclick='play(["${esc(s.id)}"])' ${s.error?'disabled':''}>▶ Pad</button></span></div>`).join('');
 document.getElementById('toolgrid').innerHTML=TOOLS.map(([n,d,c])=>`<div class="card tool"><h3>${n}</h3><p>${d}</p><div class="cmd" style="padding:0;border:0"><code>${esc(c)}</code><button onclick="copy(this)">Copy</button></div></div>`).join('');
 document.getElementById('recs').innerHTML=D.recordings.map(r=>`<div class="rec"><span>${esc(r.id)}</span><span class="len">${new Date(r.mtime*1000).toLocaleDateString(undefined,{month:'short',day:'numeric'})} · ${r.mb} MB</span><audio controls preload="none" src="/audio/${encodeURI(r.id)}"></audio></div>`).join('')||'<span class="muted">none</span>';
 document.getElementById('doclist').innerHTML=D.docs.map(d=>`<a href="/doc/${d}" target="_blank">${d}</a>`).join(' &nbsp;·&nbsp; ');
 const days=Math.ceil((new Date(2026,11,26,19)-new Date())/864e5);document.getElementById('days').textContent=days>0?days+' days':'today';
}
function copy(b){navigator.clipboard.writeText(b.previousElementSibling.textContent);b.textContent='Copied';setTimeout(()=>b.textContent='Copy',1200)}
async function post(u,b){await fetch(u,{method:'POST',body:JSON.stringify(b||{})})}
function secs(v){v=(v||'').trim();if(!v)return 0;const p=v.split(':').map(Number);return p.length>1?p[0]*60+p[1]:p[0]}
function play(ids,whole){const loop=document.getElementById('loop').checked;
 const f=whole?0:secs(document.getElementById('from').value),t=whole?0:secs(document.getElementById('to').value);
 post('/play',{ids,gap:loop?2:4,loop,from:f||0,to:t||0})}
function playSet(){play(D.set.filter(s=>s[3]).flatMap(s=>s[3]),true)}
function stop(){post('/stop');document.querySelectorAll('audio').forEach(a=>a.pause())}
document.addEventListener('keydown',e=>{if(['INPUT','TEXTAREA'].includes(e.target.tagName))return;if(e.key===' '||e.key==='Escape'){e.preventDefault();stop()}});
async function poll(){try{const s=await (await fetch('/status')).json();
 document.getElementById('srv').innerHTML=`<span class="dot ${s.server?'ok':'no'}"></span>${s.server?'server on':'server off'}`;
 document.getElementById('now').textContent=s.playing&&s.file?`▶ ${s.file}${s.loop?'  ⟲ loop':''}`:'';
 const tm=document.getElementById('timer');tm.classList.toggle('on',!!(s.playing&&s.file));
 if(s.playing&&s.file){const up=Math.max(0,Math.min(s.elapsed,s.seconds));document.getElementById('t-up').textContent=mmss(Math.floor(up));
  document.getElementById('t-down').textContent='−'+mmss(Math.ceil(Math.max(0,s.seconds-up)));document.getElementById('t-of').textContent='of '+mmss(s.seconds)}
 document.querySelectorAll('.row').forEach(r=>{const on=s.playing&&s.file===r.dataset.id;r.classList.toggle('playing',on);
  r.querySelector('.prog').style.width=on?Math.min(100,100*s.elapsed/Math.max(s.seconds,.01))+'%':'0'})}catch(e){}
 setTimeout(poll,250)}
load().then(poll);
</script></body></html>"""

if __name__ == "__main__":
    srv = ThreadingHTTPServer(("127.0.0.1", OPTS["web"]), H)
    print("open http://localhost:%d   (sending to haptic-server on port %d; Ctrl-C quits)" % (OPTS["web"], OPTS["port"]))
    try: srv.serve_forever()
    except KeyboardInterrupt: P.stop()
