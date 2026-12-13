# haptic-drums

**A drum machine that plays through your MacBook's trackpad.**

There is no speaker in a MacBook trackpad, only a small haptic motor that taps the glass to fake a click.
Driven fast enough, that motor makes sound. haptic-drums turns it into a six-track, sixteen-step drum
machine you program live in the terminal: kick, snare, closed hat, open hat, clap and tom, each with a
choice of sounds and its own gain.

New here? [MANUAL.md](MANUAL.md) explains the ideas for a beginner: what the motor can do, why the plate
sounds the way it does, and how Strudel reaches it. This README is the reference.

Mute your Mac. Every sound comes from the trackpad.

```text
  HAPTIC DRUMS   124 bpm   ▶ playing   house

                 1  2  3  4   5  6  7  8   9 10 11 12  13 14 15 16    sound          gain        len scale
  1 kick       [◆] ·  ·  ·   ◆  ·  ·  ·   ◆  ·  ·  ·   ◆  ·  ·  ·     punch          ▮▮▮▮▮▮▮▯▯▯ 100%  16 ×1
  2 snare       ·  ·  ·  ·   ·  ·  ·  ·   ·  ·  ·  ·   ·  ·  ·  ·     crack          ▮▮▮▮▮▮▮▯▯▯ 100%  16 ×1
  3 hat         ●  ·  ·  ·   ●  ·  ·  ·   ●  ·  ·  ·   ●  ·  ·  ·     tick           ▮▮▮▮▮▮▮▯▯▯ 100%  12 ×2
  4 open hat    ·  ·  ●  ·   ·  ·  ●  ·   ·  ·  ●  ·   ·  ·  ●  ·     ride           ▮▮▮▮▮▮▮▯▯▯ 100%  16 ×1
  5 clap        ·  ·  ·  ·   ◆  ·  ·  ·   ·  ·  ·  ·   ◆  ·  ·  ·     hands          ▮▮▮▮▮▮▮▯▯▯ 100%  16 ×1
  6 tom         ·  ·  ·  ·   ·  ·  ·  ·   ·  ·  ·  ·   ·  ·  ●  ·     low            ▮▮▮▮▮▮▮▯▯▯ 100%  16 ×1
```

## Run it

Needs a Mac with a Force Touch trackpad (MacBooks from 2015 on, or a Magic Trackpad 2 or newer),
macOS 12 or later, and the Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/Maxhodges/haptic-drums
cd haptic-drums
./build.sh
./haptic-drums
```

It starts playing the first preset straight away. Press **q** to stop.

```text
./haptic-drums --preset 3 --bpm 150     start on another preset, at another tempo
./haptic-drums --stopped                load but don't play until you press p
./haptic-drums --external               play through a Magic Trackpad instead of the built-in one
./haptic-drums --import kick.wav 1      turn a sample into a sound on track 1 (see Samples)
./haptic-midi song.mid                  play a MIDI file (see MIDI files)
./haptic-server                         an OSC motor server for Strudel, Pd, SuperCollider, Max or Python (see OSC)
./haptic-gen --batch 60 --seed 7        a batch of random sounds to record and slice (see Random sounds)
./haptic-drums --help
```

## Play it

The grid is sixteen sixteenth notes across, one bar. Each step is off `·`, a hit `●` or an accent `◆`.
Each track's playing step is highlighted; the cursor is the cell in brackets. A track can be shorter than
sixteen steps (its unused steps are dimmed) and can run at its own speed, so a 12-step hat at ×2 drifts
against a 16-step kick and comes back round every few bars, the way it does on an Elektron box.

| Keys | What they do |
|------|--------------|
| arrows or **h j k l** | move the cursor |
| **space** | toggle the step: off → hit → accent |
| **p** or return | play / stop |
| **-** **+** | tempo down / up by 5 (80–150 bpm; the drum & bass preset runs at the cap, 150, not the style's usual 170) |
| **<** **>** | tempo down / up by 1 |
| **[** **]** | previous / next sound for this track |
| **,** **.** | gain down / up for this track, 0–150 % |
| **{** **}** | this track's length, 1–16 steps: shorter tracks loop against the others (polymeter) |
| **/** **\*** | this track's speed: ×¼, ×½, ×1, ×2, ×4 (halve or double it) |
| **m** | mute this track |
| **c** | clear this track |
| **C** | clear everything |
| **r** | a random pattern |
| **1** – **4** | presets: house, hip hop, drum & bass, techno |
| **tab** | the sound lab |
| **q** | quit |

## The sounds

Every voice has three sounds, chosen per track with `[` and `]`:

| Voice | Sounds |
|-------|--------|
| kick | **punch** (a 1 kHz → 150 Hz sweep), **boom** (lower and longer), **click** (a sharp transient over a 180 Hz body) |
| snare | **crack** (bright noise), **fat** (darker noise over a 200 Hz body), **tight** (short and high) |
| hat | **tick** (one 3.9 kHz tone), **sizzle** (two random high tones), **soft** (2.8 kHz, quieter) |
| open hat | **ride**, **hiss** (a long noise tail), **bell** (two fixed tones) |
| clap | **hands** (three bursts and a tail), **snap** (one burst), **room** (bursts with a long tail) |
| tom | **low**, **mid**, **high** |

The motor is loud from about 100 Hz to 4 kHz, so every sound lives in that band: a kick is a pitch sweep
rather than a sub, and "noise" is a pair of random tones re-rolled every few milliseconds.

Each sound is a few lines in `drums.swift`: a closure from the hit's age and velocity to a list of tones,
plus how long the hit rings. Adding a fourth sound to a voice is one more entry in its table. Or make your
own in the lab.

## MIDI files

`haptic-midi` plays a Standard MIDI File on the motor: every 8 ms the six loudest sounding notes become
six sine tones. Bach fits; a piano reduction of Mahler does not.

```sh
./haptic-midi aria.mid
./haptic-midi goldberg.mid --speed 1.1 --transpose 12 --from 90
./haptic-midi goldberg.mid --info          # tracks, tempo, length, how often more than six notes sound
```

The repository includes the complete Goldberg Variations, see `goldberg/`. Held notes fade like a plucked string (`--tau` sets how fast); `--bright` adds a second harmonic when
tones are spare; notes below 100 Hz are folded up an octave. The build makes both binaries.

## Samples

Any sound file macOS can read (wav, aiff, flac, mp3, m4a) can be turned into a sound on a track:

```sh
./haptic-drums --import kick.flac 1 --import snare.flac 2
```

The motor never sees audio, so a sample is resynthesised: the analysis keeps the six strongest partials
between 100 Hz and 4 kHz every 4 ms, and playback runs at the motor's own pace, each 8 ms frame taking the
analysis frame for that moment, so the sample plays at its real speed and about every other analysis frame
is skipped. The fine hop is there so the frame that lands on the attack is the attack. Partials below
100 Hz, where the motor is silent, are folded up an octave, so a kick keeps its pitch. Two analysis windows keep the attack sharp
and the low end resolved; a touch of compression keeps the tail audible. Expect a six-partial, lo-fi
version of the sound: pitched material (kicks, toms, bass notes, chops) survives well, noise is crunchy,
subs become their first octave up.

An imported sample is a patch like any other: it sits after the built-in sounds on its track, the
pitch knob transposes it an octave either way, decay below full shortens it, and it persists in the
patches file. Up to 4 s per sample; a 2 s sample is 500 frames.

## OSC

`haptic-server` keeps the motor open and plays whatever arrives over OSC on UDP port 57120, so the
sequencer is not the only way in: Strudel in a browser, Pure Data, SuperCollider, Max or a Python script
sends events, and the server mixes them into 8 ms frames the way haptic-drums does, at most six tones at a
time, loudest first. Mute your Mac and run it in its own window; it prints one line per event.

```text
./haptic-server                      listen on UDP 57120 (where Strudel's relay and SuperDirt clients send)
./haptic-server --port 9000          another port;  --external  a Magic Trackpad;  --dry  log without the motor
python3 strudel/send.py              a test from the terminal: a bar of drums, a melody, a click and a sweep
```

It takes OSC messages and bundles. A bundle's timetag schedules its messages; a timetag that is missing,
immediate or already past plays at once.

| Message | What it does |
|---------|--------------|
| `/dirt/play k v k v …` | A SuperDirt-style event, which is what Strudel sends. `s` is a patch name from patches.json (case, spaces and punctuation are ignored, so `paper_metal` is "paper metal"), a track whose saved patches play (`kick snare hat openhat clap tom`, or `bd sd hh oh cp lt`), `sine`, `tone` or `click`; anything else is a sine. `n` picks among a name's or track's patches. Pitch comes from `midinote` (69 = A4 = 440 Hz; Strudel sends it for every note, `c4` and `60` both being 60), else from `note` as semitones from middle C, or from `freq` in Hz. `gain` and `velocity` multiply, 0 to 1. `duration` or `sustain` is seconds; otherwise `legato` × `delta`, the event's length. `speed` plays a patch faster and higher, like tape. |
| `/sweep from_hz to_hz seconds [level]` | A logarithmic sweep. Each frame is a whole number of periods, at least 8 ms. |
| `/tone hz seconds [level]` | A steady sine. |
| `/chord hz1 hz2 … seconds level` | Up to six sines together. The last two numbers are always seconds and level. |
| `/sample name [level] [speed]` | A patch from patches.json, by name or track. |
| `/hit voice [velocity]` | One drum hit: a track name (`kick snare hat openhat clap tom`, or `bd sd hh oh cp lt`), a track index 0 to 5, a patch name, or `click`. Velocity 0 to 1. |
| `/frame seconds hz amp [hz amp …]` | A raw frame: up to six partials held for `seconds`. The motor still gets whole periods of the lowest partial, at least 8 ms, whatever is asked. |
| `/ratchet from_hz to_hz count seconds [curve] [decay] [velocity]` | `count` bursts over `seconds`, pitch gliding from one to the other. `curve` 1 spaces them evenly, above 1 bunches them toward the end, below 1 toward the start; each burst's level is `decay` times the last. |
| `/bounce hz first_s ratio [count] [velocity]` | A bouncing ball: bursts whose intervals shrink by `ratio` each time and whose levels fall with them, until `count` or an interval under 8 ms. |
| `/swell hz seconds level [attack] [release] [partials] [tilt] [undulate] [undrate] [drift]` | A long tone that takes seconds to arrive and leave, harmonic partials, a slow undulation, a pitch drift. |
| `/gate hz seconds level rate [duty] [depth] [ramp] [attack] [release] [soft]` | A tone chopped `rate` times a second, the rate gliding to rate × ramp, hard or soft edged. |
| `/wash hz seconds level [width] [density] [attack] [release] [partials]` | A texture of random frequencies in a band around hz, its density swelling to the middle and falling. |
| `/stop` | Silence, drop what is scheduled, and print how many frames played since the last stop and how many started more than 2 ms late. |
| `/level x` | Master level, 0 to 1. The motor is never driven past 1. |

`sine` notes fade with the sound lab's tone envelope; `/tone`, `/chord` and `/sweep` hold steady, like
haptic-sweep. `click` is one 8 ms burst of 1 kHz, the click haptic-sweep measured as best (the Gaussian
base waveform on its own makes no sound). Timing, from send.py's bar, melody and sweep on a MacBook Pro:
783 frames, none started more than 2 ms late, every event within a millisecond of its timetag.

[pd/README.md](pd/README.md) does the same for Pure Data: `pd/first.pd` is a metro sending `/hit kick 1`
plus a ratchet and a bounce, standalone in plugdata or as a plugin inside Bitwig. `pd/track1-scatter.pd` is track 1
of a five-track piece, seeded random clicks that learn to relate, on the `stickydice` abstraction the other tracks
will share.
[strudel/README.md](strudel/README.md) goes from a fresh Strudel tab to the motor playing: Strudel's own
relay (`npx @strudel/osc`, which needs Node 18 or newer) turns its WebSocket output into these UDP messages,
and [strudel/first.js](strudel/first.js) is a pattern to start from.

## Scores

[score/README.md](score/README.md): compose in gestures instead of placing notes. A text score of lines like
`0:12 roll dur=3 hz=900>1600 amp=0.2>0.7 gap=0.25>0.03` plays live on the pad through haptic-server, and the
recording of the pad is the piece. `score/sketch-1.txt` is a 30-second example.

## Singing

`./haptic-sing songs/daisy.txt --external` sings words to a tune. A song is one line per note: the note, its
length in beats and what macOS's voice should say (`G4 3 day`). Each syllable is spoken by `say`, its two
strongest formants are found every 10 ms (nospeaker's method and analysis code, MIT license, by Cody Collier),
the vowel is stretched to fill the note, and the motor plays the formants restarted at the note's pitch, so the
buzz carries the tune. Options: `--voice <name>`, `--bpm <n>`, `--transpose <semitones>`, `--level <0…1>`.
`songs/daisy.txt` is the chorus of Daisy Bell (1892).

## Random sounds

`haptic-gen` plays batches of random sounds to record as raw material for a DAW, with a contact mic on the
glass and an air mic as the two channels of one file. In a DAW an excitation is coloured afterwards by
filters, resonators and reverb; here the plate is all three (modes near 330, 390, 1080, 1250, 1540 and
1920 Hz, each ringing about half a second), so the generator makes excitations and chooses, per sound, how
they sit against the modes: on one, or deliberately between two. Nothing changes faster than one 8 ms
frame, so there is no audio-rate FM; an FM-like spectrum is set directly as six inharmonic partials.

```text
./haptic-gen --batch 60 --seed 7                      sixty sounds, every class, a 1.5 s gap between them
./haptic-gen --batch 20 --seed 7 --class click,tone   only these classes;  --gap 2  a longer gap
./haptic-gen --batch 20 --seed 9 --long              the long classes only: swell, gate, wash, 4 to 20 s each
./haptic-gen --class tone --seed 123                  replay one sound
./haptic-gen --mutate 123 --class tone --amount 0.1   eight variations of it (--batch 12 for twelve)
./haptic-gen --batch 12 --seed 1 --dry                list without playing
./haptic-gen --batch 60 --seed 7 --external           a Magic Trackpad: its own modes, at --level 0.3 (full drive on it is painful)
python3 -I analysis/slice.py gen-7.wav gen-7.csv      cut the recording into one WAV per sound
python3 -I analysis/slice.py gen-7.wav gen-7.csv --grid 4   also gen-7-grid.wav: every sound in a 4 s cell, for a sampler's beat slicing
python3 -I analysis/sortslices.py gen-7.csv            copy the slices into gen-7-by-class/, one folder per class, named by pitch and shape
```

A sound is a class and a seed, and the same two always give the same frames (a SplitMix64 generator in the
program, so it holds across runs and Swift versions). The classes: **click**, one to three frames on a mode
or between modes with a small pitch drop; **tone**, 0.2 to 2 s with attack and release, harmonic or
inharmonic partials, vibrato and drift; **sweep**, a log sweep either way over 0.2 to 4 s, curved, faded,
sometimes stalling on a mode; **ratchet**, a train of bursts whose rate accelerates, slows or swells
between 4 and 60 a second, where it fuses into a pitch; **texture**, a random frequency every frame within
a band, with a density of frames that sound. Three long classes stay out of a batch unless `--long` or
`--class` asks for them: **swell**, a tone of 4 to 20 s that takes seconds to arrive and leave, with a slow
undulation; **gate**, a tone chopped 2 to 16 times a second, speeding up or slowing over the sound, hard or
soft edged, closing fully or part way; **wash**, a texture of 5 to 20 s whose density and band rise and fall
once or twice. Short sounds are loud and long ones softer, since the plate's
response changes so much with drive. Levels are the only volume and are never pushed past 1; the frames
are whole periods of the loudest partial, at least 8 ms, on the wall clock, as in haptic-sweep. `--level`
scales everything, sync clicks included, and every CSV row records the pad and the level it was played at.

With `--external` the sounds sit on a Magic Trackpad's modes instead: 250, 740, 968, 1130, 1709 and 2126 Hz,
from a sweep of one with `haptic-sweep --external` (`analysis/magic-trackpad-response.csv`). That pad is loud
in a wide band from 100 to 320 Hz, fades above 2.2 kHz where the built-in pad is still strong, and at full
drive is far louder than a MacBook's, so `--external` also sets the level to 0.3 unless `--level` says otherwise.

A batch starts with the three sync clicks of `haptic-midi --clicks` (12 ms of 1 kHz, 250 ms apart), plays
the sounds a second later, and ends with the clicks again. It writes `gen-<seed>.csv`: index, class,
seed, start time after the first click, duration, and the parameters as key=value pairs, so any sound can be
replayed or mutated. `analysis/slice.py` (standard library only) finds the opening clicks in the recording
as three spikes 250 ms apart near 1945 Hz, checks the closing ones and stretches the times to match, and
writes `<index>-<class>-<seed>.wav` for each sound, from its start to the next one's, ring-down included,
both channels kept. It reports any slice that is near-silent. Name the recording after the CSV
(`gen-7.wav` for `gen-7.csv`). A sampler's onset detection cannot cut a batch, since a ratchet is twenty
onsets and a fade-in is none, so `--grid 4` also writes `gen-7-grid.wav` with every sound in a cell of
exactly 4 s (two bars at 120 bpm), in order: slice that by beats or into equal divisions and slice n is
sound n.

## The sound lab

Press **tab** for a sound-design sandbox in the spirit of Elektron's Model:Cycles: six machines, one set
of knobs, and a dice.

```text
  HAPTIC DRUMS · SOUND LAB   124 bpm   ↻ looping on the beat   sequencer playing underneath

  machine    kick   snare   metal   perc   tone   chord    1-6
  patch     velvet metal

  > pitch    ▮▮▮▮▮▮▮▮▮▮▮▮▯▯▯▯▯▯▯▯ 0.61  1842 Hz
    decay    ▮▮▮▮▮▮▯▯▯▯▯▯▯▯▯▯▯▯▯▯ 0.31  107 ms
    color    ▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▯▯▯▯ 0.80
    shape    ▮▮▮▮▮▯▯▯▯▯▯▯▯▯▯▯▯▯▯▯ 0.25
    sweep    ▮▮▯▯▯▯▯▯▯▯▯▯▯▯▯▯▯▯▯▯ 0.10
    contour  ▮▮▮▮▮▮▮▮▮▮▯▯▯▯▯▯▯▯▯▯ 0.50  42 ms sweep
    punch    ▮▮▮▮▮▮▮▮▮▮▮▮▮▮▯▯▯▯▯▯ 0.70
```

| Machine | What it is |
|---------|------------|
| kick | a pitch-swept thump; color adds an upper partial, shape a second harmonic |
| snare | a body tone against noise; color balances them, shape moves and widens the noise band |
| metal | three inharmonic partials; color spreads them apart, shape makes them shimmer |
| perc | a tuned drum: root plus one partial, color its interval, shape its weight |
| tone | a note with one harmonic on top: color picks which, shape how loud |
| chord | three or four notes; color picks the chord, shape past half spreads the top note up an octave |

Every machine shares **pitch**, **decay**, **sweep** (pitch sweep amount), **contour** (sweep time) and
**punch** (a click on top).

| Keys | What they do |
|------|--------------|
| **r** | a random patch on this machine |
| **R** | a random patch on a random machine |
| **1** – **6** | pick the machine |
| **↑ ↓** | pick a knob |
| **← →** | turn it by 0.05 (**<** **>** by 0.01); each turn plays the sound |
| **space** | play it |
| **a** | loop it on the beat, with the sequencer still playing underneath if it is |
| **s** then **1** – **6** | save the patch into that track, where it becomes the track's current sound |
| **tab** or esc | back to the sequencer |

Saved patches persist in `~/Library/Application Support/haptic-drums/patches.json`, one list per track, and
show up after the built-in sounds when you cycle with `[` and `]`. Edit or delete them there.

## What the motor measures as

The conclusions, as they stand on 13 December 2026. The log they come from follows, in the order the
measurements were made, with the entries later results overturned marked as superseded.

- **Timing.** One motor call takes 3.75 ms and about one in ten takes 9 ms, so frames are 8 ms or longer
  and always a whole number of the tone's periods; a frame shorter than one period stalls the driver.
  Frames are scheduled on the wall clock from their planned start, so a 9 ms call delays only its own frame
  by a millisecond and the next one starts on time; nothing accumulates. haptic-server counts a frame as
  late when it starts more than 2 ms after its time and reports the count on `/stop` (none in its tests),
  and it refuses to shorten a frame below one period of the lowest tone it carries.
- **Pitch** reads best from F#3 to F#4 (185 to 370 Hz) on the built-in pad. Above 450 Hz a note is heard
  an octave up, because its second harmonic lands on a plate mode and is louder than the note; below about
  230 Hz the motor is a click train that rings the plate rather than a pitched instrument through the air.
  The firmware quantises frequency near 1 kHz in steps of about 40 Hz.
- **The plate's modes** on the built-in pad are near 330, 390, 1080, 1250, 1540 and 1920 Hz (also 850,
  2300, 2540, 2920 Hz), each ringing 0.4 to 0.7 s. A Magic Trackpad is different: loud from 100 to 320 Hz,
  modes at 740, 968, 1130, 1709 and 2126 Hz, fading above 2.2 kHz (`analysis/magic-trackpad-response.csv`).
- **Drive.** The drive curve is off by default; `--curve` turns it on. What it applies when on is the
  table in `drums.swift`: 60% up to 600 Hz, 35% at 1.5 kHz, 70% from 2 kHz. The earlier rules in the log
  ("full drive for the low notes", "a third from 300 Hz to 1.5 kHz", "half drive from 350 to 600 Hz") are
  superseded by it.

### The log

Two phone recordings of `haptic-sweep` on a MacBook Pro (December 2026, an air gap, so levels are rough):

- **The plate has strong resonances**, and they dominate what reaches the air. The loudest is around
  220 to 265 Hz; others sit near 330, 385, 850, 1080, 1250, 1540, 1920, 2300, 2540, 2920, 3460 and 3850 Hz.
  A commanded tone often comes out quieter than the resonance nearest to it, so a melody is recoloured by
  a comb of peaks. Expect pitch to read best between about 150 Hz and 1.5 kHz, where the peaks are dense
  enough to be near any note.
- **Below about 100 Hz** nothing at the commanded frequency reaches the air. The motor acts as a pulse
  train that rings the 220 Hz mode. The fundamental is felt through the glass, not heard.
- **Above about 5 kHz** the output collapses to a buzz near 385 Hz, which is the rate at which the
  motor calls go through. The firmware may also quantise frequency up there; a finer test is needed.
- **A melody is only heard as written between about 250 and 450 Hz** (Goldberg Aria, top voice alone,
  30 s, note by note against the player's own log). Timing was not the problem: every note started within
  1 to 21 ms of when it was sent, no drift over 32 s, and the previous note had faded 20 to 30 dB by the
  time the next one measured. Pitch was: of 38 notes, 32 were heard as something other than the note.
  Every note above 450 Hz came out an octave up, because its second harmonic lands on a plate mode (1230,
  1418, 1541, 1635, 1945 Hz) and is 13 to 37 dB louder than the note itself, which is also 20 dB quieter
  than notes under 450 Hz. Under 450 Hz the note wins only when it sits on a mode: G4 (392 Hz, on the 387
  mode) and D4 were clean, while A4, E4, F#4 and A3 lost to the 387 and 311 Hz modes by 3 to 19 dB.
  Timing fixes cannot help this; choosing the register and the notes can. The same clip an octave down
  (melody at 110 to 494 Hz) was heard as the note in 19 of 38 cases and the notes came out 15 dB louder on
  average; what still fails is notes under 200 Hz (A2, D3, E3, A3 lose to a mode near 223 to 275 Hz by 7 to
  16 dB) and G4 and A4, which lose to modes near 1113 and 1266 Hz. The clean notes were F#3 to F#4, 185 to
  370 Hz. `analysis/clipcheck.py` makes this table from a recording and the clip's note log.
- **60% drive, not full, for the low notes** (the chromatic scale again, every note at a flat 60%, pitch judged
  by harmonic spacing rather than the loudest peak, octave errors forgiven as the ear forgives them): 21 of 23
  notes at the right pitch, against 10 of 23 with full drive below C4. Only D#3 and B4 still come out as other
  notes. Full drive was ringing the 320 to 370 Hz modes over everything below C4; at 60% the note itself or its
  octave is the loudest thing for E3, F3, F#3, A3, A#3, B3, C4. The drive curve in all three programs is now
  60% up to 600 Hz. `analysis/periodpitch.swift` is the harmonic-spacing pitch estimator.
- **The plate's own scale, measured the other way round** (superseded by the 60% result above; that map was
  made from the full-drive scale) (what pitch actually came out for each command in
  the chromatic scale recording, `analysis/pitchout.swift`, inverted into `analysis/outmap.csv`): the plate
  can be made to produce C#4, E4, F4 and F#4 cleanly and D#4, A4, A#4, C#5 and D5 marginally, nothing else
  between D3 and C5. The command that produces a note is often not the note: its E4 (333 Hz) comes out
  loudest and purest when F#3 (185 Hz) is commanded at full drive, and its C#4 (280 Hz) when B3 is. Every
  command from D3 to A3 produces E4, F4 or F#4. `haptic-midi --map` plays in this scale: each wanted note
  becomes the nearest producible one, keeping the tune's shape, and the command sent is the one that
  produced it.
- **`haptic-midi --fit`** moves every note by octaves into G3 to C5 and picks, from the note map below, the
  octave that plays best, preferring to stay in the octave the previous note chose so phrases keep their
  shape. For the Aria's melody that means an octave down with A3, E3 and D3 folded back up.
- **Note map, D3 to C5** (chromatic scale, 0.75 s a note, through the drive curve, phone recording; the
  "half drive from 350 to 600 Hz" at the end is superseded by the 60% result above).
  Clean, the note at least 6 dB above any plate mode: E4, F4, F#4, A#4, B4. Note wins but coloured: A4.
  Marginal, a mode within 6 dB of the note: G3, G#3, A#3, B3, C4, C#4, D4, D#4, G4, C5. Lost, a mode
  louder than the note: D3, D#3, E3, F3, F#3, A3 (all to the 322 to 369 Hz modes, which the frame restarts
  ring at full drive) and G#4 (to 363 Hz). The notes above G4 were also quiet, at the room's noise floor,
  so 350 to 600 Hz now gets half drive instead of a third. `haptic-sweep --scale` plays the test.
- **Longer frames do not rescue the low notes.** D3, F3, A3 and C4 at full drive with frames of 8, 24, 48
  and 96 ms (always whole periods): the gap between the note and the loudest 260 to 370 Hz mode stayed
  within 3 dB of itself at every frame length, so the modes are rung by the note, not by the frame
  restarts. Frames of 50 ms and more also cost the note itself 6 to 10 dB. 8 ms frames stay. Below about
  230 Hz the motor is not a pitched instrument through the air; it is a click train that rings the plate.
  `haptic-sweep --frames` plays the test.
- **The drive curve is off by default** (`--curve` turns it on in haptic-drums, haptic-midi and the sweep tests):
  the raw signal is more expressive and interesting, and the curve is kept for when a tune has to be in tune.
- **The measured drive curve**, the one that is live when `--curve` is on: 60% up to 600 Hz, 35% from
  600 Hz to 1.5 kHz, up to 70% by 2 kHz. `haptic-midi --curve` turns it on.
- **Drive level matters, differently in each register** (five tones, each at six drive levels, phone
  recording; the rule at the end, full drive low and a third in the middle, is superseded by the 60%
  result and the drive curve above). At 400 Hz full drive is badly distorted: the 2nd harmonic ends up 14 dB above the note and
  the 850 Hz mode 21 dB above it, while at 20 to 35% drive the note is the loudest thing by a margin.
  At 1 kHz the 2nd harmonic sits 9 dB above the note at every level (the plate radiates 2 kHz far better
  than 1 kHz) and full drive only compresses. At 2 kHz the note dominates at every level; 70% is the
  sweet spot. Below 300 Hz the opposite holds: at 220 Hz the motor barely moves until 50% drive and what
  is heard is the 387 Hz mode rung by the frame restarts, and at 150 Hz no level makes the note the
  loudest thing. So: low notes need full drive, notes from 300 Hz to 1.5 kHz want about a third, high
  notes about two thirds.
- **The firmware quantises frequency** near 1 kHz in steps of about 40 Hz (4%, two thirds of a semitone):
  commanded 1050, 1060, 1070 and 1080 Hz all came out at 1038 Hz, 1090 to 1130 at 1079, then 1120.
- **Plate modes and their ring**, from the decay after a short burst: strongest near 1945, 1055, 328, 1688,
  1172, 1547, 1312, 2977, 844 and 2320 Hz, each taking 0.4 to 0.7 s to fade by 60 dB. A note on a mode
  rings into the next note.
- **One motor call takes 3.75 ms, and about one in ten takes 9 ms**, regardless of frequency or frame
  length. Creating the actuation is free; `MTActuationActuate` is the cost. Frames of 4 ms therefore
  cannot keep time (the sweep ran 10 to 20% slow), frames of 10 ms can. A 4 ms frame at 100 Hz, shorter
  than one period, stalls the driver for up to a second. Calls do not queue: a new actuation returns at
  once and replaces the old one. The occasional 9 ms call is absorbed by scheduling every frame from its
  planned start on the wall clock: that frame runs a millisecond late, the next starts on time.

## How it works

The trackpad's motor is driven directly through MultitouchSupport, a private macOS framework, the way
[nospeaker](https://github.com/os6/nospeaker) does it; the motor driver here is taken from that project.
Every 8 ms (or sooner, to land the next step exactly on the grid) the sequencer mixes the tones of every
drum still ringing into one actuation, up to six tones at a time, and sends it to the motor. Tempo changes
take effect on the next step, so turning the knob while it plays never skips.

The motor is never driven past its normal maximum: tone strengths are normalised and the overall level is
clamped. MultitouchSupport is undocumented and may change with any macOS update.

## Credits

Built on [nospeaker](https://github.com/os6/nospeaker) by Cody Collier (MIT), which found that the trackpad
could talk in the first place. The motor driver and the retriggered-tone technique come from there.

MIT License.
