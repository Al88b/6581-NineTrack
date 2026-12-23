"""Tiny two-pass 6502 assembler: just enough to build src/mtc.asm.

Syntax: 'label:', 'NAME = expr', '* = expr', .byte .word .scr (screen codes),
#<x #>x, hex $xx, ';' comments. Expressions are + - * / & | on symbols/numbers.
"""
import re

_OPS = {}


def _add(m, **k):
    for mode, op in k.items():
        _OPS[(m, mode)] = op


for _m, _b in (("ORA", 0), ("AND", 0x20), ("EOR", 0x40), ("ADC", 0x60),
               ("STA", 0x80), ("LDA", 0xA0), ("CMP", 0xC0), ("SBC", 0xE0)):
    _add(_m, zp=_b + 5, abs=_b + 13, izy=_b + 0x11, zpx=_b + 0x15,
         aby=_b + 0x19, abx=_b + 0x1D)
    if _m != "STA":
        _add(_m, imm=_b + 9)
for _m, _b in (("ASL", 0), ("ROL", 0x20), ("LSR", 0x40), ("ROR", 0x60)):
    _add(_m, zp=_b + 6, imp=_b + 10, abs=_b + 14, zpx=_b + 0x16, abx=_b + 0x1E)
for _m, _b in (("DEC", 0xC0), ("INC", 0xE0)):
    _add(_m, zp=_b + 6, abs=_b + 14, zpx=_b + 0x16, abx=_b + 0x1E)
_add("STX", zp=0x86, abs=0x8E); _add("STY", zp=0x84, abs=0x8C)
_add("LDX", imm=0xA2, zp=0xA6, abs=0xAE, aby=0xBE)
_add("LDY", imm=0xA0, zp=0xA4, abs=0xAC, abx=0xBC)
_add("CPX", imm=0xE0, zp=0xE4, abs=0xEC)
_add("CPY", imm=0xC0, zp=0xC4, abs=0xCC)
_add("BIT", zp=0x24, abs=0x2C)
_add("JMP", abs=0x4C, ind=0x6C); _add("JSR", abs=0x20)
for _i, _m in enumerate("BPL BMI BVC BVS BCC BCS BNE BEQ".split()):
    _add(_m, rel=0x10 + 0x20 * _i)
for _m, _o in dict(RTI=0x40, RTS=0x60, PHP=8, PLP=0x28, PHA=0x48, PLA=0x68,
                   DEY=0x88, TAY=0xA8, INY=0xC8, INX=0xE8, CLC=0x18, SEC=0x38,
                   CLI=0x58, SEI=0x78, TYA=0x98, CLD=0xD8, TXA=0x8A, TXS=0x9A,
                   TAX=0xAA, TSX=0xBA, DEX=0xCA, NOP=0xEA).items():
    _add(_m, imp=_o)


class AsmError(Exception):
    pass


def _eval(expr, sym, final):
    """Value of an expression, or None if it uses a not-yet-defined symbol."""
    e = expr.strip()
    if e[:1] in "<>":
        v = _eval(e[1:], sym, final)
        return None if v is None else (v & 255 if e[0] == "<" else v >> 8 & 255)
    if not re.fullmatch(r"[\w$+\-*/&|() ]+", e):
        raise AsmError(f"bad expression {expr!r}")
    missing = []

    def name(m):
        t = m.group(0)
        if t[0] == "$":
            return str(int(t[1:], 16))
        if t[0].isdigit():
            return t
        if t not in sym:
            missing.append(t)
            return "0"
        return str(sym[t])

    s = re.sub(r"\$[0-9A-Fa-f]+|\w+", name, e)
    if missing:
        if final:
            raise AsmError(f"undefined {missing}")
        return None
    return eval(s.replace("/", "//"), {"__builtins__": {}})


def _operand(m, arg):
    if not arg:
        return "imp", None
    if (m, "rel") in _OPS:
        return "rel", arg
    if arg[0] == "#":
        return "imm", arg[1:]
    x = re.fullmatch(r"\((.+)\),y", arg, re.I)
    if x:
        return "izy", x[1]
    x = re.fullmatch(r"\((.+)\)", arg)
    if x and m == "JMP":
        return "ind", x[1]
    x = re.fullmatch(r"(.+),([xy])", arg, re.I)
    if x:
        return "ab" + x[2].lower(), x[1]
    return "abs", arg


def assemble(text):
    """Return ({address: byte}, symbols)."""
    sym = {}
    for final in (False, True):
        out, pc = {}, 0

        def put(*bs):
            nonlocal pc
            for b in bs:
                if final and pc in out:
                    raise AsmError(f"overlap at ${pc:04X}")
                out[pc] = b & 255
                pc += 1

        for no, raw in enumerate(text.splitlines(), 1):
            line = re.sub(r";(?=(?:[^\"]*\"[^\"]*\")*[^\"]*$).*", "", raw).strip()
            try:
                x = re.match(r"(\w+):\s*(.*)", line)
                if x:
                    if not final and x[1] in sym:
                        raise AsmError(f"duplicate label {x[1]}")
                    if final and sym[x[1]] != pc:
                        raise AsmError(f"phase error at {x[1]}")
                    sym[x[1]] = pc
                    line = x[2]
                if not line:
                    continue
                x = re.fullmatch(r"(\*|\w+)\s*=\s*(.+)", line)
                if x:
                    v = _eval(x[2], sym, True)
                    if x[1] == "*":
                        pc = v
                    else:
                        sym[x[1]] = v
                    continue
                parts = line.split(None, 1)
                op, arg = parts[0].upper(), (parts[1] if len(parts) > 1 else "")
                if op in (".BYTE", ".WORD"):
                    for a in arg.split(","):
                        v = _eval(a, sym, final) or 0
                        put(v) if op == ".BYTE" else put(v, v >> 8)
                    continue
                if op == ".SCR":
                    put(*[ord(c) & 0x3F for c in arg.strip()[1:-1]])
                    continue
                if op == ".TEXT":
                    put(*[ord(c) for c in arg.strip()[1:-1]], 0)
                    continue
                mode, ex = _operand(op, arg.strip())
                v = None if ex is None else _eval(ex, sym, final)
                if mode in ("abs", "abx", "aby") and v is not None and v < 256:
                    z = {"abs": "zp", "abx": "zpx", "aby": "zpy"}[mode]
                    if (op, z) in _OPS:
                        mode = z
                if (op, mode) not in _OPS:
                    raise AsmError(f"no {op} {mode}")
                code = _OPS[(op, mode)]
                if mode == "imp":
                    put(code)
                elif mode == "rel":
                    d = (v or 0) - pc - 2
                    if final and not -128 <= d <= 127:
                        raise AsmError(f"branch out of range ({d})")
                    put(code, d)
                elif mode in ("abs", "abx", "aby", "ind"):
                    put(code, v or 0, (v or 0) >> 8)
                else:
                    if final and not 0 <= v <= 255:
                        raise AsmError(f"operand {v} does not fit a byte")
                    put(code, v or 0)
            except AsmError as err:
                raise AsmError(f"line {no}: {err}: {raw}") from None
    return out, sym
