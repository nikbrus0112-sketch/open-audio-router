"""Writes mac/Fixtures/tone-440.wav: 10 s of a 440 Hz sine at amplitude 0.1
(RMS 0.071, about -23 dBFS: quiet, but well above the 0.05 the routing test needs)."""
import math, struct, wave, pathlib
out = pathlib.Path(__file__).resolve().parent.parent / "Fixtures" / "tone-440.wav"
rate, secs, amp = 48000, 10, 0.1
with wave.open(str(out), "wb") as w:
    w.setnchannels(2); w.setsampwidth(2); w.setframerate(rate)
    frames = bytearray()
    for i in range(rate * secs):
        v = int(amp * 32767 * math.sin(2 * math.pi * 440 * i / rate))
        frames += struct.pack("<hh", v, v)
    w.writeframes(bytes(frames))
print(out)
