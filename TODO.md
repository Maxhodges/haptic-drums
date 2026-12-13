# To do

Ideas and experiments not yet done, roughly in the order they came up. Done items move to the README.

- **Record the Gaussian bump on its own, with a contact mic.** Every program sets the base waveform's
  amplitude to 0 because a phone recording of the bump alone showed nothing. A phone cannot hear below
  about 100 Hz. A contact mic on the glass, or a close-miked measurement mic, would show whether the bump
  carries a low thud usable as sub bass or a felt kick. Try the bump at full amplitude, several durations
  (2, 4, 8, 16 ms), and a train of bumps at 40 to 80 per second. `haptic-sweep` needs a `--bump` mode for
  this; `--impulse` currently plays 1 kHz bursts.
- **A glide gesture** in `haptic-server`: `/glide from_hz to_hz seconds [level]`, a sweep short enough to be
  a note bend. Add it when a piece needs it, not before.
- **Pulse mode for low notes** in `haptic-midi`: carry pitch as a retrigger rate the way nospeaker does
  (one short fixed-formant burst every 1/f0), for notes up to about 250 Hz. Untested; the idea is in the
  manual's section 3.
- **Strudel in a real browser**: the bridge was verified with a Node client through the real relay, but
  strudel.cc itself has not yet been opened against it. Chrome will ask once for local-network access.
- Comments in `drums.swift` near the sample import still say "one per 4 ms"; frames are 8 ms.
- **A `voice` class for `haptic-gen`**: nospeaker-style formant bursts retriggered at the pitch period, as the
  manual's section 3 describes, alongside click, tone, sweep, ratchet and texture.
