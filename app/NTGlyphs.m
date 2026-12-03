/*
 * NTGlyphs.m: path-drawn glyphs (from the M1.0 spike glyphs.m).
 * Lines are pixel-aligned rectfills, so box joins are exact at any zoom.
 */
#import "NTGlyphs.h"
#import <AppKit/psops.h>
#include <math.h>

/*
 * Box drawing U+2500..U+257F: four digits per code point, the weight of the
 * left, right, up and down arms. 0 none, 1 light, 2 heavy, 3 double.
 * Dashed lines draw as solid lines. Arcs and diagonals are 0000 here.
 * Generated from the Unicode character names.
 */
static const char boxTab[] =
    "11002200001100221100220000110022"  /* U+2500 */
    "11002200001100220101020101020202"  /* U+2508 */
    "10012001100220020110021001200220"  /* U+2510 */
    "10102010102020200111021101210112"  /* U+2518 */
    "01220221021202221011201110211012"  /* U+2520 */
    "10222021201220221101210112012201"  /* U+2528 */
    "11022102120222021110211012102210"  /* U+2530 */
    "11202120122022201111211112112211"  /* U+2538 */
    "11211112112221211221211212122221"  /* U+2540 */
    "22122122122222221100220000110022"  /* U+2548 */
    "33000033030101030303300110033003"  /* U+2550 */
    "03100130033030101030303003110133"  /* U+2558 */
    "03333011103330333301110333033310"  /* U+2560 */
    "11303330331111333333000000000000"  /* U+2568 */
    "00000000000000001000001001000001"  /* U+2570 */
    "20000020020000021200001221000021"; /* U+2578 */

static void setRGB(unsigned int c)
{
    PSsetrgbcolor(((c >> 16) & 255) / 255.0, ((c >> 8) & 255) / 255.0, (c & 255) / 255.0);
}

static unsigned int blend(unsigned int fg, unsigned int bg, float a)
{
    int i;
    unsigned int out = 0;
    for (i = 0; i < 3; i++) {
        int sh = 16 - 8 * i;
        int f = (fg >> sh) & 255, b = (bg >> sh) & 255;
        out |= ((unsigned int)(b + (f - b) * a + 0.5) & 255) << sh;
    }
    return out;
}

static int boxWeights(unsigned int c, int *L, int *R, int *U, int *D)
{
    const char *p;
    if (c < 0x2500 || c > 0x257F) return 0;
    p = boxTab + (c - 0x2500) * 4;
    *L = p[0] - '0'; *R = p[1] - '0'; *U = p[2] - '0'; *D = p[3] - '0';
    return *L || *R || *U || *D;
}

static void drawBox(float x, float y, float w, float h, int L, int R, int U, int D)
{
    float cx = x + (float)(int)(w / 2), cy = y + (float)(int)(h / 2);

    if (L == 3 || R == 3 || U == 3 || D == 3) {
        int dbl = (L == 3 || R == 3) && (U == 3 || D == 3);
        if (dbl && (L != 0) + (R != 0) + (U != 0) + (D != 0) == 2) {
            /* double corner: the outer line turns at the outer offset, the inner at the inner */
            int sx = R ? 1 : -1, sy = U ? 1 : -1;
            float ox = cx - sx, oy = cy - sy, ix = cx + sx, iy = cy + sy;
            if (sx > 0) { PSrectfill(ox, oy, x + w - ox, 1); PSrectfill(ix, iy, x + w - ix, 1); }
            else { PSrectfill(x, oy, ox - x + 1, 1); PSrectfill(x, iy, ix - x + 1, 1); }
            if (sy > 0) { PSrectfill(ox, oy, 1, y + h - oy); PSrectfill(ix, iy, 1, y + h - iy); }
            else { PSrectfill(ox, y, 1, oy - y + 1); PSrectfill(ix, y, 1, iy - y + 1); }
            return;
        }
        /* straight doubles, and tees and crosses with double arms: each double
           arm is two lines from the edge to the far side of the centre */
        if (L == 3) { PSrectfill(x, cy - 1, cx - x + 2, 1); PSrectfill(x, cy + 1, cx - x + 2, 1); }
        if (R == 3) { PSrectfill(cx - 1, cy - 1, x + w - cx + 1, 1); PSrectfill(cx - 1, cy + 1, x + w - cx + 1, 1); }
        if (U == 3) { PSrectfill(cx - 1, cy - 1, 1, y + h - cy + 1); PSrectfill(cx + 1, cy - 1, 1, y + h - cy + 1); }
        if (D == 3) { PSrectfill(cx - 1, y, 1, cy - y + 2); PSrectfill(cx + 1, y, 1, cy - y + 2); }
        if (L == 3 || R == 3) { L = L == 3 ? 0 : L; R = R == 3 ? 0 : R; }
        if (U == 3 || D == 3) { U = U == 3 ? 0 : U; D = D == 3 ? 0 : D; }
    }
    /* light lines are 1 px, heavy lines 2 px; each arm covers the centre */
    if (L) PSrectfill(x, cy - (L == 2), cx - x + 1, L);
    if (R) PSrectfill(cx, cy - (R == 2), x + w - cx, R);
    if (U) PSrectfill(cx - (U == 2), cy, U, y + h - cy);
    if (D) PSrectfill(cx - (D == 2), y, D, cy - y + 1);
}

int NTGlyphHas(unsigned int c)
{
    int L, R, U, D;
    if (boxWeights(c, &L, &R, &U, &D)) return 1;
    if (c >= 0x256D && c <= 0x2570) return 1;
    if (c >= 0x2580 && c <= 0x259F) return 1;
    if (c >= 0x2800 && c <= 0x28FF) return 1;
    switch (c) {
    case 0x25CF: case 0x23FA: case 0x25C9: case 0x25CB: case 0x23BF: case 0x276F:
    case 0x2714: case 0x2713: case 0x2717: case 0x2718:
    case 0x2190: case 0x2191: case 0x2192: case 0x2193:
    case 0x2722: case 0x2733: case 0x2736: case 0x273B: case 0x273D:
        return 1;
    }
    return 0;
}

/* Quadrants U+2596..U+259F: bits 1 upper-left, 2 upper-right, 4 lower-left, 8 lower-right. */
static const unsigned char quad[10] = { 4, 8, 1, 1 | 4 | 8, 1 | 8, 1 | 2 | 4, 1 | 2 | 8, 2, 2 | 4, 2 | 4 | 8 };

int NTGlyphDraw(unsigned int c, float x, float y, float w, float h, unsigned int fg, unsigned int bg)
{
    int L, R, U, D, i;
    float cx = x + (float)(int)(w / 2), cy = y + (float)(int)(h / 2);
    float hw = (float)(int)(w / 2), hh = (float)(int)(h / 2);

    if (boxWeights(c, &L, &R, &U, &D)) {
        setRGB(fg);
        drawBox(x, y, w, h, L, R, U, D);
        return 1;
    }
    if (c >= 0x256D && c <= 0x2570) {
        /* rounded corners: a quarter arc of radius w/2 joined to the cell edges */
        float r = hw, px = cx + 0.5, py = cy + 0.5;
        setRGB(fg);
        PSsetlinewidth(1);
        PSnewpath();
        switch (c) {
        case 0x256D: PSmoveto(px, y); PSarct(px, py, x + w, py, r); PSlineto(x + w, py); break;
        case 0x256E: PSmoveto(px, y); PSarct(px, py, x, py, r); PSlineto(x, py); break;
        case 0x256F: PSmoveto(px, y + h); PSarct(px, py, x, py, r); PSlineto(x, py); break;
        case 0x2570: PSmoveto(px, y + h); PSarct(px, py, x + w, py, r); PSlineto(x + w, py); break;
        }
        PSstroke();
        return 1;
    }
    if (c >= 0x2580 && c <= 0x259F) {
        setRGB(fg);
        if (c == 0x2580) PSrectfill(x, y + hh, w, h - hh);
        else if (c <= 0x2588) PSrectfill(x, y, w, (float)(int)(h * (c - 0x2580) / 8 + 0.5));
        else if (c <= 0x258F) PSrectfill(x, y, (float)(int)(w * (0x2590 - c) / 8 + 0.5), h);
        else if (c == 0x2590) PSrectfill(x + hw, y, w - hw, h);
        else if (c <= 0x2593) {
            setRGB(blend(fg, bg, (c - 0x2590) * 0.25));
            PSrectfill(x, y, w, h);
        } else if (c == 0x2594) PSrectfill(x, y + h - (float)(int)(h / 8 + 0.5), w, (float)(int)(h / 8 + 0.5));
        else if (c == 0x2595) PSrectfill(x + w - (float)(int)(w / 8 + 0.5), y, (float)(int)(w / 8 + 0.5), h);
        else {
            int q = quad[c - 0x2596];
            if (q & 1) PSrectfill(x, y + hh, hw, h - hh);
            if (q & 2) PSrectfill(x + hw, y + hh, w - hw, h - hh);
            if (q & 4) PSrectfill(x, y, hw, hh);
            if (q & 8) PSrectfill(x + hw, y, w - hw, hh);
        }
        return 1;
    }
    if (c >= 0x2800 && c <= 0x28FF) {
        /* braille: 2 x 4 dots */
        static const int bit[8][2] = { {0,0},{0,1},{0,2},{1,0},{1,1},{1,2},{0,3},{1,3} };
        int b = c - 0x2800;
        float ds = w >= 8 ? 2 : 1;
        float gx = (w - 2 * ds) / 3, gy = (h - 4 * ds) / 5;
        setRGB(fg);
        for (i = 0; i < 8; i++)
            if (b & (1 << i)) {
                float dx = x + gx + bit[i][0] * (ds + gx);
                float dy = y + h - (gy + ds) - bit[i][1] * (ds + gy);
                PSrectfill((float)(int)(dx + 0.5), (float)(int)(dy + 0.5), ds, ds);
            }
        return 1;
    }
    setRGB(fg);
    switch (c) {
    case 0x25CF: case 0x23FA:   /* black circle; record symbol (Claude Code tool bullet) */
        PSnewpath();
        PSarc(x + w / 2, y + h / 2, c == 0x23FA ? w * 0.42 : w * 0.38, 0, 360);
        PSfill();
        return 1;
    case 0x25CB: case 0x25C9:   /* white circle; fisheye */
        PSnewpath(); PSsetlinewidth(1);
        PSarc(x + w / 2, y + h / 2, w * 0.38, 0, 360);
        PSstroke();
        if (c == 0x25C9) { PSnewpath(); PSarc(x + w / 2, y + h / 2, w * 0.18, 0, 360); PSfill(); }
        return 1;
    case 0x23BF:                /* dentistry symbol: the Claude Code result corner */
        PSrectfill(x + (float)(int)(w * 0.3), y + (float)(int)(h * 0.4), 1, h - (float)(int)(h * 0.4));
        PSrectfill(x + (float)(int)(w * 0.3), y + (float)(int)(h * 0.4), w - (float)(int)(w * 0.3), 1);
        return 1;
    case 0x276F:                /* heavy right-pointing angle: the Claude Code prompt */
        PSnewpath(); PSsetlinewidth(1.6); PSsetlinecap(0);
        PSmoveto(x + w * 0.25, y + h * 0.72); PSlineto(x + w * 0.72, y + h * 0.5);
        PSlineto(x + w * 0.25, y + h * 0.28); PSstroke(); PSsetlinewidth(1);
        return 1;
    case 0x2713: case 0x2714:   /* check marks */
        PSnewpath(); PSsetlinewidth(c == 0x2714 ? 1.8 : 1.2);
        PSmoveto(x + w * 0.1, y + h * 0.5); PSlineto(x + w * 0.4, y + h * 0.25);
        PSlineto(x + w * 0.92, y + h * 0.78); PSstroke(); PSsetlinewidth(1);
        return 1;
    case 0x2717: case 0x2718:   /* ballot x */
        PSnewpath(); PSsetlinewidth(c == 0x2718 ? 1.8 : 1.4);
        PSmoveto(x + w * 0.15, y + h * 0.28); PSlineto(x + w * 0.85, y + h * 0.75);
        PSmoveto(x + w * 0.15, y + h * 0.75); PSlineto(x + w * 0.85, y + h * 0.28);
        PSstroke(); PSsetlinewidth(1);
        return 1;
    case 0x2192: case 0x2190:   /* right and left arrows */
        if (c == 0x2192) {
            PSrectfill(x, cy, w * 0.6, 1);
            PSnewpath(); PSmoveto(x + w * 0.5, cy + 3.5); PSlineto(x + w, cy + 0.5);
            PSlineto(x + w * 0.5, cy - 2.5);
        } else {
            PSrectfill(x + w * 0.4, cy, w * 0.6, 1);
            PSnewpath(); PSmoveto(x + w * 0.5, cy + 3.5); PSlineto(x, cy + 0.5);
            PSlineto(x + w * 0.5, cy - 2.5);
        }
        PSclosepath(); PSfill();
        return 1;
    case 0x2191: case 0x2193:   /* up and down arrows */
        PSrectfill(cx, c == 0x2191 ? y + 2 : y + h * 0.4, 1, h * 0.6 - 2);
        PSnewpath();
        if (c == 0x2191) { PSmoveto(cx - 3, y + h * 0.6); PSlineto(cx + 0.5, y + h - 2); PSlineto(cx + 4, y + h * 0.6); }
        else { PSmoveto(cx - 3, y + h * 0.4); PSlineto(cx + 0.5, y + 2); PSlineto(cx + 4, y + h * 0.4); }
        PSclosepath(); PSfill();
        return 1;
    case 0x2722: case 0x2733: case 0x2736: case 0x273B: case 0x273D: {
        /* spinner asterisks: N spokes from the centre */
        int n = c == 0x2722 ? 4 : (c == 0x2736 || c == 0x273B) ? 6 : 8;
        float r = w * 0.48, lw = (c == 0x273D || c == 0x2722) ? 1.6 : 1.2;
        float a0 = c == 0x2722 ? 0 : 90;
        float ccx = x + w / 2, ccy = y + h / 2;
        PSnewpath(); PSsetlinewidth(lw); PSsetlinecap(1);
        for (i = 0; i < n; i++) {
            float a = (a0 + i * 360.0 / n) * M_PI / 180;
            PSmoveto(ccx, ccy);
            PSlineto(ccx + r * cos(a), ccy + r * sin(a));
        }
        PSstroke(); PSsetlinewidth(1); PSsetlinecap(0);
        if (c == 0x2736) { PSnewpath(); PSarc(ccx, ccy, 1.5, 0, 360); PSfill(); }
        return 1;
    }
    }
    return 0;
}

void NTGlyphMissing(float x, float y, float w, float h, unsigned int fg)
{
    setRGB(fg);
    PSrectfill(x + 1, y + 2, w - 2, 1);
    PSrectfill(x + 1, y + h - 3, w - 2, 1);
    PSrectfill(x + 1, y + 2, 1, h - 4);
    PSrectfill(x + w - 2, y + 2, 1, h - 4);
}
