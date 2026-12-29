#!/usr/bin/env python3
"""Creates the interface sounds of Brisa from scratch, using only the Python standard library.

Every sound belongs to one of two families, like the logo: air (filtered noise that moves) and light bells tuned to
the same scale, D major pentatonic, so that any two of them agree when they overlap.

    python3 Tools/make_sounds.py Brisa/Resources/Sounds
"""
import math
import random
import struct
import sys
import wave
from pathlib import Path

RATE = 44_100
A4, FS4, D5, E5, FS5, A5, D6 = 440.0, 369.99, 587.33, 659.26, 739.99, 880.0, 1174.66


def silence(seconds):
    return [0.0] * int(seconds * RATE)


def bell(note, seconds, decay=6.0, glow=0.35):
    """A soft mallet: one clear tone, a quiet octave and a short breath of attack."""
    out = []
    for i in range(int(seconds * RATE)):
        t = i / RATE
        attack = min(1.0, t / 0.006)
        value = math.sin(2 * math.pi * note * t) * math.exp(-decay * t)
        value += glow * math.sin(2 * math.pi * note * 2 * t) * math.exp(-decay * 2.2 * t)
        value += 0.12 * math.sin(2 * math.pi * note * 3.01 * t) * math.exp(-decay * 4 * t)
        out.append(attack * value)
    return out


def air(seconds, start, end, peak=0.5, width=0.5, seed=7):
    """Wind: noise through a band that glides from one pitch to another, swelling and fading.

    Three filters in a row remove the hiss and leave only the breath.
    """
    noise = random.Random(seed)
    stages = [[0.0, 0.0] for _ in range(3)]
    out = []
    count = int(seconds * RATE)
    for i in range(count):
        part = i / count
        center = start * (end / start) ** part
        f = 2 * math.sin(math.pi * center / RATE)
        value = noise.uniform(-1, 1)
        for stage in stages:
            high = value - stage[0] - width * stage[1]
            stage[1] += f * high
            stage[0] += f * stage[1]
            value = stage[1] * width
        rise = part / peak if part < peak else (1 - part) / (1 - peak)
        out.append(value * math.sin(rise * math.pi / 2) ** 2)
    return out


def thud(note, seconds):
    """Something light that lands: a low tone that falls a little."""
    out, phase = [], 0.0
    for i in range(int(seconds * RATE)):
        t = i / RATE
        phase += 2 * math.pi * note * (1 + 0.5 * math.exp(-40 * t)) / RATE
        out.append(min(1.0, t / 0.004) * math.sin(phase) * math.exp(-16 * t))
    return out


def level(samples, peak):
    top = max(abs(x) for x in samples) or 1
    return [x * peak / top for x in samples]


def mix(*layers):
    """Each layer is (start in seconds, samples)."""
    size = max(int(at * RATE) + len(samples) for at, samples in layers)
    out = [0.0] * size
    for at, samples in layers:
        first = int(at * RATE)
        for i, x in enumerate(samples):
            out[first + i] += x
    return out


def save(folder, name, samples, decibels):
    peak = 10 ** (decibels / 20)
    samples = level(samples, peak)
    fade = min(len(samples) // 4, int(0.012 * RATE))
    for i in range(fade):
        samples[-1 - i] *= i / fade
    with wave.open(str(folder / f"{name}.wav"), "wb") as file:
        file.setnchannels(1)
        file.setsampwidth(2)
        file.setframerate(RATE)
        file.writeframes(b"".join(struct.pack("<h", int(x * 32767)) for x in samples))


def main():
    folder = Path(sys.argv[1] if len(sys.argv) > 1 else "Brisa/Resources/Sounds")
    folder.mkdir(parents=True, exist_ok=True)
    save(folder, "mark", bell(A5, 0.13, decay=34, glow=0.2), -17)
    save(folder, "unmark", bell(E5, 0.13, decay=34, glow=0.15), -19)
    save(folder, "glide", air(0.24, 700, 1500, peak=0.4), -28)
    save(
        folder, "scan-start",
        mix((0, level(air(0.95, 320, 1900, peak=0.62), 1)), (0.28, level(bell(D5, 0.65, decay=7), 0.28))), -17)
    save(
        folder, "scan-done",
        mix((0, level(bell(A5, 0.7), 0.8)), (0.12, level(bell(D6, 0.85, decay=5), 1))), -15)
    save(
        folder, "clean-start",
        mix((0, level(air(0.8, 1900, 260, peak=0.3, seed=11), 1)), (0.62, level(thud(147, 0.3), 0.9))), -15)
    save(
        folder, "clean-done",
        mix(
            (0, level(bell(D5, 1.2, decay=4), 0.8)), (0.09, level(bell(A5, 1.2, decay=4), 0.8)),
            (0.19, level(bell(D6, 1.3, decay=3.6), 1)), (0.05, level(air(0.9, 900, 2600, seed=3), 0.16))), -14)
    save(
        folder, "restore",
        mix(
            (0, level(air(0.45, 300, 1700, peak=0.7, seed=5), 0.9)), (0.26, level(bell(FS5, 0.6, decay=8), 0.8)),
            (0.36, level(bell(A5, 0.7, decay=7), 0.9))), -16)
    save(
        folder, "stop",
        mix((0, level(bell(A5, 0.35, decay=13, glow=0.15), 0.8)), (0.1, level(bell(E5, 0.45, decay=11, glow=0.15), 1))),
        -18)
    save(
        folder, "notice",
        mix((0, level(bell(A4, 0.4, decay=11, glow=0.2), 0.9)), (0.15, level(bell(FS4, 0.55, decay=9, glow=0.2), 1))),
        -14)


if __name__ == "__main__":
    main()
