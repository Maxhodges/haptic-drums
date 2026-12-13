# Pure Data → haptic-server

The Swift engine is the voice; Pure Data is one of the brains that sends it OSC. Nothing here needs
Pd externals: `oscformat` and `netsend` are in vanilla Pd and in plugdata.

## The chain, standalone

1. Install plugdata (a maintained Pure Data with a modern editor): `brew install --cask plugdata`, or the
   download at plugdata.org. Vanilla Pd 0.46 or newer works too.
2. In a terminal, in this folder: `./haptic-server` (add `--external` for a Magic Trackpad, and send
   `/level 0.3` first on that pad, since full drive on it is painful). Mute the Mac.
3. Open `first.pd`. On load it connects to 127.0.0.1 port 57120 and starts a metro: a kick every beat at
   120 bpm. The server prints each hit as it plays. Click `0` to stop the metro, `1` to start it.
4. The two message boxes on the right send one gesture each: a ratchet and a bouncing ball.

When the trackpad thumps in time, the chain works. Everything the server understands is listed in the
README's OSC section and at the top of `server.swift`; the patch uses three of them:

| In the patch | OSC it sends |
|---|---|
| `list kick 1` → `[oscformat hit]` | `/hit kick 1.0` |
| `300 1800 16 1 2 0.9 1` → `[oscformat ratchet]` | `/ratchet 300 1800 16 1 2 0.9 1`: sixteen bursts over 1 s, 300 → 1800 Hz, bunching toward the end, each 0.9 of the last |
| `740 0.2 0.8 20 1` → `[oscformat bounce]` | `/bounce 740 0.2 0.8 20 1`: a ball at 740 Hz, 200 ms then 160, 128 … until under 8 ms |

`[oscformat hit]` turns a list into the OSC message `/hit`, with symbols as strings and numbers as
floats, which is what the server expects. It wants a list: a message box starting with a word, like
`kick 1`, sends a message whose selector is `kick`, and oscformat answers "no method for 'kick'", so the box
says `list kick 1`. A box starting with a number is already a list. `[list prepend send]` → `[list trim]` → `[netsend -u -b]` is
how vanilla Pd sends bytes over UDP. Any sender may be running at once; the server does not care who sent
what.

## Inside Bitwig

plugdata also runs as a plugin (VST3, AU, CLAP). Load it on an instrument track, open the same patch inside
it, and the OSC goes out the same way: the plugin instance has its own `netsend`. Drive the patch from
Bitwig's sequencers and modulators (`[notein]` and `[ctlin]` in the patch see what the track sends), and
turn each note plus its modulation into one OSC message carrying every parameter at full resolution, which
is the point of doing it here rather than with MIDI CCs: `/ratchet` has seven.

## Troubleshooting

- Nothing plays and the server prints nothing: the port. `netsend` must have received
  `connect 127.0.0.1 57120` (the patch sends it on load; click the message box to resend) and the server
  must be on 57120 (its default; `--port` changes it, and Strudel's relay uses the same port).
- The server prints the event but the pad is silent: the Mac's other trackpad is being driven. `--external`
  picks a Magic Trackpad; without it the built-in pad plays.
- Bursts arrive late or bunch: the server prints `late: n` on `/stop`. It runs 8 ms frames on the wall
  clock, so a gesture's bursts can't be closer than 8 ms; `/bounce` stops by itself when its intervals
  fall under that.

## The piece: track 1, Scatter

The piece is the trackpad learning what it can do, one parameter per track. Each track is its own patch,
built on one shared abstraction, and sends `/tone` clicks to the server. Track 1 is `track1-scatter.pd`:
isolated 8 ms clicks at the edge of perception that slowly start to relate to each other.

Run it: start `./haptic-server --external`, open the patch (it connects and sends `/level 1`: the track's amplitudes are
absolute, and an 8 ms click at 0.1 is about where the Magic Trackpad starts to move at 2 kHz), start
recording, click `start`. It runs for `length s` (180) and stops by itself. `stop` halts it early. `start`
reseeds, so the same seed gives the same take; change `seed` for another take and keep the number in the
file name (`track1-seed3.wav`). `click floor` is the quietest click that still reads on your recording:
set it by ear, it is the amplitude the opening sits just above.

What it does, as the position runs 0 → 1 over the length:

| | first third | middle third | last third |
|---|---|---|---|
| gap before a click | `gap min` – `gap max` s (0.2 – 2, live) | same | same |
| short gaps | `short share` (0.8) of the gaps are squeezed under 0.5 s, ramping up over the first 30 s | same | same |
| frequency | 1900 – 2100 Hz | widens to 150 – 4000 Hz (log ramp) | stays wide |
| amplitude | floor only | ceiling rises to 0.8, most draws stay faint | same |
| stickiness | 0 | 0 | rises 0 → 0.7 |
| mutation | 10% | 10% | 10% → 20% |

The landmark, the first echo, is hand placed at `echo at s` (100): the scatter pauses, a strong low click
(250 Hz, the Magic Trackpad's buildup mode) is answered 350 ms later by a close variation, and after 1.5 s
the scatter resumes.

### stickydice

`stickydice.pd` is the shared core: every bang on its left inlet is one event, a list `gap hz amp` on its
left outlet. First it rolls against stickiness: on a hit the event is a mutation of the last one, each value
nudged by up to ±mutation and clamped to its range (right outlet 1); on a miss all three are fresh draws
(right outlet 0). The middle inlet takes the current settings as one list,
`stickiness mutation gapmin gapmax hzmin hzmax ampmin ampmax`, which the track patch recomputes every 50 ms
from its position. The right inlet takes a seed; each of its four `[random]` objects gets its own derived
seed, and seeding also forgets the last event. Average run length is 1 / (1 − stickiness): 0.5 gives runs of
about 2, 0.9 about 10. Keep it under 1, or it is a random walk that nothing interrupts.

Each value is a `dicevalue` with a mode argument: 0 draws linearly (gap), 1 log-uniform (frequency, so
octaves are even), 2 skewed low, the roll cubed (amplitude, so most clicks stay faint however high the
ceiling). Tracks 2 to 5 add duration and glide as more `dicevalue` instances.

The plan called the message `/tone freq amp duration`; the server's order is `/tone hz seconds level`, and
the patch sends `hz 0.008 amp`. The server clamps frequencies to 100 – 4000 Hz, which covers the band. The
patches were written by a generator script rather than drawn, so the comments sit in a grid; move anything.
