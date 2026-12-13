// first.js · a starter pattern for haptic-server. See README.md in this folder for the three steps.
//
// Paste this into https://strudel.cc with ./haptic-server and `npx @strudel/osc` running, then press
// ctrl+enter (cmd+enter on a Mac). Every pattern ends in .osc(), which sends it to the relay instead of
// the browser's speaker. Edit and press ctrl+enter again; the change lands on the next cycle.

setcps(0.5)   // cycles per second: one bar every two seconds

// Drums. bd, sd and hh are the patches saved on haptic-drums' kick, snare and hat tracks
// (G1_K1_KICK2, G2_K3_SN8 and G1_K3_HH3 on this Mac); .n("1") picks the next patch on the track.
$: s("bd ~ sd ~ bd bd sd ~").osc()
$: s("hh*8").n("0 0 1 0").gain(0.7).osc()

// A sine melody, in the register where the plate plays pitch best (about 185 to 370 Hz, F#3 to F#4).
$: note("<g3 b3 d4 e4 d4 b3>*2").s("sine").gain(0.6).osc()

// Try: s("Kick_05") or s("paper_metal") for a patch by name, .speed(0.5) to play one slower and lower
// (patches are not pitched by note; speed is their pitch), or s("click*8") for a bare click train.
