# Scores

Compose the piece as gestures, not notes. A score is a text file: one gesture per line, a time, and a few
settings. `score.py` turns each gesture into timed events and plays them on the trackpad through
haptic-server. Record the pad while it plays; the score file is the composition, and changing one number and
playing again is a revision.

**The portal:** `python3 -I score/portal.py`, then http://localhost:8780. One page with every score (play buttons
on the pad), the set for 12/26, the gestures, the commands and tools, what we've learned about the pad, and the
recordings.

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
| `vowel` | v (a) dur (2) level (0.5) glide (0.4) attack (0.08) release (0.15) note | a voice: frames of formant tones. `v` is a vowel (a i u e o, or m n for a hum) or several in turn, gliding between them (`v=aoi`); `note=D5` puts the first formant on a pitch |
| `breath` | dur (2) level (0.2) lo (900) hi (2600) attack release frame (0.024) | a whisper: two random tones in the band each frame, frames long enough for the Magic Trackpad |
| `speak` | text level (0.5) syl (0.25) gap (0.15) glide (0.4) attack (0.03) release (0.06) note stammer | romaji syllables split by `-`, words by `_`: `text=yu-ku-to-shi_ku-ru-to-shi`. A syllable may add `:note` and `:seconds` (`dai:D5:1.2`); write sharps as flats (`Gb4`), as `#` starts a comment. Settings ramp over the syllables. `stammer` is the chance a syllable's start is tried 1–3 times first |

### Voices

`vowel` and `speak` also take `formants` (2; 1–3), `scale` (1; formant scale: 0.7 bigger and darker, 1.3 smaller),
`jitter` (0.03; random wobble of each formant per frame), `frame` (0.024 s per frame; random or longer frames make
the buzz grainy), `stutter` (chance per frame of the frame frozen and chopped) and `jump` (chance per frame of a
glitch to another vowel). `keepf1=1` plays a sung note as an extra partial and keeps the first formant, so a and u stay apart when
sung (by default the note replaces F1). `wander` (0.15 is about ±15%) drifts the formants slowly and smoothly, changing
direction every `wrate` (0.4) s: organic where `jitter` is gritty. On the Magic Trackpad every frame is one ~11 ms burst on a ~24 ms grid, so a held vowel
is a 42 Hz buzz, like vocal fry. Formants above 1.6 kHz are sent 3× stronger, as the pad plays them about 10 dB weaker.
Measured on 19 Dec 2026, the five vowels come out 4.5–12 dB apart in spectral shape: i and o differ most, a and u least.

### Metal and glitches

Any gesture made of clicks (`click`, `clicks`/`scatter`/`roll`, `ratchet`, `bounce`) also takes:

| setting | means |
|---|---|
| `metal=0.06` | the chance a click rings like struck metal: four inharmonic partials (1, 1.59, 2.14, 2.65 × its pitch) for 12–24 ms |
| `hat=0.2` | the chance a click becomes a hi-hat: a burst of random 2.4–4 kHz noise (`hatlo`, `hathi` to move it), `hatlen` seconds long (default `0.016~0.05`), dying away |
| `accent=0.03` | the chance a plain click is pushed: its drive times `boost` (default 2), up to 1 |
| `boost=1.6` | how much louder glitches and accents are than the click they replace (glitches default to 1) |
| `glitch=0.03` | the chance a click glitches: half the time a dash (held for `dash` seconds, default `0.04~0.12`), half the time a stutter of 3–6 quick repeats |

They draw from their own random stream, so adding them to a line changes which clicks ring or glitch, never
when or how loud the clicks are: adding `metal=0.06 glitch=0.03` to sketch 2's tap lines
would keep it tap for tap the same.

### Echoes

Any line can come back: `echo=4 delay=0.8 fb=0.7` repeats every event of the line four times, 0.8 s apart,
each repeat keeping 70% of the drive (about −6 dB on the pad). `fb=1` never fades. `shift=0.97` sinks each
repeat in pitch, `1.05` climbs. `accel=0.8` shortens each gap, so an echo bunches up into a ratchet. `delay`,
`fb` and `shift` can ramp over a gesture's `dur`, so the echoes of a stream of clicks can tighten as it goes.
`until=130` is a hard stop: nothing from that line sounds after 130 s, echoes included. Adding echo settings
never changes the line's own events.

### A mixer

A line `mix drones=1.3 click=0.9` scales whole layers. `drones` is everything but the taps; a gesture name
(`pass`, `wash`, `swell`, `gate`, `sweep`, `tone`) picks one layer. On the pad, output goes roughly as drive
squared (measured with `demo-grid.txt`), so ×1.4 is about +6 dB and halving is about −12 dB.

### Things going by

`pass hz dur level speed dist at partials tilt`: a source driving past. `speed` is in m/s (10 a cyclist, 30 a
car, 80 a fast train), `dist` the closest distance in metres, `at` when it is closest (0…1 of `dur`: 0 means already
receding, 1 still arriving). The pitch falls through the pass by the real Doppler shift and the loudness follows
distance, sent as a chain of 40 ms sweeps with `partials` harmonics.

The piece so far: `mvmt-1.txt` (sketch 2 with metal rings, dashes and stutters; the same as `sketch-3-v1.txt`)
and `mvmt-2.txt` (tiny cymbals, passing vehicles, a glitter, a shimmer; the same as `sketch-3-v2.txt`).
`mvmt-2-v2.txt` rebalances mvmt 2 after its first recording: on the Magic Trackpad a tap loses about 12 dB
between 1.5 and 4 kHz, so v2 keeps the taps lower and harder and the vehicles quieter.
`mvmt-2-v3` keeps the high taps and drives them hard; `v4` makes the passing objects heavy; `v5` adds
dynamics: drones mixed up, taps a little lower, accents and louder glitches.
`mvmt-3` is about memory: a motif and its echoes, which tighten into ratchets, stop fading and run away,
then a hard stop, silence, and the motif alone.
Revisions get new files (`-v2`, `-v3`…) so a version you liked never changes under you.

Amplitudes and levels are absolute drive, 0 to 1. The server adds everything sounding, keeps the six loudest
partials in each 8 ms frame, and never passes 1; `--dry` reports the most partials sounding at once. Clicks,
rolls, ratchets and bounces are sent as individual timed clicks; swell, gate and wash are single server
messages (`/swell`, `/gate`, `/wash`), the same shapes as haptic-gen's long classes, so a live patch can send
them too.

Events go out as OSC bundles a quarter second ahead of their time, and the server plays each on its timetag.
A 30-second test of `sketch-1.txt` ran 1845 frames with one more than 2 ms late.
