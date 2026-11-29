"""Copista's warning for skipped pages (Copista/Sounds/Skipped.wav): two short knocks in a row. The same dry
wood as the shutter (shutter.py), a fifth lower and a little rounder, struck twice 120 ms apart, the second softer:
heard at once as «not the shutter», and still unobtrusive.
Run: python3 skipped.py Copista/Sounds/Skipped.wav (needs numpy)."""
import sys, wave, numpy as np
sr = 48000
def tone(f, dur, a, d, partials=((1, 1.0),)):
    n = int(sr * dur); t = np.arange(n) / sr; e = np.minimum(t / a, 1.0) * np.exp(-np.maximum(t - a, 0) / d)
    return sum(g * np.sin(2 * np.pi * f * k * t) for k, g in partials) * e
wood = ((1, 1.0), (2.76, 0.3), (5.4, 0.08))
knock = tone(547, 0.07, 0.001, 0.012, wood) + 0.3 * tone(273, 0.07, 0.0015, 0.016)
knock = knock / np.max(np.abs(knock))
gap = int(0.12 * sr)
x = np.zeros(gap + len(knock) + int(0.1 * sr))
x[:len(knock)] += knock
x[gap:gap + len(knock)] += 0.8 * knock
x = x / np.max(np.abs(x)) * 0.35
w = wave.open(sys.argv[1], "wb"); w.setnchannels(1); w.setsampwidth(2); w.setframerate(sr)
w.writeframes((x * 32767).astype(np.int16).tobytes()); w.close()
