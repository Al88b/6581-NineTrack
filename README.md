# 6581-NineTrack

## MIDI Time Code (TeensyROM)

NineTrack can follow MIDI Time Code (MTC) or send it, using the MIDI interface
a [TeensyROM](https://github.com/SensoriumEmbedded/TeensyROM) cartridge emulates.

1. In the TeensyROM menu press F8, then 2, and set **Special IO** to any `MIDI:`
   entry (Sequential, Datel/Siel, Passport/Sentech or Namesoft). NineTrack finds
   out which one it is.
2. Start NineTrack: `ninetrack.prg`, or the first file in `ninetrack.d64`.
3. Press **SHIFT+M** to step through OFF, SYNC and SEND. The top line shows the
   mode and the time as minutes:seconds:frames.

**SYNC** follows time code at 24, 25, 29.97 drop-frame or 30 fps. The song starts,
jumps and stops with it. Order position 0 is at the start of every hour, so both
00:00:00:00 and 01:00:00:00 work as the song's start. F5 or F3 lets go of running
time code; F1, or stopping and restarting the time code, picks it up again.

**SEND** outputs 30 fps non-drop time code while a song plays (F1). It starts at the
time of the chosen order position and keeps counting up when the song repeats.
Patterns (F3) do not send.

Good to know:

- Input can come from either TeensyROM USB port. Its firmware sends MIDI output
  only to the USB **host** port (type A), so time code from NineTrack reaches a USB
  MIDI interface or instrument plugged in there, not a computer on the micro-B port.
- Quarter-frame messages must not be switched off under MIDI Message Filters
  (F8, then 5). They are on by default.
- The position is worked out from the song's SPEED setting, so changing SPEED while
  playing moves the song in SYNC, and makes the time sent no longer match the
  order position in SEND.
- This is MTC, not MIDI clock. Full-frame messages are ignored on input, and the
  TeensyROM cannot output them.
- Saved songs are unchanged and play without MTC.

### Building

`src/mtc.asm` is assembled over `src/ninetrack-original.prg` (NineTrack as it was
before MTC). Only Python 3.8 or later is needed:

    python3 tools/build.py
