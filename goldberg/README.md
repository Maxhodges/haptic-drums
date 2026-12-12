# Goldberg Variations, BWV 988

`goldberg.mid` is the complete work for `haptic-midi`: Aria, thirty variations, Aria da capo, two seconds
apart, with a marker naming each movement. Rebuild it with `python3 -I goldberg/stitch.py`.

    ./haptic-midi goldberg/goldberg.mid
    ./haptic-midi goldberg/goldberg.mid --from 1320      # start at the Fughetta

The movements in `mutopia/` are from the [Mutopia Project](https://www.mutopiaproject.org/), engraved in
LilyPond by JD Erickson, licensed Creative Commons Attribution-ShareAlike 3.0. The stitched file carries
the same licence.
