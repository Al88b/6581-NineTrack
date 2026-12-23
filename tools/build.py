#!/usr/bin/env python3
"""Assemble src/mtc.asm over src/ninetrack-original.prg, then write
ninetrack.prg and replace NINETRACK inside ninetrack.d64."""
import pathlib
from asm6502 import assemble

ROOT = pathlib.Path(__file__).resolve().parent.parent
# Every place where the original is overwritten, and what must be there
HOOKS = {0x3336: "20 57 08", 0x3370: "20 E4 FF",
         0x337D: "A9 D4 A2 33", 0x34A6: "20 70 08"}
SPT = [0] + [21] * 17 + [19] * 7 + [18] * 6 + [17] * 5


def off(t, s):
    return (sum(SPT[1:t]) + s) * 256


def link():
    orig = (ROOT / "src/ninetrack-original.prg").read_bytes()
    base = orig[0] | orig[1] << 8
    mem = {base + i: b for i, b in enumerate(orig[2:])}
    end = base + len(orig) - 2
    code, sym = assemble((ROOT / "src/mtc.asm").read_text())
    allowed = set()
    for a, h in HOOKS.items():
        for i, b in enumerate(bytes.fromhex(h)):
            assert mem[a + i] == b, f"unexpected original byte at ${a + i:04X}"
            allowed.add(a + i)
    for a in code:
        assert a in allowed or a >= end, f"stray code at ${a:04X}"
    mem.update(code)
    top = max(mem) + 1
    assert top <= 0x7000, "runs into the tracker's tables"
    return bytes([base & 255, base >> 8]) + bytes(
        mem.get(a, 0) for a in range(base, top)), sym


def replace(d, name, data):
    """Replace the file `name` in the D64 image `d` (a bytearray)."""
    bam = off(18, 0)

    def free(t, s):
        return d[bam + 4 * t + 1 + s // 8] >> (s % 8) & 1

    def mark(t, s, is_free):
        assert free(t, s) != is_free
        d[bam + 4 * t + 1 + s // 8] ^= 1 << (s % 8)
        d[bam + 4 * t] += 1 if is_free else -1

    t, s, entry = 18, 1, None
    while t and entry is None:
        for i in range(0, 256, 32):
            e = off(t, s) + i
            if d[e + 2] and bytes(d[e + 5:e + 21]).rstrip(b"\xa0") == name:
                entry = e
        t, s = d[off(t, s)], d[off(t, s) + 1]
    assert entry is not None, "file not in the directory"

    t, s = d[entry + 3], d[entry + 4]
    while t:
        mark(t, s, True)
        t, s = d[off(t, s)], d[off(t, s) + 1]

    chunks = [data[i:i + 254] for i in range(0, len(data), 254)]
    tracks = [x for k in range(1, 18) for x in (18 - k, 18 + k)]
    place, s = [], 0
    for t in tracks:
        while len(place) < len(chunks):
            hit = next((x for k in range(SPT[t])
                        if free(t, x := (s + k) % SPT[t])), None)
            if hit is None:
                break
            mark(t, hit, False)
            place.append((t, hit))
            s = (hit + 10) % SPT[t]
    assert len(place) == len(chunks), "disk full"
    for i, c in enumerate(chunks):
        link_ = place[i + 1] if i + 1 < len(chunks) else (0, len(c) + 1)
        o = off(*place[i])
        d[o:o + 256] = bytes(link_) + c.ljust(254, b"\0")
    d[entry + 3], d[entry + 4] = place[0]
    d[entry + 30], d[entry + 31] = len(chunks) & 255, len(chunks) >> 8


if __name__ == "__main__":
    prg, sym = link()
    (ROOT / "ninetrack.prg").write_bytes(prg)
    path = ROOT / "ninetrack.d64"
    disk = bytearray(path.read_bytes())
    replace(disk, b"NINETRACK", prg)
    path.write_bytes(disk)
    print(f"ninetrack.prg: {len(prg)} bytes, ends at ${prg[0] + prg[1] * 256 + len(prg) - 3:04X}")
