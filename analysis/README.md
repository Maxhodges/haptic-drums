# Analysis tools

Small Swift programs (Accelerate FFT, AVFoundation decoding) used to read phone recordings of the motor.
Build each with `swiftc -O name.swift -o name`.

- `peaks.swift`: the loudest frequency in every 50 ms of a recording, as CSV (t, peak_hz, peak_db, total_db).
  Good for finding sync clicks and seeing what a held tone actually came out as.
- `tones.swift`: reads lines of `hz t0 t1` from stdin and, for each window, reports the level at hz, at 2hz and
  3hz, the total, and the loudest thing elsewhere in the spectrum. Used with the note log that
  `haptic-midi --clicks` writes (clip-notes.csv) to check a clip note by note.
- `ringdown.swift`: finds short bursts and averages the spectrum of the decay after them: the plate's modes
  and how long each rings (T60). Burst times can be given on the command line.

The sync clicks (three 12 ms bursts of 1 kHz, 250 ms apart) come out of the plate as a ~1945 Hz ring, so look
for three evenly spaced spikes there, not at 1 kHz.
