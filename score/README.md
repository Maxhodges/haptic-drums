# Scores

Compose the piece as gestures, not notes. A score is a text file: one gesture per line, a time, and a few
settings. `score.py` turns each gesture into timed events and plays them on the trackpad through
haptic-server. Record the pad while it plays; the score file is the composition, and changing one number and
playing again is a revision.

```text
python3 -I score/score.py score/sketch-1.txt --dry     list every event and check the six-partial budget
python3 -I score/score.py score/sketch-1.txt           play it (haptic-server running, --external for a Magic Trackpad)
python3 -I score/score.py score/sketch-1.txt --from 12 start at 12 s
python3 -I score/score.py score/sketch-1.txt --seed 2  the same score, other random draws
```

It counts down three seconds before playing (`--countdown 0` to skip), sets the server's level to 1
(`--level` to change it), and `--sync` adds three 1 kHz clicks before and after so `analysis/slice.py`-style
alignment is possible. Ctrl-C stops the pad.

## A line

```text
0:12   roll  dur=3 hz=900>1600 amp=0.2>0.7 gap=0.25>0.03     # clicks pile up, rising and getting louder
```

The time is seconds, `m:ss.s`, or `+N` after the previous line. Settings are `key=value`:

| value | means |
|---|---|
| `0.3` | that number |
| `0.1~0.6` | a random number between the two, drawn again for every event |
| `0.25>0.03` | a ramp from the first to the second over the gesture's `dur` |
| `0.3~1.5>0.1~0.6` | a random range that moves over the gesture |

Frequencies, gaps, rates and amplitudes ramp and draw on a log scale, so `hz=150~4000` spends as long in each
octave and `gap=0.5>0.05` accelerates evenly. Each line gets its own random stream from `--seed` and its own
text, so editing one line leaves every other line exactly as it was.

## Gestures

| gesture | settings (default) | what it is |
|---|---|---|
| `click` | hz (1000) amp (0.5) | one 8 ms click |
| `clicks`, `scatter`, `roll` | dur hz amp (0.3) gap (0.5) or rate, stick (0) mut (0.15) | a stream of clicks; `stick` is the chance a click repeats the last one nudged by up to ±`mut`, so runs of about 1 / (1 − stick) |
| `ratchet` | from to count (16) dur (1) curve (1) decay (1) amp (1) | bursts gliding in pitch; curve above 1 bunches them toward the end |
| `bounce` | hz first (0.2) ratio (0.8) count (40) amp (1) | a bouncing ball |
| `tone` | hz dur level (0.5) | a steady sine |
| `sweep` | from to dur level (0.5) | a log sweep |
| `swell` | hz dur level (0.4) attack release partials (1) tilt (0.5) undulate (0) undrate (0.2) drift (0) | a long tone arriving and leaving over seconds |
| `gate` | hz dur level (0.5) rate (6) duty (0.5) depth (1) ramp (1) attack (0.1) release soft (0) | a chopped tone whose rate glides |
| `wash` | hz dur level (0.4) width (2) density (0.6) attack release partials (1) | random frequencies in a band, density swelling and falling |

Amplitudes and levels are absolute drive, 0 to 1. The server adds everything sounding, keeps the six loudest
partials in each 8 ms frame, and never passes 1; `--dry` reports the most partials sounding at once. Clicks,
rolls, ratchets and bounces are sent as individual timed clicks; swell, gate and wash are single server
messages (`/swell`, `/gate`, `/wash`), the same shapes as haptic-gen's long classes, so a live patch can send
them too.

Events go out as OSC bundles a quarter second ahead of their time, and the server plays each on its timetag.
A 30-second test of `sketch-1.txt` ran 1845 frames with one more than 2 ms late.
