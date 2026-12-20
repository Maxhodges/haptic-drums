"""A generic listening sheet: one page, a row per time slot, a column per listen. Write a word in the box for the
moment you hear something, reading the time off a stopwatch. Works for any movement, so print a stack of them.

    python3 -I score/listensheet.py                     0:00 to 3:00 in 10 s slots, 8 listens
    python3 -I score/listensheet.py --slot 5 --length 120 --listens 6

Writes score/cuesheets/listening-sheet.html and .pdf (the PDF needs Google Chrome; without it, print the HTML).
"""
import argparse, os, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from cuesheet import OUT, to_pdf

def mmss(t):
    return "%d:%02d" % (t // 60, t % 60)

def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--slot", type=int, default=10, help="seconds per row (default 10)")
    ap.add_argument("--length", type=int, default=180, help="seconds the sheet covers (default 180)")
    ap.add_argument("--listens", type=int, default=8, help="columns, one per listen (default 8)")
    a = ap.parse_args()
    rows = -(-a.length // a.slot)
    # fit the rows to one A4 portrait page: about 240 mm for the table under the header
    row_mm = max(6.0, min(16.0, 252.0 / (rows + 1.6)))
    head = "".join('<th><div class="n">%d</div><div class="blank">date / version</div></th>' % (i + 1)
                   for i in range(a.listens))
    body = "".join('<tr%s><td class="t">%s<span>–%s</span></td>%s</tr>'
                   % (' class="min"' if (r * a.slot) % 60 == 0 and r else "", mmss(r * a.slot),
                      mmss(min(a.length, (r + 1) * a.slot) - 1), "<td></td>" * a.listens)
                   for r in range(rows))
    css = """
@page{size:A4 portrait;margin:10mm 10mm}
*{box-sizing:border-box}
body{font:9pt/1.3 -apple-system,'Helvetica Neue',Helvetica,sans-serif;color:#111;margin:0}
header{display:flex;justify-content:space-between;align-items:flex-end;border-bottom:1px solid #444;padding-bottom:3px;margin-bottom:5px}
h1{font-size:15pt;margin:0;font-weight:700}
.fill{font-size:10pt;color:#333}.fill span{display:inline-block;width:62mm;border-bottom:1px solid #999;margin-left:4px}
.hint{font-size:8pt;color:#666;margin:0 0 5px}
table{width:100%;border-collapse:collapse;table-layout:fixed}
th{font-weight:400;border:1px solid #999;padding:2px 3px;vertical-align:top;height:13mm}
th .n{font-weight:700;font-size:11pt}th .blank{font-size:6.5pt;color:#999;margin-top:5mm}
th.t{width:19mm;border:none;text-align:left;vertical-align:bottom;font-size:7.5pt;color:#666}
td{border:1px solid #bbb;height:ROWmm}
td.t{border:none;border-top:1px solid #bbb;font-weight:700;font-size:10pt;font-variant-numeric:tabular-nums;vertical-align:top;padding:1px 2px}
td.t span{font-weight:400;font-size:7.5pt;color:#777}
tr.min td{border-top:2px solid #555}
""".replace("ROW", "%.1f" % row_mm)
    html = ("<!doctype html><meta charset='utf-8'><title>listening sheet</title><style>%s</style>"
            "<header><h1>Listening sheet</h1><div class='fill'>movement<span></span></div></header>"
            "<p class='hint'>One column per listen. Start the stopwatch with the piece and write a word in the box for "
            "the moment: ○ for what you like, ✗ for what to change. Rows are %d s; the darker lines are whole minutes.</p>"
            "<table><thead><tr><th class='t'>time</th>%s</tr></thead><tbody>%s</tbody></table>"
            % (css, a.slot, head, body))
    os.makedirs(OUT, exist_ok=True)
    f = os.path.join(OUT, "listening-sheet.html")
    open(f, "w").write(html)
    pdf = to_pdf(f)
    print("  %s  %s in %d s slots, %d listens" % (os.path.relpath(pdf or f), mmss(a.length), a.slot, a.listens))

if __name__ == "__main__":
    main()
