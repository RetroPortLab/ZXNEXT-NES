#!/usr/bin/env python3
# The simulation's test game (sim.nes): NROM, 16 KB PRG + 8 KB CHR, battery RAM.
#   white text "NESNEXT SIM OK" in the middle of a black screen (CHR = the menu's font)
#   a square wave on pulse 1 (the APU)
#   "SAV" and a count written to the battery RAM ($6000)
#   pad 1 read every frame: A held makes the background blue; its state goes to $6004
# Assembled with py65's assembler (two passes for the labels).
#   make_testrom.py out.nes
import re, sys
from py65.assembler import Assembler
from py65.devices.mpu6502 import MPU

SRC = r'''
        .org $C000
reset:  SEI
        CLD
        LDX #$FF
        TXS
        LDA #$00
        STA $2000
        STA $2001
vw1:    BIT $2002
        BPL vw1
vw2:    BIT $2002
        BPL vw2
        LDA #$3F
        STA $2006
        LDA #$00
        STA $2006
        LDX #$00
pal:    LDA paldata,X
        STA $2007
        INX
        CPX #$20
        BNE pal
        LDA #$20
        STA $2006
        LDA #$00
        STA $2006
        LDY #$04
        LDX #$00
        LDA #$20
clr:    STA $2007
        INX
        BNE clr
        DEY
        BNE clr
        LDA #$21
        STA $2006
        LDA #$C9
        STA $2006
        LDX #$00
txt:    LDA msg,X
        BEQ txtend
        STA $2007
        INX
        JMP txt
txtend: INC $6003
        LDA #$53
        STA $6000
        LDA #$41
        STA $6001
        LDA #$56
        STA $6002
        LDA #$01
        STA $4015
        LDA #$BF
        STA $4000
        LDA #$08
        STA $4001
        LDA #$FD
        STA $4002
        LDA #$00
        STA $4003
        LDA #$00
        STA $2005
        STA $2005
        LDA #$80
        STA $2000
        LDA #$0A
        STA $2001
loop:   JMP loop
nmi:    PHA
        LDA #$01
        STA $4016
        LDA #$00
        STA $4016
        LDA $4016
        AND #$01
        STA $6004
        BEQ noblu
        LDA #$3F
        STA $2006
        LDA #$00
        STA $2006
        LDA #$12
        STA $2007
        JMP scr
noblu:  LDA #$3F
        STA $2006
        LDA #$00
        STA $2006
        LDA #$0F
        STA $2007
scr:    LDA #$00
        STA $2006
        STA $2006
        STA $2005
        STA $2005
        PLA
        RTI
irq:    RTI
'''

msg = b'NESNEXT SIM OK\x00'
paldata = bytes([0x0F, 0x30, 0x21, 0x16] * 8)

def assemble(src, org, symbols):
    a = Assembler(MPU())
    out = bytearray()
    pc = org
    labels = {}
    lines = []
    for raw in src.split('\n'):
        l = raw.split(';')[0].rstrip()
        if not l.strip() or l.strip().startswith('.org'):
            continue
        m = re.match(r'^(\w+):\s*(.*)$', l.strip())
        if m:
            labels[m.group(1)] = None
            lines.append((m.group(1), m.group(2).strip()))
        else:
            lines.append((None, l.strip()))
    return lines

def two_pass(lines, org, extra):
    labels = dict(extra)
    for p in range(2):
        a = Assembler(MPU())
        pc = org
        out = bytearray()
        for lab, ins in lines:
            if lab: labels[lab] = pc
            if not ins: continue
            def sub(mm):
                n = mm.group(0)
                return '$%04X' % labels.get(n, pc) if n in labels or p == 0 else n
            names = set(re.findall(r'\b[a-z_][a-z0-9_]*\b', ins))
            s = ins
            for n in names:
                v = labels.get(n, pc if p == 0 else None)
                if v is None: raise SystemExit('undefined ' + n)
                s = re.sub(r'\b' + n + r'\b', '$%04X' % v, s)
            code = a.assemble(s, pc)
            if code is None: raise SystemExit('cannot assemble: ' + s)
            out += bytes(code)
            pc += len(code)
    return out, labels

lines = assemble(SRC, 0xC000, {})
code, labels = two_pass(lines, 0xC000, {'msg': 0xF000, 'paldata': 0xF020})
prg = bytearray([0xEA] * 0x4000)
prg[0:len(code)] = code
prg[0x3000:0x3000 + len(msg)] = msg
prg[0x3020:0x3020 + len(paldata)] = paldata
for vec, lab in ((0x3FFA, 'nmi'), (0x3FFC, 'reset'), (0x3FFE, 'irq')):
    prg[vec] = labels[lab] & 0xFF; prg[vec + 1] = labels[lab] >> 8

# CHR: tile n = the menu font's character n (fw/font.h: 96 characters from 32, 8 columns, bit 0 the top row)
font = open(__file__.rsplit('/', 2)[0] + '/fw/font.h').read()
vals = [int(x, 16) for x in re.findall(r'0x([0-9A-Fa-f]{2})', font[font.index('{'):])]
chars = [vals[i * 8:(i + 1) * 8] for i in range(96)]
chr_ = bytearray(0x2000)
for c in range(32, 128):
    cols = chars[c - 32]
    for y in range(8):
        row = 0
        for x in range(8):
            if (cols[x] >> y) & 1: row |= 0x80 >> x
        chr_[c * 16 + y] = row          # plane 0: colour 1 (white)

hdr = bytes([0x4E, 0x45, 0x53, 0x1A, 1, 1, 0x12, 0x00]) + bytes(8)   # 16 KB PRG, 8 KB CHR, battery, mapper 1 (MMC1: PRG RAM at $6000)
open(sys.argv[1], 'wb').write(hdr + bytes(prg) + bytes(chr_))
print('%s: %d bytes of code, reset $%04X nmi $%04X' % (sys.argv[1], len(code), labels['reset'], labels['nmi']))
