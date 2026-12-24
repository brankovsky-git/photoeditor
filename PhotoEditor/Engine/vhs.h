#ifndef VHS_H
#define VHS_H
#include <stdint.h>

/// Worn video tape, in place, on RGBA pixels (premultiplied).
/// offsets: horizontal shift of every row in pixels; split: distance between the red and the blue picture in pixels;
/// noise and lines: strength 0…1; period: height of a scan line pair; grain: size of a noise speck.
void pe_vhs(uint8_t *px, int width, int height, int stride, const float *offsets, float split, float noise, float lines, float period, int grain);
#endif
