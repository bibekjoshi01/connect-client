#!/usr/bin/env python3
"""Rebuild Connect's original, offline call cues using only the Python stdlib.

These are synthesized waveforms, not third-party recordings. Ringback and busy
use familiar North American telephone frequencies/cadences; the ringtone and
short status cues use an original C/E/G motif. Keep incoming_v1's name stable:
Android notification channels retain their sound URI across app upgrades.
"""

from array import array
from math import cos, exp, pi, sin
from pathlib import Path
import sys
import wave

RATE = 24000
DESTINATION = Path(__file__).resolve().parents[1] / "app/android/app/src/main/res/raw"


def clip(name, duration, notes):
    samples = [0.0] * round(duration * RATE)
    for start, length, frequencies, gain, bell in notes:
        count = round(length * RATE)
        for i in range(count):
            t = i / RATE
            # Raised-cosine edges avoid clicks; bell notes decay gently.
            edge = min(1.0, t / .008, (length - t) / .018)
            envelope = (.5 - .5 * cos(pi * max(0.0, edge)))
            if bell:
                envelope *= exp(-3.0 * t / length)
            value = sum(sin(2 * pi * f * t) for f in frequencies) / len(frequencies)
            if bell:
                value = .88 * value + .12 * sin(2 * pi * frequencies[0] * 2 * t)
            index = round(start * RATE) + i
            if index < len(samples):
                samples[index] += value * gain * envelope
    assert max(abs(value) for value in samples) <= .9, name
    pcm = array('h', (round(max(-1, min(1, value)) * 32767) for value in samples))
    if sys.byteorder != 'little':
        pcm.byteswap()
    DESTINATION.mkdir(parents=True, exist_ok=True)
    with wave.open(str(DESTINATION / f"connect_{name}.wav"), 'wb') as output:
        output.setparams((1, 2, RATE, 0, 'NONE', 'not compressed'))
        output.writeframes(pcm.tobytes())


def note(start, length, frequency, gain=.5):
    return (start, length, (frequency,), gain, True)


def main():
    c, e, g = 523.251, 659.255, 783.991
    clip('incoming_v1', 4.8, [
        note(start + offset, length, pitch, .65)
        for start in (0.05, 2.35)
        for offset, length, pitch in ((0, .32, c), (.24, .32, e), (.48, .55, g), (.95, .38, e))
    ])
    clip('calling', 2.8, [note(.05, .16, c / 2, .45), note(.27, .18, g / 2, .41)])
    clip('ringback', 6, [(0, 2, (440, 480), .9, False)])
    clip('connected', .3, [note(0, .14, c), note(.10, .18, g)])
    clip('ended', .38, [note(0, .16, e, .6), note(.15, .20, c, .6)])
    clip('cancelled', .28, [note(0, .12, e, .48), note(.10, .16, c / 2, .48)])
    clip('no_answer', .95, [note(0, .20, g, .6), note(.28, .20, e, .6), note(.56, .30, c, .6)])
    clip('busy', 3, [(start, .5, (480, 620), .45, False) for start in (0, 1, 2)])
    clip('unavailable', 1.05, [note(0, .18, e / 2), note(.25, .18, c / 2), note(.50, .30, c / 2)])
    clip('reconnecting', 2.4, [note(.03, .10, c / 2, .25)])


if __name__ == '__main__':
    main()
