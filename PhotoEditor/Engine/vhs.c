#include "vhs.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

/// Repeatable random number, -1…1, for a noise cell.
static inline float cell(int x, int y) {
    uint32_t h = (uint32_t)x * 374761393u + (uint32_t)y * 668265263u;
    h = (h ^ (h >> 13)) * 1274126177u;
    return (float)((h ^ (h >> 16)) & 0xffff) / 32767.5f - 1.0f;
}

static inline float at(const uint8_t *row, int w, float x, int c) {
    if (x <= 0) return row[c];
    if (x >= w - 1) return row[(w - 1) * 4 + c];
    int i = (int)x; float f = x - i;
    return row[i * 4 + c] * (1 - f) + row[i * 4 + 4 + c] * f;
}

void pe_vhs(uint8_t *px, int w, int h, int stride, const float *offsets, float split, float noise, float lines, float period, int grain) {
    uint8_t *row = malloc((size_t)w * 4);
    if (!row) return;
    if (grain < 1) grain = 1;
    for (int y = 0; y < h; y++) {
        uint8_t *out = px + (size_t)y * stride;
        memcpy(row, out, (size_t)w * 4);
        float dim = 1 - lines * (0.5f + 0.5f * cosf(6.2831853f * y / period));
        int gy = y / grain, long_cell = grain * 3;
        for (int x = 0; x < w; x++) {
            float s = x - offsets[y];
            float a = at(row, w, s, 3);
            float p = (float)x / long_cell; int gx = (int)p; p -= gx;      // specks are longer than high, like on tape
            float n = (cell(gx, gy) * (1 - p) + cell(gx + 1, gy) * p) * noise * 65 * a / 255;
            for (int c = 0; c < 3; c++) {
                float v = at(row, w, s + (c - 1) * split, c) * dim + n;
                out[x * 4 + c] = (uint8_t)(v < 0 ? 0 : v > a ? a : v);
            }
            out[x * 4 + 3] = (uint8_t)(a + 0.5f);
        }
    }
    free(row);
}
