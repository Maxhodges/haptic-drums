#!/usr/bin/env python3
"""send.py: plays haptic-server from the terminal, with no Strudel and no packages (standard library only).

    python3 strudel/send.py              a bar of kick, hat and snare, a sine melody, then a sweep
    python3 strudel/send.py --port 57120 --host 127.0.0.1

It sends the same thing Strudel's relay does: /dirt/play messages in bundles with a timetag a little ahead
of now, then a /sweep gesture, then /stop. Watch the server's window: one line per event, and at /stop
the number of frames it played and how long they took.
"""
import argparse
import socket
import struct
import time


def pad(b: bytes) -> bytes:
    return b + b"\0" * (4 - len(b) % 4)


def message(address: str, *args) -> bytes:
    tags, data = ",", b""
    for a in args:
        if isinstance(a, bool):
            tags += "T" if a else "F"
        elif isinstance(a, int):
            tags += "i"
            data += struct.pack(">i", a)
        elif isinstance(a, float):
            tags += "f"
            data += struct.pack(">f", a)
        else:
            tags += "s"
            data += pad(str(a).encode())
    return pad(address.encode()) + pad(tags.encode()) + data


def bundle(when: float, *messages: bytes) -> bytes:
    """An OSC bundle due at `when`, a Unix time in seconds."""
    seconds = int(when) + 2208988800
    fraction = int((when - int(when)) * 2**32)
    out = pad(b"#bundle") + struct.pack(">II", seconds, fraction)
    for m in messages:
        out += struct.pack(">i", len(m)) + m
    return out


def play(**kv) -> bytes:
    """A SuperDirt-style /dirt/play: alternating keys and values, as Strudel sends them."""
    args = []
    for k, v in kv.items():
        args += [k, v]
    return message("/dirt/play", *args)


def main():
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    p.add_argument("--host", default="127.0.0.1")
    p.add_argument("--port", type=int, default=57120)
    p.add_argument("--ahead", type=float, default=0.3, help="how far ahead each timetag is, in seconds (Strudel uses about this)")
    a = p.parse_args()
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)

    def send(packet: bytes):
        sock.sendto(packet, (a.host, a.port))

    cps = 0.5                      # cycles per second: Strudel's default, one bar every 2 s
    step = 0.25 / cps              # a sixteenth of a bar in seconds
    t0 = time.time() + a.ahead

    print("a bar of kick, hat and snare, timetagged %.1f s ahead" % a.ahead)
    bar = [("bd", 0), ("hh", 0), ("sd", 0), ("hh", 0), ("bd", 0), ("hh", 0), ("sd", 0), ("hh", 1)]
    for i, (s, n) in enumerate(bar):
        when = t0 + i * step
        send(bundle(when, play(cps=cps, cycle=i / 8, delta=step, s=s, n=n)))
        print("  /dirt/play s=%s n=%d at +%.2f s" % (s, n, when - t0))
        time.sleep(0.05)           # arrive one by one, the way a scheduler sends them
    time.sleep(len(bar) * step)

    print("a sine melody, G3 to E4 (where the plate plays pitch best)")
    t0 = time.time() + a.ahead
    melody = [55, 59, 62, 64, 62, 59]            # MIDI numbers, as Strudel's midinote
    for i, m in enumerate(melody):
        when = t0 + i * step
        send(bundle(when, play(cps=cps, cycle=i / 4, delta=step, s="sine", note=m, midinote=m, gain=0.8)))
        print("  /dirt/play s=sine midinote=%d at +%.2f s" % (m, when - t0))
        time.sleep(0.05)
    time.sleep(len(melody) * step)

    print("a click, a bare message with no timetag (plays at once)")
    send(play(s="click"))
    time.sleep(0.5)

    print("/sweep 150 → 1500 Hz over 2 s at level 0.7")
    send(message("/sweep", 150.0, 1500.0, 2.0, 0.7))
    time.sleep(2.3)

    print("/stop")
    send(message("/stop"))


if __name__ == "__main__":
    main()
