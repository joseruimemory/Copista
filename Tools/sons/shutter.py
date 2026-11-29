"""Copista's shutter sound (Copista/Sounds/Shutter.wav): a very dry wooden tock, 50 ms, made from sine partials.
Chosen as the driest of five candidates: firmer than the system's «Tink», yet elegant and unobtrusive, like a car's
indicator.
Run: python3 shutter.py Copista/Sounds/Shutter.wav (needs numpy)."""
import sys, wave, numpy as np
sr = 48000
def tone(f, dur, a, d, partials=((1, 1.0),)):
    n = int(sr * dur); t = np.arange(n) / sr; e = np.minimum(t / a, 1.0) * np.exp(-np.maximum(t - a, 0) / d)
    return sum(g * np.sin(2 * np.pi * f * k * t) for k, g in partials) * e
wood = ((1, 1.0), (2.76, 0.35), (5.4, 0.12))
x = tone(820, 0.05, 0.001, 0.008, wood) + 0.3 * tone(410, 0.05, 0.0015, 0.012)
x = x / np.max(np.abs(x)) * 0.35; x = np.concatenate([x, np.zeros(int(0.1 * sr))])
w = wave.open(sys.argv[1], "wb"); w.setnchannels(1); w.setsampwidth(2); w.setframerate(sr)
w.writeframes((x * 32767).astype(np.int16).tobytes()); w.close()
