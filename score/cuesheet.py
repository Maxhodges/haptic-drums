"""Printable cue sheets: every line of a score on a timeline, to follow while it plays and mark up by hand.

    python3 -I score/cuesheet.py score/mvmt-1.txt score/mvmt-2-v5.txt score/mvmt-3.txt
        writes score/cuesheets/<name>.html for each, and score/cuesheets/cue-sheets.pdf with all of them
        (the PDF needs Google Chrome; without it, open the HTML and print from the browser)

One row per score line: when it starts and ends, a bar showing where it sounds in the piece, what it is (the
line's own comment), its gesture and settings, a circle to mark, and room for notes. Section comments
(# --- ...) become headings. Lines that follow one another with +N times and no blank line between share one
row, as one phrase. Times come from the events each line really makes, echoes included.
"""
import html, os, re, subprocess, sys, time

SCORE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, SCORE)
import score as S

OUT = os.path.join(SCORE, "cuesheets")
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"

def mmss(t):
    return "%d:%04.1f" % (int(t // 60), t % 60) if t % 1 else "%d:%02d" % (int(t // 60), int(t % 60))

def sheet(path):
    name = os.path.basename(path)[:-4]
    events = S.read_score(path, 1)
    total = max(e.t + e.length for e in events)
    span = {}
    for e in events:
        a, b = span.get(e.line, (1e9, 0.0)); span[e.line] = (min(a, e.t), max(b, e.t + e.length))
    intro, rows, seen_code, joinable = [], [], False, False
    for n, raw in enumerate(open(path), 1):
        s = raw.strip()
        if not s:
            joinable = False
            continue
        if s.startswith("#"):
            text = s.lstrip("#").strip()
            if text.startswith("---"):
                rows.append(("head", text.strip("- ").strip()))
            elif not seen_code and not rows:
                intro.append(text)
            elif text:
                rows.append(("note", text))
            continue
        seen_code = True
        code, _, comment = raw.partition("#")
        toks = code.split()
        if toks[0].lower() == "mix":
            rows.append(("mix", " ".join(toks))); continue
        a, b = span.get(n, (None, None))
        if joinable and toks[0].startswith("+") and rows and rows[-1][0] == "line":
            # a line a moment after the one before it, with no blank line between: one phrase, one cue row
            r = rows[-1][1]; r["more"].append((toks[1], " ".join(toks[2:])))
            if a is not None:
                r["start"] = a if r["start"] is None else min(r["start"], a); r["end"] = max(r["end"] or 0, b)
            if comment.strip() and not r["what"]: r["what"] = comment.strip()
            continue
        rows.append(("line", dict(n=n, gesture=toks[1], settings=" ".join(toks[2:]), what=comment.strip(),
                                  start=a, end=b, more=[])))
        joinable = True
    return name, total, intro, rows

def render(name, total, intro, rows):
    h = ['<section class="sheet"><header><div><h1>%s</h1><div class="sub">score/%s.txt · %s long · printed %s</div></div>'
         '<div class="legend">○ circle what you like &nbsp; ✗ cross out what to change &nbsp; write in the notes column</div></header>'
         % (html.escape(name), html.escape(name), mmss(total), time.strftime("%d %b %Y"))]
    if intro:   # the score's opening comment, cut to its first sentences: the rest is usually engineering notes
        text = " ".join(intro); cut = text[:300]
        if len(text) > 300: cut = cut[:cut.rfind(". ") + 1] if ". " in cut else cut + "…"
        h.append('<p class="intro">%s</p>' % html.escape(cut))
    ticks = "".join('<span style="left:%.2f%%">%s</span>' % (100 * t / total, mmss(t))
                    for t in range(0, int(total) + 1, 30 if total > 100 else 15))
    h.append('<table><thead><tr><th class="mk"></th><th class="tm">time</th><th class="bar"><div class="ticks">%s</div></th>'
             '<th class="what">what it is · gesture and settings</th><th class="notes">notes</th></tr></thead><tbody>' % ticks)
    for kind, r in rows:
        if kind == "head":
            h.append('<tr class="head"><td colspan="5">%s</td></tr>' % html.escape(r))
        elif kind == "note":
            h.append('<tr class="cmt"><td></td><td></td><td></td><td colspan="2">%s</td></tr>' % html.escape(r))
        elif kind == "mix":
            h.append('<tr class="cmt"><td></td><td></td><td></td><td colspan="2"><b>mix</b> %s</td></tr>' % html.escape(r[3:]))
        else:
            a, b = r["start"], r["end"]
            bar = ('<div class="lane"><div class="span" style="left:%.2f%%;width:%.2f%%"></div></div>'
                   % (100 * a / total, max(0.6, 100 * (b - a) / total))) if a is not None else '<div class="lane"></div>'
            tm = ("%s<br><span class='end'>to %s</span>" % (mmss(a), mmss(b))) if a is not None else "silent"
            what = ('<div class="w">%s</div>' % html.escape(r["what"])) if r["what"] else ""
            h.append('<tr class="ln"><td class="mk">○</td><td class="tm">%s</td><td class="bar">%s</td>'
                     '<td class="what">%s<div class="g"><b>%s</b> %s</div></td><td class="notes"></td></tr>'
                     % (tm, bar, what, html.escape(r["gesture"]), html.escape(r["settings"])
                        + "".join("<br><b>%s</b> %s" % (html.escape(g), html.escape(st)) for g, st in r["more"])))
    h.append("</tbody></table></section>")
    return "\n".join(h)

CSS = """
@page{size:A4 landscape;margin:11mm 12mm}
*{box-sizing:border-box}
body{font:10pt/1.35 -apple-system,'Helvetica Neue',Helvetica,sans-serif;color:#111;margin:0}
.sheet{page-break-after:always}.sheet:last-child{page-break-after:auto}
header{display:flex;justify-content:space-between;align-items:flex-end;border-bottom:2px solid #111;padding-bottom:4px;margin-bottom:6px}
h1{font-size:20pt;margin:0;letter-spacing:-.01em}.sub{color:#555;font-size:9pt}
.legend{font-size:9pt;color:#333;text-align:right}
.intro{font-size:9pt;color:#333;margin:4px 0 8px;max-width:95%}
table{width:100%;border-collapse:collapse;table-layout:fixed}
thead{display:table-header-group}
th{font-size:8pt;font-weight:600;color:#555;text-align:left;border-bottom:1px solid #999;padding:3px 4px;vertical-align:bottom}
td{padding:4px;border-bottom:1px solid #ddd;vertical-align:top}
tr{page-break-inside:avoid}
.mk{width:20px;text-align:center;font-size:13pt;color:#888;line-height:1}
.tm{width:58px;font-variant-numeric:tabular-nums;font-weight:600}.tm .end{font-weight:400;color:#777;font-size:8pt}
.bar{width:170px}
.ticks{position:relative;height:12px}.ticks span{position:absolute;transform:translateX(-50%);font-size:7pt;color:#777;font-weight:400}
.lane{position:relative;height:9px;margin-top:4px;background:#f1f1f1;border-radius:2px}
.span{position:absolute;top:0;bottom:0;background:#d2552e;border-radius:2px;min-width:2px}
.what .w{font-weight:600}
.what .g{font:8pt/1.35 ui-monospace,Menlo,monospace;color:#555;word-break:break-word}
.what .g b{color:#d2552e}
.notes{width:32%;background:repeating-linear-gradient(#fff 0 17px,#ccc 17px 18px)}
tr.head td{font-weight:700;font-size:10.5pt;padding-top:9px;border-bottom:1px solid #111}
tr.cmt td{color:#555;font-style:italic;font-size:9pt}
"""

def main(paths):
    if not paths: sys.exit(__doc__)
    os.makedirs(OUT, exist_ok=True)
    parts = []
    for p in paths:
        name, total, intro, rows = sheet(p)
        body = render(name, total, intro, rows); parts.append(body)
        f = os.path.join(OUT, name + ".html")
        open(f, "w").write("<!doctype html><meta charset='utf-8'><title>%s</title><style>%s</style>%s" % (name, CSS, body))
        print("  %s  %s, %d lines" % (os.path.relpath(f), mmss(total), sum(k == "line" for k, _ in rows)))
    allf = os.path.join(OUT, "cue-sheets.html")
    open(allf, "w").write("<!doctype html><meta charset='utf-8'><title>cue sheets</title><style>%s</style>%s" % (CSS, "\n".join(parts)))
    if os.path.exists(CHROME):
        pdf = os.path.join(OUT, "cue-sheets.pdf")
        tmp = os.path.join(OUT, ".chrome-profile")
        subprocess.run([CHROME, "--headless", "--disable-gpu", "--no-pdf-header-footer", "--user-data-dir=" + tmp,
                        "--print-to-pdf=" + pdf, "file://" + allf], capture_output=True, timeout=120)
        subprocess.run(["rm", "-rf", tmp])
        print("  %s" % os.path.relpath(pdf) if os.path.exists(pdf) else "  no PDF: open %s and print it" % os.path.relpath(allf))
    else:
        print("  no Chrome: open %s and print it" % os.path.relpath(allf))

if __name__ == "__main__":
    main(sys.argv[1:])
