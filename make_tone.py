"""Build one short two-note cue, independent of the system sound cache."""
import math
import struct
import sys
import wave

rate = 24000
samples = []
frequencies = (600,) if sys.argv[2:] == ['ready'] else (740, 988)
for hz in frequencies:
    for i in range(2400):
        t = i / rate
        envelope = min(1, i / 120, (2400-i) / 480) * math.exp(-13*t)
        samples.append(round(12500*envelope*math.sin(2*math.pi*hz*t)))
    samples.extend([0]*1680)
with wave.open(sys.argv[1], 'wb') as out:
    out.setparams((1, 2, rate, 0, 'NONE', 'not compressed'))
    out.writeframes(struct.pack('<' + str(len(samples)) + 'h', *samples))
