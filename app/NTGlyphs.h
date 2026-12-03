/*
 * NTGlyphs: PostScript paths for characters that the fonts do not have:
 * box drawing, blocks, braille, and the symbols that Claude Code uses.
 */
#import <AppKit/AppKit.h>

/* Nonzero when NTGlyphDraw has a path for code point cp. */
int NTGlyphHas(unsigned int cp);

/*
 * Draw cp in the cell box at (x, y) (bottom-left) of size w x h.
 * fg and bg are 0xRRGGBB. The caller has already filled the background.
 * Returns 0 when there is no path for cp.
 */
int NTGlyphDraw(unsigned int cp, float x, float y, float w, float h,
                unsigned int fg, unsigned int bg);

/* The mark for a character that has no glyph: a thin box of the cell width. */
void NTGlyphMissing(float x, float y, float w, float h, unsigned int fg);
