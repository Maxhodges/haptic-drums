"""Copy a batch's slices into one folder per class, named so a sampler lists them by kind.

    python3 -I analysis/sortslices.py gen-7.csv [gen-7-slices/] [gen-7-by-class/]

Each slice <index>-<class>-<seed>.wav becomes <class>/<class>-<index>-<hint>.wav, where the hint is the
parameter that tells the sounds apart by ear: a tone's or click's pitch, a sweep's start and end, a
ratchet's pitch and shape, a texture's centre. The CSV is what haptic-gen wrote; the slices are what
slice.py wrote from it.
"""
import os, shutil, sys

def hint(cls, p):
    g = lambda k: p.get(k, "")
    if cls == "tone":    return "%shz-%s" % (g("hz").split(".")[0], g("partials"))
    if cls == "click":   return "%shz-%s" % (g("hz"), g("where"))
    if cls == "sweep":   return "%sto%shz" % (g("from"), g("to"))
    if cls == "ratchet": return "%shz-%s-%s" % (g("hz"), g("shape"), g("pitch"))
    if cls == "texture": return "%shz-density%s" % (g("center"), g("density"))
    if cls == "swell":   return "%shz-%ss" % (g("hz").split(".")[0], g("seconds").split(".")[0])
    if cls == "gate":    return "%shz-%sps-%s" % (g("hz").split(".")[0], g("gaterate"), g("edge"))
    if cls == "wash":    return "%shz-%ss" % (g("center"), g("seconds").split(".")[0])
    return g("hz") or g("seconds")

def main(args):
    if not args:
        sys.exit(__doc__)
    csv = args[0]
    base = os.path.splitext(os.path.basename(csv))[0]
    src = args[1] if len(args) > 1 else base + "-slices"
    dst = args[2] if len(args) > 2 else base + "-by-class"
    n, counts = 0, {}
    for line in open(csv):
        p = line.rstrip("\n").split(",", 5)
        if p[0] in ("index", "end") or len(p) < 6:
            continue
        index, cls, seed, params = int(p[0]), p[1], p[2], p[5]
        kv = dict(s.split("=", 1) for s in params.split() if "=" in s)
        old = os.path.join(src, "%d-%s-%s.wav" % (index, cls, seed))
        if not os.path.exists(old):
            print("missing:", old)
            continue
        os.makedirs(os.path.join(dst, cls), exist_ok=True)
        new = os.path.join(dst, cls, "%s-%02d-%s.wav" % (cls, index, hint(cls, kv)))
        shutil.copyfile(old, new)
        counts[cls] = counts.get(cls, 0) + 1
        n += 1
    print("%d slices into %s/: " % (n, dst) + ", ".join("%s %d" % kv for kv in sorted(counts.items())))

if __name__ == "__main__":
    main(sys.argv[1:])
