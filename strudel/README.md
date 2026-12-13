# Strudel on the trackpad

[Strudel](https://strudel.cc) runs in a browser, and a browser cannot send UDP. Strudel's own relay,
the `@strudel/osc` package, takes its WebSocket output on port 8080 and forwards each event to UDP port
57120 as an OSC bundle: a `/dirt/play` message with alternating keys and values and a timetag for when it
should sound. `haptic-server` listens there and plays it. Nothing in Strudel needs changing: the same
`.osc()` that drives SuperDirt drives the trackpad.

You need the Command Line Tools (for `./build.sh`) and Node 18 or newer for the relay. Check with
`node --version`; this Mac has Node 20. The relay is run with `npx`, which fetches it into npm's cache on
first use and asks before doing so. Nothing is installed globally.

## Three windows

1. Mute your Mac. Build and start the server in one terminal. It stays running and prints one line per event.

   ```sh
   cd haptic-drums
   ./build.sh
   ./haptic-server
   ```

   It says `haptic-server listening on UDP 57120` and how many patches it found in patches.json.

2. Start the relay in a second terminal. The first time, npx asks `Ok to proceed? (y)`; answer y.

   ```sh
   npx @strudel/osc
   ```

   It says `[Listening WS] ws://localhost:8080`. Leave it running.

3. Open https://strudel.cc in Chrome or Firefox, replace the editor's contents with
   [first.js](first.js), and press ctrl+enter (cmd+enter on a Mac). Chrome (138 or newer) asks whether
   strudel.cc may look for and connect to devices on your local network: allow it, that is the relay on
   localhost. Strudel then connects to the relay (`[osc] websocket connected` appears in its console at
   the bottom), the relay says `New WebSocket connection`, and the server starts printing lines like

   ```text
      4.419  +0.300  bd:0 "G1_K1_KICK2"  gain 1.00  0.32 s  cycle 2.000
      4.669  +0.548  sine 246.9 Hz  gain 0.60  0.50 s  cycle 2.125
   ```

   The first number is when it plays, in seconds since the server started; the second is how far ahead of
   that it arrived (Strudel sends a few hundred milliseconds early and the server holds each event until
   its time). Press ctrl+. to stop Strudel; the server goes quiet and waits.

To check the server without a browser, run `python3 strudel/send.py` from the repo: it sends a bar of
drums, a melody, a click and a sweep, then `/stop`, which makes the server print how many frames it played
and how many were late.

## What to write

Strudel sends `/dirt/play` with whatever controls the pattern set. The server reads these:

| In Strudel | On the trackpad |
|------------|-----------------|
| `s("bd")`, `s("sd")`, `s("hh")`, `s("oh")`, `s("cp")`, `s("lt")` or `kick snare hat openhat clap tom` | the patches saved on that haptic-drums track, in order; `.n(1)` is the second one |
| `s("Kick_05")`, `s("paper_metal")` | a patch by name; case, spaces and punctuation are ignored |
| `s("sine")` or `s("tone")` with `note(...)` | a plain sine at the note, fading over the event |
| `s("click")` | one 8 ms burst of 1 kHz (or of the note, if one is given) |
| any other `s`, or `note(...)` alone | a sine |
| `note("c4")`, `note(60)`, `note("c")` | pitch: Strudel sends every note as a MIDI number, 69 = A4 = 440 Hz; `c4` is 60, a name without an octave is octave 3 |
| `.gain(0.5)`, `.velocity(0.5)` | level, 0 to 1, multiplied together |
| `.duration(0.1)`, `.sustain(0.1)`, `.legato(0.5)` | how long a sine lasts; by default the event's length. A patch plays its own length unless this is shorter |
| `.speed(0.5)` | a patch slower and lower, like tape |

The plate plays pitch best from about 185 to 370 Hz (F#3 to F#4 in Strudel's naming); below 230 Hz a note
comes out mostly as the plate's own modes, and above 500 Hz it is heard an octave up. The README's "What
the motor measures as" has the detail.

The patches on this Mac, from `~/Library/Application Support/haptic-drums/patches.json`
(`haptic-drums --import some.wav 1` adds more; the server reads the file when it starts):

| Track | `s` | Patches, by `n` |
|-------|-----|-----------------|
| kick | `bd` | G1_K1_KICK2, Kick_05, paper metal, paper metal, paper kick, paper kick |
| snare | `sd` | G2_K3_SN8, then six "paper metal" settings |
| hat | `hh` | G1_K3_HH3, G2_K3_HH2, G3_K2_HH2 |
| open hat | `oh` | Fx_08 (a two-second sample), then four "paper metal" settings |
| clap | `cp` | none saved, so it falls back to a sine |
| tom | `lt` | Bass_C |

## If nothing happens

- Strudel's console says `Could not connect to OSC server. Is it running?`: the relay is not running, or
  the page is not allowed to reach ws://localhost:8080. In Chrome that is the local network permission:
  click the icon left of the address and allow it for strudel.cc, then reload. A browser that denies it
  without asking (an embedded one, say) cannot use the relay at all; the relay itself is fine, which you
  can see by sending to it from Node (`node --experimental-websocket`, a WebSocket to ws://localhost:8080
  with the JSON `{"address":"/dirt/play","args":["s","bd"],"timestamp":<ms since 1970>}`). Safari is
  untested.
- The relay prints `New WebSocket connection` but the server prints nothing: something else is on UDP
  57120, most likely SuperCollider with SuperDirt. Stop it; the relay only sends to 57120.
- `haptic-server` says it couldn't listen on the port: the same thing, from the other side.
- The server prints lines but the trackpad is silent: check that `./haptic-sweep` makes sound at all.
  `.gain(1)` is the maximum and is never exceeded; low notes need most of it (see "What the motor measures
  as" in the README).
- Lines arrive with a negative lead time (the second number below zero): the browser's clock and the
  server's disagree, usually after the Mac slept with the tab open. Reload the Strudel tab.
