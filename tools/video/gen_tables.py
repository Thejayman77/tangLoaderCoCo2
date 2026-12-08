#!/usr/bin/env python3
# Tables for the renderer (src/video/coco_vdg.v; docs/VIDEO.md, "The renderer"):
#   coco_palette.hex   256 x 24-bit RGB, two palettes of 80 (the Colors core
#                      option): Vivid at 0-79, MAME at 128-207 (the rest
#                      unused, 0). In each: 0-15 the MC6847 palette, 16-79
#                      the artifact colors, 16 + css*32 + phase*16 + n
#   coco_artifact.hex  64 x 8-bit: the 6-dot window (bit 5 = dot x-2 ... bit 0 =
#                      dot x+3) -> {n of dot x, n of dot x+1}, 4 bits each; the
#                      palette index is 16 + css*32 + phase*16 + n
#   coco_font.hex      1024 x 8-bit: character c, row r at c*16 + r (rows 0-11);
#                      bit 7 is the leftmost dot
#
# The palette and the artifact tables and formula are ported from MAME
# (src/devices/video/mc6847.cpp and mc6847.h, commit 6a8836165eec):
#   license:BSD-3-Clause, copyright-holders:Nathan Woods.
#   The notice and license text are in upstream/mame/NOTICE.md, and go with
#   any distributed bitstream (upstream/PROVENANCE.md).
# The Vivid palette's 16 colors are measured, not ported: XRoar 1.13.1 on its
# default settings (S-video palette, 5-bit LUT artifacts), machine coco2bus,
# screenshots of test screens, 2026-12-01 (docs/VIDEO.md, "Colors").
# Its artifact colors are MAME's formula above between black and white, which
# XRoar's screenshots match dot for dot.
# The font is our own, drawn for this core (2026-11-30: not the chip's).
#
# Usage: python3 tools/video/gen_tables.py [outdir]   (default src/video)
import os, sys

# ---- MAME's palette (mc6847_base_device::s_palette) ----
PALETTE = [0x30d200, 0xc1e500, 0x4c3ab4, 0x9a3236, 0xbfc8ad, 0x41af71, 0xc84ef0, 0xd47f00,
           0x263016, 0x30d200, 0x263016, 0xbfc8ad, 0x007c00, 0x30d200, 0x6b2700, 0xffb700]

# ---- Vivid: XRoar 1.13.1's output, same slots. XRoar's two-color black with
# artifacts off is 0d0d0d; its artifact modes and all other blacks are 000000,
# used here for both.
VIVID = [0x2ebc24, 0xffff97, 0x2c2581, 0x831a37, 0xffffff, 0x2ead73, 0xff5aff, 0xff703b,
         0x000000, 0x2ebc24, 0x000000, 0xffffff, 0x001f00, 0x2ebc24, 0x440700, 0xff703b]

# ---- MAME's NTSC artifacter (artifacter::update_colors, process_artifacts) ----
ARTIFACT_COLORS = [
    0.157, 0.000, 0.157,  0.000, 0.157, 0.000,  1.000, 0.824, 1.000,  0.824, 1.000, 0.824,
    0.706, 0.236, 0.118,  0.000, 0.197, 0.471,  1.000, 0.550, 0.393,  0.275, 0.785, 1.000,
    0.000, 0.500, 1.000,  1.000, 0.500, 0.000,  1.000, 0.942, 0.785,  0.393, 0.942, 1.000,
    0.236, 0.000, 0.000,  0.000, 0.000, 0.236]
ARTIFACT_CORRECTION = [
    0, 0, 0, 0, 0, 6, 0, 2,   5, 7, 5, 7, 1, 3, 1, 11,   8, 6, 8, 14, 8, 9, 8, 9,   4, 4, 4, 15, 12, 12, 12, 15,
    5, 13, 5, 13, 13, 0, 13, 2,   10, 10, 10, 10, 10, 15, 10, 11,   3, 1, 3, 1, 15, 9, 15, 9,   11, 11, 11, 11, 15, 15, 15, 15,
    14, 0, 14, 0, 14, 6, 14, 2,   0, 7, 0, 7, 1, 3, 1, 11,   9, 6, 9, 14, 9, 9, 9, 9,   15, 4, 15, 15, 12, 12, 12, 15,
    2, 13, 2, 13, 2, 0, 2, 2,   10, 10, 10, 10, 10, 15, 10, 11,   12, 1, 12, 1, 12, 9, 12, 9,   15, 11, 15, 11, 15, 15, 15, 15]
assert len(ARTIFACT_COLORS) == 42 and len(ARTIFACT_CORRECTION) == 128

def mix_color(factor, c0, c1):
    return int((c0 * (1.0 - factor)) + (c1 * (0.0 + factor)) + 0.5) & 0xFF

def artifact_colors16(c0, c1, low_bit):
    """MAME's colors[16] for update_colors(c0, c1), m_artifacting & 1 == low_bit."""
    colors = [0] * 16
    colors[0], colors[15] = c0, c1
    for i in range(1, 15):
        f = ARTIFACT_COLORS[((i - 1) ^ low_bit) * 3:][:3]
        colors[i] = (mix_color(f[0], c0 >> 16 & 255, c1 >> 16 & 255) << 16 |
                     mix_color(f[1], c0 >> 8 & 255, c1 >> 8 & 255) << 8 |
                     mix_color(f[2], c0 & 255, c1 & 255))
    return colors

# Our phases: 0 = Red = MAME "Standard" (m_artifacting & 1 == 1),
#             1 = Blue = MAME "Reverse" (m_artifacting & 1 == 0).
def mame_low_bit(phase):
    return 1 if phase == 0 else 0

# ---- the font: our own 5 x 7, in the MC6847's code order ----
GLYPHS = {
 '@': [".###.", "#...#", "#.###", "#.#.#", "#.###", "#....", ".###."],
 'A': ["..#..", ".#.#.", "#...#", "#...#", "#####", "#...#", "#...#"],
 'B': ["####.", "#...#", "#...#", "####.", "#...#", "#...#", "####."],
 'C': [".###.", "#...#", "#....", "#....", "#....", "#...#", ".###."],
 'D': ["###..", "#..#.", "#...#", "#...#", "#...#", "#..#.", "###.."],
 'E': ["#####", "#....", "#....", "####.", "#....", "#....", "#####"],
 'F': ["#####", "#....", "#....", "####.", "#....", "#....", "#...."],
 'G': [".###.", "#...#", "#....", "#.###", "#...#", "#...#", ".####"],
 'H': ["#...#", "#...#", "#...#", "#####", "#...#", "#...#", "#...#"],
 'I': [".###.", "..#..", "..#..", "..#..", "..#..", "..#..", ".###."],
 'J': ["..###", "...#.", "...#.", "...#.", "...#.", "#..#.", ".##.."],
 'K': ["#...#", "#..#.", "#.#..", "##...", "#.#..", "#..#.", "#...#"],
 'L': ["#....", "#....", "#....", "#....", "#....", "#....", "#####"],
 'M': ["#...#", "##.##", "#.#.#", "#.#.#", "#...#", "#...#", "#...#"],
 'N': ["#...#", "##..#", "#.#.#", "#..##", "#...#", "#...#", "#...#"],
 'O': [".###.", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."],
 'P': ["####.", "#...#", "#...#", "####.", "#....", "#....", "#...."],
 'Q': [".###.", "#...#", "#...#", "#...#", "#.#.#", "#..#.", ".##.#"],
 'R': ["####.", "#...#", "#...#", "####.", "#.#..", "#..#.", "#...#"],
 'S': [".####", "#....", "#....", ".###.", "....#", "....#", "####."],
 'T': ["#####", "..#..", "..#..", "..#..", "..#..", "..#..", "..#.."],
 'U': ["#...#", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."],
 'V': ["#...#", "#...#", "#...#", "#...#", ".#.#.", ".#.#.", "..#.."],
 'W': ["#...#", "#...#", "#...#", "#.#.#", "#.#.#", "##.##", "#...#"],
 'X': ["#...#", "#...#", ".#.#.", "..#..", ".#.#.", "#...#", "#...#"],
 'Y': ["#...#", "#...#", ".#.#.", "..#..", "..#..", "..#..", "..#.."],
 'Z': ["#####", "....#", "...#.", "..#..", ".#...", "#....", "#####"],
 '[': [".###.", ".#...", ".#...", ".#...", ".#...", ".#...", ".###."],
 '\\': [".....", "#....", ".#...", "..#..", "...#.", "....#", "....."],
 ']': [".###.", "...#.", "...#.", "...#.", "...#.", "...#.", ".###."],
 'UP': ["..#..", ".###.", "#.#.#", "..#..", "..#..", "..#..", "..#.."],
 'LEFT': [".....", "..#..", ".#...", "#####", ".#...", "..#..", "....."],
 ' ': [".....", ".....", ".....", ".....", ".....", ".....", "....."],
 '!': ["..#..", "..#..", "..#..", "..#..", "..#..", ".....", "..#.."],
 '"': [".#.#.", ".#.#.", ".#.#.", ".....", ".....", ".....", "....."],
 '#': [".#.#.", ".#.#.", "#####", ".#.#.", "#####", ".#.#.", ".#.#."],
 '$': ["..#..", ".####", "#.#..", ".###.", "..#.#", "####.", "..#.."],
 '%': ["##...", "##..#", "...#.", "..#..", ".#...", "#..##", "...##"],
 '&': [".#...", "#.#..", "#.#..", ".#...", "#.#.#", "#..#.", ".##.#"],
 "'": ["..#..", "..#..", ".#...", ".....", ".....", ".....", "....."],
 '(': ["...#.", "..#..", ".#...", ".#...", ".#...", "..#..", "...#."],
 ')': [".#...", "..#..", "...#.", "...#.", "...#.", "..#..", ".#..."],
 '*': [".....", "..#..", "#.#.#", ".###.", "#.#.#", "..#..", "....."],
 '+': [".....", "..#..", "..#..", "#####", "..#..", "..#..", "....."],
 ',': [".....", ".....", ".....", ".....", ".##..", "..#..", ".#..."],
 '-': [".....", ".....", ".....", "#####", ".....", ".....", "....."],
 '.': [".....", ".....", ".....", ".....", ".....", ".##..", ".##.."],
 '/': [".....", "....#", "...#.", "..#..", ".#...", "#....", "....."],
 '0': [".###.", "#...#", "#..##", "#.#.#", "##..#", "#...#", ".###."],
 '1': ["..#..", ".##..", "..#..", "..#..", "..#..", "..#..", ".###."],
 '2': [".###.", "#...#", "....#", "..##.", ".#...", "#....", "#####"],
 '3': ["#####", "....#", "...#.", "..##.", "....#", "#...#", ".###."],
 '4': ["...#.", "..##.", ".#.#.", "#..#.", "#####", "...#.", "...#."],
 '5': ["#####", "#....", "####.", "....#", "....#", "#...#", ".###."],
 '6': ["..##.", ".#...", "#....", "####.", "#...#", "#...#", ".###."],
 '7': ["#####", "....#", "...#.", "..#..", ".#...", ".#...", ".#..."],
 '8': [".###.", "#...#", "#...#", ".###.", "#...#", "#...#", ".###."],
 '9': [".###.", "#...#", "#...#", ".####", "....#", "...#.", ".##.."],
 ':': [".....", ".##..", ".##..", ".....", ".##..", ".##..", "....."],
 ';': [".....", ".##..", ".##..", ".....", ".##..", "..#..", ".#..."],
 '<': ["...#.", "..#..", ".#...", "#....", ".#...", "..#..", "...#."],
 '=': [".....", ".....", "#####", ".....", "#####", ".....", "....."],
 '>': [".#...", "..#..", "...#.", "....#", "...#.", "..#..", ".#..."],
 '?': [".###.", "#...#", "....#", "...#.", "..#..", ".....", "..#.."],
}
ORDER = (['@'] + [chr(ord('A') + i) for i in range(26)] + ['[', '\\', ']', 'UP', 'LEFT'] +
         [' ', '!', '"', '#', '$', '%', '&', "'", '(', ')', '*', '+', ',', '-', '.', '/'] +
         [str(i) for i in range(10)] + [':', ';', '<', '=', '>', '?'])
assert len(ORDER) == 64 and all(k in GLYPHS for k in ORDER)
GLYPH_ROW0 = 3      # rows 3-9 of the 12-row cell (MAME's layout)
GLYPH_COL0 = 2      # columns 2-6 of the 8-dot cell (bit 5 to bit 1)

def font_rows(c):
    g = GLYPHS[ORDER[c]]
    assert len(g) == 7 and all(len(r) == 5 for r in g), ORDER[c]
    rows = [0] * 16
    for r, s in enumerate(g):
        v = 0
        for i, ch in enumerate(s):
            if ch == '#': v |= 0x80 >> (GLYPH_COL0 + i)
        rows[GLYPH_ROW0 + r] = v
    return rows

def main():
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(__file__), '../../src/video')
    hdr = "// generated by tools/video/gen_tables.py; palette and artifact tables ported from MAME (BSD-3-Clause, Nathan Woods)\n"
    def palette80(base):
        pal = list(base)
        for css in (0, 1):
            c0 = base[10 if css else 8]
            c1 = base[11 if css else 9]
            for phase in (0, 1):
                pal += artifact_colors16(c0, c1, mame_low_bit(phase))
        assert len(pal) == 80
        return pal + [0] * 48
    pal = palette80(VIVID) + palette80(PALETTE)
    assert len(pal) == 256
    with open(os.path.join(out, 'coco_palette.hex'), 'w') as f:
        f.write(hdr.replace("palette and artifact tables ported from MAME", "Vivid palette measured from XRoar 1.13.1; MAME palette and artifact tables ported from MAME"))
        for v in pal: f.write('%06x\n' % v)
    with open(os.path.join(out, 'coco_artifact.hex'), 'w') as f:
        f.write(hdr)
        for val in range(64):
            a, b = ARTIFACT_CORRECTION[val * 2], ARTIFACT_CORRECTION[val * 2 + 1]
            f.write('%02x\n' % (a << 4 | b))
    with open(os.path.join(out, 'coco_font.hex'), 'w') as f:
        f.write("// generated by tools/video/gen_tables.py; our own font\n")
        for c in range(64):
            for v in font_rows(c): f.write('%02x\n' % v)

if __name__ == '__main__':
    main()
