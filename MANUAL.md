# The trackpad as an instrument: a beginner's manual

This is the plain-language companion to the README. The README records what was measured and how each
program is run; this explains the ideas, in the order you need them. Nothing here requires knowing Swift.

## 1. What the hardware is

A MacBook's trackpad does not move when you press it. A small voice coil under the glass, the haptic
motor, gives a tiny kick that feels like a click. The motor can be told to make other shapes of kick, and
when it is kicked many times a second the glass plate becomes a loudspeaker: a poor, quiet, strange one,
but a loudspeaker. Everything in this project is a way of deciding what kicks to send, and when.

Mute the Mac's speakers when playing. All the sound you want comes from the trackpad.

## 2. The one call everything comes down to

Apple's private framework (MultitouchSupport) exposes one useful function. You hand it an *actuation* and
a *level* between 0 and 1. An actuation is a small dictionary:

| Field | What it is |
|-------|-----------|
| base waveform | a Gaussian bump, with an amplitude and a duration in milliseconds |
| tones | up to six sine waves, each with an amplitude, a duration and a frequency |

That is the whole vocabulary. There is no way to stream audio, no sample buffer, no filters. You can only
say "a bump like this, with these sines riding on it, this loud". One call takes about 4 ms to execute, and
a new call replaces whatever was playing, so there is no queue.

Two measured facts shape everything above this layer:

- The Gaussian bump on its own makes no audible sound. Sound comes from the sine tones. So a "click" in
  this project is a short burst of a 1 kHz sine, not the bump.
- Calls shorter than about 8 ms cannot keep time, because one in ten takes 9 ms. So every program here
  sends a new actuation every 8 ms, a *frame*, and never faster.

## 3. The plate is not a neutral speaker

A loudspeaker cone is designed to reproduce what it is given. The trackpad glass is a plate with its own
favourite notes, its *modes*, near 330, 390, 1080, 1250, 1540 and 1920 Hz, each ringing for about half a
second once struck. Ask it for a sine and you get the sine plus whichever modes are nearby.

What that means in practice, all from phone recordings:

- From about 185 to 370 Hz (F#3 to F#4) a note comes out as itself. This is the plate's good register.
- Below about 230 Hz, at full drive, the plate's modes drown the note. At 60% drive most of these notes
  come through. Below about 160 Hz nothing helps.
- Above about 500 Hz the plate radiates the second harmonic better than the note, so the note is heard an
  octave up. The ear forgives this: it is the same note name.
- Frequencies near 1 kHz are quantised in roughly 4% steps.
- A few notes land on a mode a fraction of a semitone away and sound out of tune. The ear does not forgive
  that.

A *drive curve* exists in the programs (60% up to 600 Hz, less above) that makes a scale come out at the
right pitch for 21 of 23 notes. It is off by default, because the raw signal is more expressive, and
`--curve` turns it on when a tune has to be in tune.

Why speech works better than melody on this device: nospeaker, the program that makes the trackpad talk,
carries pitch as a *repetition rate* (a short burst retriggered every pitch period), and a resonant plate
cannot change a repetition rate, only colour it. A melody player asks for a sine at the note's frequency,
which is exactly what the plate is bad at.

## 4. Sounds: patches, sines, clicks

Three kinds of sound exist across the programs.

- **Sine.** One tone at a pitch, with an envelope. The simplest thing the motor can do and the one most at
  the mercy of the plate.
- **Click.** An 8 ms burst of 1 kHz. Rhythm, not pitch. The plate does these well.
- **Patch.** A drum sample, resynthesised. `haptic-drums --import some.wav` analyses a WAV and keeps, for
  every 8 ms of it, the six loudest partials. Playing the patch replays those six sines frame by frame.
  Patches live in `~/Library/Application Support/haptic-drums/patches.json` and are what `bd`, `sd` and
  `hh` mean. They are not pitched by note; `speed` plays them slower and lower, like tape.

## 5. The programs, and which one you want

| Program | What it is | Use it when |
|---------|-----------|-------------|
| `haptic-drums` | a six-track step sequencer in the terminal | you want to tap out a beat now |
| `haptic-midi` | plays a Standard MIDI File | you have a score as MIDI |
| `haptic-sweep` | measurement signals: sweeps, scales, level tests | you want to learn what the plate does |
| `haptic-server` | listens for OSC messages and plays them | you compose in Strudel or any other program |
| `analyze-sweep` and `analysis/` | read a phone recording of the trackpad | you want numbers, not impressions |

The first three are self-contained. The server is the one that opens the instrument to everything else,
and is where new work goes.

## 6. The server, and OSC

OSC (Open Sound Control) is a message format, not a program: an *address* such as `/dirt/play`, followed by
some values, in one UDP packet. Anything that can send a UDP packet can play the trackpad. Strudel, Python,
Pure Data, Max and SuperCollider all speak it.

`haptic-server` listens on UDP port 57120, decodes each message, and runs the 8 ms frame loop that calls
the motor. It is the only process that touches the motor, and the only one that keeps time. The address
decides what happens:

| Address | Meaning |
|---------|---------|
| `/dirt/play k v k v …` | an *event*: a sound (`s`), a note, a level, a duration. This is what Strudel sends. |
| `/sweep from to seconds [level]` | a logarithmic sweep, played by the server over time |
| `/tone hz seconds [level]` | a steady sine |
| `/chord hz … seconds level` | up to six sines together |
| `/sample name [level] [speed]` | a patch, by name |
| `/stop` | silence, and a report of how many frames played and how many were late |
| `/level x` | master level, 0 to 1 |

The full key list for `/dirt/play` is at the top of `server.swift` and in the README's OSC section.

**Events versus gestures.** An event is one sound with fixed parameters: a note, a click, a drum hit. A
*gesture* is something whose parameters change over its life: a sweep, a glide, speech. Events are the
client's business, and Strudel has a large vocabulary for shaping and transforming them (ratchets, envelopes,
euclidean rhythms) that costs the server nothing. Gestures are the server's business, because they need
8 ms smoothness over seconds and a browser cannot deliver that. Only add a gesture when a piece needs
something a pattern of events cannot say. Today there is one real gesture, the sweep.

**Up to six tones per frame.** This is the motor's limit, not a design choice. If two events overlap, the
server mixes their tones and keeps the six loudest. If you only ever play one thing at a time, you never
meet it.

## 7. Strudel

Strudel is a live-coding pattern language that runs in a browser tab at https://strudel.cc. You type
patterns, press ctrl+enter (cmd+enter on a Mac), and they loop; edit and press again, and the change lands
on the next cycle. Normally it plays through the browser's speaker. Adding `.osc()` to a pattern sends its
events out as OSC instead.

Browsers cannot send UDP, so one small helper sits between Strudel and the server: the relay,
`npx @strudel/osc`, which accepts Strudel's events over a WebSocket and forwards each one as a UDP packet
to port 57120. Three windows, then:

1. `./haptic-server` in the repo folder.
2. `npx @strudel/osc` (needs Node 18 or newer; nothing is installed globally).
3. A strudel.cc tab, with `strudel/first.js` pasted in. Chrome asks once to allow the page to reach the
   local network; allow it.

A first pattern, which is in `strudel/first.js`:

```js
setcps(0.5)
$: s("bd ~ sd ~ bd bd sd ~").osc()
$: s("hh*8").gain(0.7).osc()
$: note("<g3 b3 d4 e4 d4 b3>*2").s("sine").gain(0.6).osc()
```

What the common controls do on the trackpad:

| In Strudel | On the trackpad |
|------------|-----------------|
| `s("bd")`, `s("sd")`, `s("hh")` | a patch from the kick, snare or hat track; `.n(1)` the next one |
| `s("Kick_05")` | a patch by name |
| `s("sine")` with `note("c4")` | a sine at that pitch |
| `s("click")` | an 8 ms click |
| `.gain(0.5)` | level; 1 is the maximum and the low notes need most of it |
| `.legato(0.5)`, `.duration(0.1)` | how long a sine lasts |
| `.speed(0.5)` | a patch slower and lower |
| `"bd*4"`, `.ply(4)` | ratchets: four events, nothing special on the server |

Pitch names: Strudel sends every note as a MIDI number, so `c4` is 60 and `a4` is 440 Hz. The plate's good
register, F#3 to F#4, is where a melody should sit; writing an octave higher is also fine, since it is heard
an octave up anyway.

To check the server without a browser, `python3 strudel/send.py` sends a bar of drums, a melody, a click
and a sweep, then `/stop`.

## 8. How to find out what the plate did

Your ear is the final judge, but a phone recording and the analysis tools tell you *why*. The recipe used
throughout the measurements:

1. Start the recording on the phone, then run the program with `--clicks` (haptic-midi) or any sweep test.
   Three clicks 250 ms apart are played first; they ring the plate's 1945 Hz mode and are easy to find.
2. Convert the recording: `afconvert -f WAVE -d LEI16@48000 -c 1 clip.m4a clip.wav`.
3. Line it up on the clicks and read it with the tools in `analysis/`: `peaks` for the loudest frequency
   every 50 ms, `tones` for note, harmonic and mode levels in a window, `periodpitch` for pitch by harmonic
   spacing (the measure that agrees with the ear), `ringdown` for the plate's modes and how long they ring,
   `clipcheck.py` to compare a whole melody clip against the player's log.
4. `sox clip.wav -n spectrogram -o spec.png` draws the picture.

The lesson that cost the most to learn: judge pitch by harmonic spacing, not by the loudest peak. The
loudest peak is often a mode, and the ear ignores it.

## 9. Where things are

| Path | Contents |
|------|----------|
| `drums.swift`, `midi.swift`, `sweep.swift`, `server.swift` | the four programs, one file each |
| `build.sh` | builds all of them |
| `strudel/` | the Strudel notes, a first pattern, a test sender |
| `analysis/` | the recording tools |
| `songs/`, `goldberg/` | MIDI files |
| `README.md` | measurements, options, the full OSC list |
| `recordings/` | phone recordings analysed so far (not in git) |
| `~/Library/Application Support/haptic-drums/patches.json` | the imported drum patches |

Related programs by other people: nospeaker (speech on the trackpad, the source of the retrigger idea) and
megabass (the first proof that the motor could make sound at all).
