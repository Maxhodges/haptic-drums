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
