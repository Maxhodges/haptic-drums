# trackpad-drums

**A drum machine that plays through your MacBook's trackpad.**

There is no speaker in a MacBook trackpad, only a small haptic motor that taps the glass to fake a click.
Driven fast enough, that motor makes sound. trackpad-drums turns it into a six-track, sixteen-step drum
machine you program live in the terminal: kick, snare, closed hat, open hat, clap and tom, each with a
choice of sounds and its own gain.

Mute your Mac. Every sound comes from the trackpad.

```text
  TRACKPAD DRUMS   124 bpm   ▶ playing   house

                 1  2  3  4   5  6  7  8   9 10 11 12  13 14 15 16    sound    gain
  1 kick       [◆] ·  ·  ·   ◆  ·  ·  ·   ◆  ·  ·  ·   ◆  ·  ·  ·     punch    ▮▮▮▮▮▮▮▮▮▮▯▯▯▯▯ 100%
  2 snare       ·  ·  ·  ·   ·  ·  ·  ·   ·  ·  ·  ·   ·  ·  ·  ·     crack    ▮▮▮▮▮▮▮▮▮▮▯▯▯▯▯ 100%
  3 hat         ●  ·  ·  ·   ●  ·  ·  ·   ●  ·  ·  ·   ●  ·  ·  ·     tick     ▮▮▮▮▮▮▮▮▮▮▯▯▯▯▯ 100%
  4 open hat    ·  ·  ●  ·   ·  ·  ●  ·   ·  ·  ●  ·   ·  ·  ●  ·     ride     ▮▮▮▮▮▮▮▮▮▮▯▯▯▯▯ 100%
  5 clap        ·  ·  ·  ·   ◆  ·  ·  ·   ·  ·  ·  ·   ◆  ·  ·  ·     hands    ▮▮▮▮▮▮▮▮▮▮▯▯▯▯▯ 100%
  6 tom         ·  ·  ·  ·   ·  ·  ·  ·   ·  ·  ·  ·   ·  ·  ●  ·     low      ▮▮▮▮▮▮▮▮▮▮▯▯▯▯▯ 100%
```

## Run it

Needs a Mac with a Force Touch trackpad (MacBooks from 2015 on, or a Magic Trackpad 2 or newer),
macOS 12 or later, and the Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/Maxhodges/trackpad-drums
cd trackpad-drums
./build.sh
./trackpad-drums
```

It starts playing the first preset straight away. Press **q** to stop.

```text
./trackpad-drums --preset 3 --bpm 150     start on another preset, at another tempo
./trackpad-drums --stopped                load but don't play until you press p
./trackpad-drums --external               play through a Magic Trackpad instead of the built-in one
./trackpad-drums --help
```

## Play it

The grid is sixteen sixteenth notes across, one bar. Each step is off `·`, a hit `●` or an accent `◆`.
The column being played is highlighted; the cursor is the cell in brackets.

| Keys | What they do |
|------|--------------|
| arrows or **h j k l** | move the cursor |
| **space** | toggle the step: off → hit → accent |
| **p** or return | play / stop |
| **-** **+** | tempo down / up by 5 (80–150 bpm) |
| **<** **>** | tempo down / up by 1 |
| **[** **]** | previous / next sound for this track |
| **,** **.** | gain down / up for this track, 0–150 % |
| **m** | mute this track |
| **c** | clear this track |
| **C** | clear everything |
| **r** | a random pattern |
| **1** – **4** | presets: house, hip hop, drum & bass, techno |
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
plus how long the hit rings. Adding a fourth sound to a voice is one more entry in its table.

## How it works

The trackpad's motor is driven directly through MultitouchSupport, a private macOS framework, the way
[nospeaker](https://github.com/os6/nospeaker) does it; the motor driver here is taken from that project.
Every 4 ms (or sooner, to land the next step exactly on the grid) the sequencer mixes the tones of every
drum still ringing into one actuation, up to six tones at a time, and sends it to the motor. Tempo changes
take effect on the next step, so turning the knob while it plays never skips.

The motor is never driven past its normal maximum: tone strengths are normalised and the overall level is
clamped. MultitouchSupport is undocumented and may change with any macOS update.

## Credits

Built on [nospeaker](https://github.com/os6/nospeaker) by Cody Collier (MIT), which found that the trackpad
could talk in the first place. The motor driver and the retriggered-tone technique come from there.

MIT License.
