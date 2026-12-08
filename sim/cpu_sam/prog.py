#!/usr/bin/env python3
"""Test program for sim/cpu_sam: a ROM image for $8000-$FEFF plus the
vectors, as $readmemh lines (32768 bytes, index = address - $8000; the
vectors $FFE0-$FFFF read the Color BASIC ROM at $BFE0-$BFFF).

The program is our own, hand-assembled here (no assembler is installed).
Its correctness doesn't rest on that: the test runs it on both the
machine and the original 6809 with a plain memory model, and compares the
bus streams. It exercises:
  - RAM fill and checksum, stack, subroutines, MUL
  - every SAM rate: address-dependent, full fast, back, and Sequence #1 to
    slow
  - P1 (with M1 set), map type 1 on every other pass (the program is
    copied into RAM once after reset by the copier in low RAM, which flips
    TY for each byte), upper RAM
  - ROM, PIA and $FF60-$FFDF reads, device writes read back (the test's
    mock device counts reads, so a lost or extra strobe shows)
  - IRQ (acknowledged by reading $FF02), FIRQ ($FF03), NMI, SWI
Usage: prog.py OUT.hex
"""
import random, sys

class Asm:
    def __init__(self):
        self.mem = {}
        self.pc = 0
        self.off = 0          # load address - run address (for phase)
        self.labels = {}
        self.fix = []         # (load addr, kind, label, run addr of next insn)

    def org(self, a): self.pc = a; self.off = 0
    def phase(self, run): self.off = self.pc - run; self.pc = run
    def dephase(self): self.pc += self.off; self.off = 0
    def label(self, name): self.labels[name] = self.pc
    def b(self, *bs):
        for x in bs:
            self.mem[self.pc + self.off] = x & 0xFF
            self.pc += 1
    def w(self, v):
        if isinstance(v, str):
            self.fix.append((self.pc + self.off, 'w', v, None)); self.b(0, 0)
        else:
            self.b(v >> 8, v)
    def rel8(self, op, lab):
        self.b(op); self.fix.append((self.pc + self.off, 'r8', lab, self.pc + 1)); self.b(0)
    def lbra(self, lab):
        self.b(0x16); self.fix.append((self.pc + self.off, 'r16', lab, self.pc + 2)); self.b(0, 0)
    def resolve(self):
        for at, kind, lab, nxt in self.fix:
            t = self.labels[lab]
            if kind == 'w':
                self.mem[at], self.mem[at + 1] = t >> 8, t & 0xFF
            elif kind == 'r8':
                d = t - nxt
                assert -128 <= d <= 127, (lab, d)
                self.mem[at] = d & 0xFF
            else:
                d = (t - nxt) & 0xFFFF
                self.mem[at], self.mem[at + 1] = d >> 8, d & 0xFF

a = Asm()
# ---- opcodes (6809) ----
LDS_I = lambda v: (a.b(0x10, 0xCE), a.w(v))
LDX_I = lambda v: (a.b(0x8E), a.w(v))
LDY_I = lambda v: (a.b(0x10, 0x8E), a.w(v))
LDU_I = lambda v: (a.b(0xCE), a.w(v))
LDA_I = lambda v: a.b(0x86, v)
LDB_I = lambda v: a.b(0xC6, v)
ADDA_I = lambda v: a.b(0x8B, v)
ANDB_I = lambda v: a.b(0xC4, v)
CMPX_I = lambda v: (a.b(0x8C), a.w(v))
LDA_E = lambda v: (a.b(0xB6), a.w(v))
LDB_E = lambda v: (a.b(0xF6), a.w(v))
STA_E = lambda v: (a.b(0xB7), a.w(v))
STB_E = lambda v: (a.b(0xF7), a.w(v))
STU_E = lambda v: (a.b(0xFF), a.w(v))
ADDA_E = lambda v: (a.b(0xBB), a.w(v))
CLR_E = lambda v: (a.b(0x7F), a.w(v))
INC_E = lambda v: (a.b(0x7C), a.w(v))
TST_E = lambda v: (a.b(0x7D), a.w(v))
JSR_E = lambda v: (a.b(0xBD), a.w(v))
LDA_XP = lambda: a.b(0xA6, 0x80)      # LDA ,X+
LDA_X = lambda: a.b(0xA6, 0x84)       # LDA ,X
LDB_X = lambda: a.b(0xE6, 0x84)       # LDB ,X
STA_XP = lambda: a.b(0xA7, 0x80)      # STA ,X+
STA_YP = lambda: a.b(0xA7, 0xA0)      # STA ,Y+
ADDB_XP = lambda: a.b(0xEB, 0x80)     # ADDB ,X+
LEAU_1U = lambda: a.b(0x33, 0x41)     # LEAU 1,U
TFR = lambda pb: a.b(0x1F, pb)
PSHS = lambda m: a.b(0x34, m)
PULS = lambda m: a.b(0x35, m)
ORCC = lambda m: a.b(0x1A, m)
ANDCC = lambda m: a.b(0x1C, m)
MUL = lambda: a.b(0x3D)
DECB = lambda: a.b(0x5A)
INCA = lambda: a.b(0x4C)
CLRB = lambda: a.b(0x5F)
RTS = lambda: a.b(0x39)
RTI = lambda: a.b(0x3B)
SWI = lambda: a.b(0x3F)
BNE = lambda l: a.rel8(0x26, l)
BEQ = lambda l: a.rel8(0x27, l)
BRN0 = lambda: a.b(0x21, 0x00)        # BRN (offset 0)

# SAM register addresses (bit n: $FFC0 + 2n clears, + 1 sets)
TY0, TY1 = 0xFFDE, 0xFFDF
M1_1 = 0xFFDD
R1_0, R1_1 = 0xFFD8, 0xFFD9
R0_0, R0_1 = 0xFFD6, 0xFFD7
P1_0, P1_1 = 0xFFD4, 0xFFD5

a.org(0xA000)
a.label('reset')
LDS_I(0x7F00)
ORCC(0x50)
LDX_I('lowsrc'); LDY_I(0x1000)          # handlers and copier to low RAM
a.label('c0'); LDA_XP(); STA_YP(); CMPX_I('lowend'); BNE('c0')
for v in range(0x0000, 0x000B): CLR_E(v)
LDX_I(0xA000); JSR_E('copier')          # the program into RAM, for map type 1
LDU_I(0)
LDA_I(0x11); STA_E(0x0101)               # P1 with M1 clear: no effect
STA_E(P1_1); LDB_E(0x0101); STA_E(P1_0); STB_E(0x0101)
STA_E(M1_1)                              # M1: 64K
ANDCC(0xAF)                              # IRQ, FIRQ on
a.label('pass')
LEAU_1U(); STU_E(0x0008)
TFR(0x30)                                # D = U
ANDB_I(1); BEQ('body0')
STA_E(TY1)                               # map type 1: run from the RAM copy
a.label('body0')
JSR_E('body')
STA_E(TY0)
SWI()
a.lbra('pass')

a.label('body')
TFR(0x30); TFR(0x98)                     # A = pass count (low)
LDX_I(0x0400)
a.label('f1'); STA_XP(); ADDA_I(7); CMPX_I(0x0440); BNE('f1')
LDX_I(0x0400); CLRB()
a.label('f2'); ADDB_XP(); CMPX_I(0x0440); BNE('f2')
STB_E(0x0002)
STA_E(R0_1); JSR_E('work')               # address-dependent
STA_E(R1_1); STA_E(R0_0); JSR_E('work')  # full fast
STA_E(R0_1); STA_E(R1_0); JSR_E('work')  # address-dependent
TST_E(0x0000); BRN0(); STA_E(R0_0)       # Sequence #1: slow
JSR_E('work')
LDA_I(0xA5); STA_E(0x0100)
STA_E(P1_1); LDA_I(0x5A); STA_E(0x0100); LDB_E(0x0100)
STA_E(P1_0); LDB_E(0x0100); STB_E(0x0003)
LDX_I(0x8000); LDA_I(0x33)               # upper RAM (map type 1) or ROM
a.label('u1'); STA_XP(); INCA(); CMPX_I(0x8040); BNE('u1')
LDX_I(0x8000); CLRB()
a.label('u2'); ADDB_XP(); CMPX_I(0x8040); BNE('u2')
STB_E(0x000A)
RTS()

a.label('work')
LDX_I(0x0400); LDB_I(16)
a.label('w1'); LDA_XP(); ADDA_E(0xA000); PSHS(0x04); LDB_X(); MUL(); PULS(0x04); DECB(); BNE('w1')
LDA_E(0xFF00); LDA_E(0xFF20); LDA_E(0xFF40); STA_E(0xFF22); LDA_E(0xFF7F); LDA_E(0xC123)
INCA(); STA_E(0xFF41); LDB_E(0xFF22); LDB_E(0xFF41); LDB_E(0xFF41)   # device write, read back
LDB_E(0xFF5E); LDB_E(0xFF5E)             # data changing after Q's fall (tb.v)
RTS()

# ---- low RAM block: copier and handlers, run at $1000 ----
a.label('lowsrc')
a.phase(0x1000)
a.label('copier')                        # X = start; copies to progend
a.label('cp'); STA_E(TY0); LDA_X(); STA_E(TY1); STA_XP(); CMPX_I('progend'); BNE('cp')
STA_E(TY0); RTS()
a.label('irq'); LDA_E(0xFF02); INC_E(0x0005); RTI()
a.label('firq'); PSHS(0x02); LDA_E(0xFF03); PULS(0x02); RTI()
a.label('nmi'); INC_E(0x0006); RTI()
a.label('swi'); INC_E(0x0007); RTI()
a.dephase()
a.label('lowend')
a.label('progend')

# vectors at $BFF2 (read at $FFF2)
a.org(0xBFF2)
for l in ('swi', 'swi', 'firq', 'irq', 'swi', 'nmi', 'reset'):
    a.w(l)
a.resolve()

rnd = random.Random(6809)
img = [rnd.randrange(256) for _ in range(0x8000)]
for addr, v in a.mem.items():
    img[addr - 0x8000] = v
end = a.labels['progend']
assert end < 0xBF00, hex(end)
with open(sys.argv[1], 'w') as f:
    f.write('\n'.join('%02x' % v for v in img) + '\n')
print('program $A000-$%04X, low block %d bytes' % (end - 1, a.labels['lowend'] - a.labels['lowsrc']))
