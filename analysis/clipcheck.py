import sys, csv, math, subprocess, collections
wav, notesfile, envfile, ZERO = sys.argv[1], sys.argv[2], sys.argv[3], float(sys.argv[4])
MUSIC=None; notes=[]
for line in open(notesfile):
    if line.startswith('# music'): MUSIC=float(line.split('starts at')[1].split()[0]); continue
    p=line.strip().split(',')
    if len(p)>2 and p[2]=='on': notes.append(dict(on=float(p[1]),key=int(p[3]),name=p[4],hz=float(p[5]),vel=float(p[6]),off=float(p[7])))
live=[]; nxt=0; t=0.0; segs=[]; cur=None
while t<30.0:
    while nxt<len(notes) and notes[nxt]['on']<=t+1e-9: live.append(dict(notes[nxt])); nxt+=1
    if live:
        top=max(n['key'] for n in live); keep=[]
        for n in live:
            if n['key']!=top: continue
            a=n['vel']*math.exp(-(t-n['on'])/0.9)
            if t>n['off']: a*=math.exp(-(t-n['off'])/0.04)
            if a>=0.004: keep.append(n)
        live=keep
    s=max(live,key=lambda n:n['key']) if live else None
    k=(s['key'],s['on']) if s else None
    if k!=cur:
        if cur is not None: segs[-1]['end']=t
        if k is not None: segs.append(dict(start=t,end=None,key=s['key'],name=s['name'],hz=s['hz']))
        cur=k
    t+=0.005
if segs[-1]['end'] is None: segs[-1]['end']=30.0
env=[(float(a),float(b)) for a,b in (l.split(',') for l in open(envfile))]
def onset_near(tr):
    best=None
    for i in range(len(env)):
        tt=env[i][0]
        if tt<tr-0.12 or tt>tr+0.25: continue
        prev=[e for _,e in env[max(0,i-10):i]]
        if prev and env[i][1]-sum(prev)/len(prev)>5 and (best is None or abs(tt-tr)<abs(best-tr)): best=tt
    return best
def measure(lines):
    out=subprocess.run(['./tones',wav],input="\n".join(lines)+"\n",capture_output=True,text=True).stdout
    return {round(float(r['t0']),2): r for r in csv.DictReader(out.splitlines())}
wins=[]; prevs=[]; prev=None
for s in segs:
    s['rec0']=ZERO+MUSIC+s['start']; s['rec1']=ZERO+MUSIC+s['end']
    if s['end']-s['start']>=0.08:
        w=f"{s['rec0']+0.03:.3f} {min(s['rec1']-0.01, s['rec0']+0.43):.3f}"
        wins.append(f"{s['hz']:.1f} "+w)
        if prev: prevs.append(f"{prev['hz']:.1f} "+w)
    prev=s
meas=measure(wins); pmeas=measure(prevs)
print(f"{'note':>5} {'hz':>5} {'sent':>6} {'dur':>5} {'onset':>6} | {'note dB':>7} {'h2':>5} | {'other Hz':>8} {'rel':>6} | {'prev Hz':>7} {'rel':>6}")
prev=None; won=0; lost=0; lags=[]; reg=collections.defaultdict(list)
for s in segs:
    dur=s['end']-s['start']; r=meas.get(round(s['rec0']+0.03,2)); on=onset_near(s['rec0'])
    repeat= prev is not None and prev['key']==s['key']
    if on is not None and not repeat: lags.append((on-s['rec0'])*1000)
    onset='rpt' if repeat else ('' if on is None else f"{(on-s['rec0'])*1000:+5.0f}")
    if r:
        f=float(r['fund_db']); oth=float(r['other_db'])-f; h2=float(r['h2_db'])-f
        pr=pmeas.get(round(s['rec0']+0.03,2))
        ptxt=f"{float(pr['fund_hz']):7.0f} {float(pr['fund_db'])-f:+6.1f}" if pr and prev and abs(prev['hz']-s['hz'])>s['hz']*0.05 else " "*14
        if oth>0: lost+=1
        else: won+=1
        reg['under 250' if s['hz']<250 else '250-450' if s['hz']<450 else '450-700' if s['hz']<700 else 'over 700'].append((f,oth,h2))
        print(f"{s['name']:>5} {s['hz']:5.0f} {s['start']:6.2f} {dur:5.2f} {onset:>6} | {f:7.1f} {h2:+5.0f} | {float(r['other_hz']):8.0f} {oth:+6.1f} | {ptxt}{' <- lost' if oth>0 else ''}")
    else:
        print(f"{s['name']:>5} {s['hz']:5.0f} {s['start']:6.2f} {dur:5.2f} {onset:>6} | (under 80 ms)")
    prev=s
lags.sort()
print(f"\nnote was the loudest thing: {won}; something else was louder: {lost}")
if lags: print(f"onset lag: median {lags[len(lags)//2]:.0f} ms, range {lags[0]:.0f} to {lags[-1]:.0f} ms")
for k,v in reg.items():
    n=len(v); print(f"  {k:10} Hz: {n:2} notes, note level avg {sum(a for a,_,_ in v)/n:5.1f} dB, other rel avg {sum(b for _,b,_ in v)/n:+5.1f} dB, h2 rel avg {sum(c for _,_,c in v)/n:+5.1f} dB")
