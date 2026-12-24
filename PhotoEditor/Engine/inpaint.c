#include "inpaint.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

#define R 3                 /* patch radius (7x7) */
#define MAX_WORK 460        /* long side of the finest working level */
#define MAX_LEVELS 8

typedef struct {
    int w, h;
    float *rgb;             /* w*h*3 */
    uint8_t *hole;          /* 1 = to be filled */
    uint8_t *src;           /* 1 = patch centred here is a legal source */
    uint8_t *tgt;           /* 1 = patch centred here touches the hole */
    int *nx, *ny;           /* nearest-neighbour field, absolute coords */
    float *nd;
    int *list; int count;   /* legal sources */
} Level;

static uint32_t rnd_state;
static inline uint32_t rnd(void) {
    uint32_t x = rnd_state; x ^= x << 13; x ^= x >> 17; x ^= x << 5; return rnd_state = x;
}
static inline int clampi(int v, int a, int b) { return v < a ? a : (v > b ? b : v); }

static void level_free(Level *l) {
    free(l->rgb); free(l->hole); free(l->src); free(l->tgt);
    free(l->nx); free(l->ny); free(l->nd); free(l->list);
    memset(l, 0, sizeof *l);
}

static int level_alloc(Level *l, int w, int h) {
    size_t n = (size_t)w * h;
    memset(l, 0, sizeof *l);
    l->w = w; l->h = h;
    l->rgb = calloc(n * 3, sizeof(float));
    l->hole = calloc(n, 1); l->src = calloc(n, 1); l->tgt = calloc(n, 1);
    l->nx = calloc(n, sizeof(int)); l->ny = calloc(n, sizeof(int));
    l->nd = calloc(n, sizeof(float)); l->list = calloc(n, sizeof(int));
    return l->rgb && l->hole && l->src && l->tgt && l->nx && l->ny && l->nd && l->list;
}

static void level_index(Level *l, const uint8_t *blocked) {
    int w = l->w, h = l->h;
    l->count = 0;
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
        int bad = (x < R || y < R || x >= w - R || y >= h - R), touch = 0;
        for (int j = -R; j <= R; j++) for (int i = -R; i <= R; i++) {
            int xx = x + i, yy = y + j;
            if (xx < 0 || yy < 0 || xx >= w || yy >= h) continue;
            int k = yy * w + xx;
            if (l->hole[k]) { touch = 1; bad = 1; }
            if (blocked[k]) bad = 1;
        }
        l->src[y * w + x] = !bad;
        l->tgt[y * w + x] = touch;
        if (!bad) l->list[l->count++] = y * w + x;
    }
}

static float patch_dist(const Level *l, int ax, int ay, int bx, int by, float best) {
    const int w = l->w, h = l->h;
    float d = 0; int n = 0;
    for (int j = -R; j <= R; j++) {
        int ya = ay + j; if (ya < 0 || ya >= h) continue;
        for (int i = -R; i <= R; i++) {
            int xa = ax + i; if (xa < 0 || xa >= w) continue;
            const float *a = l->rgb + 3 * (ya * w + xa), *b = l->rgb + 3 * ((by + j) * w + bx + i);
            float r = a[0] - b[0], g = a[1] - b[1], c = a[2] - b[2];
            /* known pixels are more trustworthy than synthesised ones */
            float k = l->hole[ya * w + xa] ? 1.f : 2.5f;
            d += k * (r * r + g * g + c * c); n++;
        }
        if (d > best * 49.f) return 1e30f;
    }
    return n ? d / n : 1e30f;
}

static void nnf_try(Level *l, int x, int y, int sx, int sy) {
    if (sx < 0 || sy < 0 || sx >= l->w || sy >= l->h || !l->src[sy * l->w + sx]) return;
    int k = y * l->w + x;
    float d = patch_dist(l, x, y, sx, sy, l->nd[k]);
    if (d < l->nd[k]) { l->nd[k] = d; l->nx[k] = sx; l->ny[k] = sy; }
}

static void nnf_refresh(Level *l) {
    for (int k = 0, n = l->w * l->h; k < n; k++) if (l->tgt[k])
        l->nd[k] = patch_dist(l, k % l->w, k / l->w, l->nx[k], l->ny[k], 1e29f);
}

static void nnf_pass(Level *l, int rev) {
    int w = l->w, h = l->h, s = rev ? -1 : 1;
    for (int yy = 0; yy < h; yy++) for (int xx = 0; xx < w; xx++) {
        int x = rev ? w - 1 - xx : xx, y = rev ? h - 1 - yy : yy, k = y * w + x;
        if (!l->tgt[k]) continue;
        int px = x - s, py = y - s;
        if (px >= 0 && px < w && l->tgt[y * w + px]) nnf_try(l, x, y, l->nx[y * w + px] + s, l->ny[y * w + px]);
        if (py >= 0 && py < h && l->tgt[py * w + x]) nnf_try(l, x, y, l->nx[py * w + x], l->ny[py * w + x] + s);
        for (int rad = w > h ? w : h; rad >= 1; rad /= 2) {
            int sx = l->nx[k] + (int)(rnd() % (2 * rad + 1)) - rad;
            int sy = l->ny[k] + (int)(rnd() % (2 * rad + 1)) - rad;
            nnf_try(l, x, y, sx, sy);
        }
    }
}

static void vote(Level *l, float *tmp) {
    int w = l->w, h = l->h;
    double mean = 0; int n = 0;
    for (int k = 0; k < w * h; k++) if (l->tgt[k]) { mean += l->nd[k]; n++; }
    float sigma = (float)(mean / (n ? n : 1)) * 0.6f + 4.f;
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
        int k = y * w + x; if (!l->hole[k]) continue;
        float c0 = 0, c1 = 0, c2 = 0, ws = 0;
        for (int j = -R; j <= R; j++) for (int i = -R; i <= R; i++) {
            int xx = x + i, yy = y + j;
            if (xx < 0 || yy < 0 || xx >= w || yy >= h) continue;
            int q = yy * w + xx;
            const float *p = l->rgb + 3 * ((l->ny[q] - j) * w + l->nx[q] - i);
            float wt = expf(-l->nd[q] / (2 * sigma)) + 1e-6f;
            c0 += wt * p[0]; c1 += wt * p[1]; c2 += wt * p[2]; ws += wt;
        }
        tmp[3 * k] = c0 / ws; tmp[3 * k + 1] = c1 / ws; tmp[3 * k + 2] = c2 / ws;
    }
    for (int k = 0; k < w * h; k++) if (l->hole[k]) memcpy(l->rgb + 3 * k, tmp + 3 * k, 3 * sizeof(float));
}

/* Smooth interpolation from the border inwards: the starting guess for the coarsest level. */
static void diffuse(Level *l) {
    int w = l->w, h = l->h;
    double m[3] = {0, 0, 0}; int n = 0;
    for (int k = 0; k < w * h; k++) if (!l->hole[k]) { for (int c = 0; c < 3; c++) m[c] += l->rgb[3 * k + c]; n++; }
    for (int k = 0; k < w * h; k++) if (l->hole[k]) for (int c = 0; c < 3; c++) l->rgb[3 * k + c] = (float)(m[c] / (n ? n : 1));
    for (int it = 0; it < 400; it++) for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
        int k = y * w + x; if (!l->hole[k]) continue;
        for (int c = 0; c < 3; c++) {
            float s = 0; int q = 0;
            if (x) { s += l->rgb[3 * (k - 1) + c]; q++; }
            if (x < w - 1) { s += l->rgb[3 * (k + 1) + c]; q++; }
            if (y) { s += l->rgb[3 * (k - w) + c]; q++; }
            if (y < h - 1) { s += l->rgb[3 * (k + w) + c]; q++; }
            if (q) l->rgb[3 * k + c] = s / q;
        }
    }
}

/* Membrane that carries the colour mismatch at the border smoothly across the hole (cheap Poisson blending). */
static void membrane(const Level *l, float *f) {
    int w = l->w, h = l->h;
    memset(f, 0, sizeof(float) * 3 * (size_t)w * h);
    for (int k = 0; k < w * h; k++) if (l->tgt[k] && !l->hole[k]) {
        const float *p = l->rgb + 3 * (l->ny[k] * w + l->nx[k]);
        for (int c = 0; c < 3; c++) {
            float d = l->rgb[3 * k + c] - p[c];
            f[3 * k + c] = d > 45 ? 45 : (d < -45 ? -45 : d);
        }
    }
    for (int it = 0; it < 420; it++) for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
        int k = y * w + x; if (!l->hole[k]) continue;
        for (int c = 0; c < 3; c++) {
            float s = 0; int q = 0;
            if (x) { s += f[3 * (k - 1) + c]; q++; }
            if (x < w - 1) { s += f[3 * (k + 1) + c]; q++; }
            if (y) { s += f[3 * (k - w) + c]; q++; }
            if (y < h - 1) { s += f[3 * (k + w) + c]; q++; }
            f[3 * k + c] += 1.93f * (s / q - f[3 * k + c]);
        }
    }
}

int pe_inpaint(uint8_t *rgba, int W, int H, const uint8_t *hole, const uint8_t *avoid) {
    int x0 = W, y0 = H, x1 = -1, y1 = -1;
    for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) if (hole[(size_t)y * W + x] > 127) {
        if (x < x0) x0 = x;
        if (x > x1) x1 = x;
        if (y < y0) y0 = y;
        if (y > y1) y1 = y;
    }
    if (x1 < 0) return 1;

    int span = (x1 - x0 > y1 - y0 ? x1 - x0 : y1 - y0) + 1;
    int pad = clampi((int)(span * 1.0f), 48, W > H ? W : H);
    x0 = clampi(x0 - pad, 0, W - 1); x1 = clampi(x1 + pad, 0, W - 1);
    y0 = clampi(y0 - pad, 0, H - 1); y1 = clampi(y1 + pad, 0, H - 1);
    int rw = x1 - x0 + 1, rh = y1 - y0 + 1;
    float scale = (float)(rw > rh ? rw : rh) / MAX_WORK; if (scale < 1) scale = 1;

    Level lv[MAX_LEVELS]; memset(lv, 0, sizeof lv);
    uint8_t *blk[MAX_LEVELS] = {0};
    float *tmp = NULL;
    int levels = 1, rc = 3, top;

    int ww = clampi((int)(rw / scale + .5f), 2 * R + 2, 100000), hh = clampi((int)(rh / scale + .5f), 2 * R + 2, 100000);
    if (!level_alloc(&lv[0], ww, hh) || !(blk[0] = calloc((size_t)ww * hh, 1))) goto done;
    float fx = (float)rw / ww, fy = (float)rh / hh;
    for (int y = 0; y < hh; y++) for (int x = 0; x < ww; x++) {
        int ax = (int)(x * fx), bx = (int)((x + 1) * fx), ay = (int)(y * fy), by = (int)((y + 1) * fy);
        if (bx <= ax) bx = ax + 1;
        if (by <= ay) by = ay + 1;
        if (bx > rw) bx = rw;
        if (by > rh) by = rh;
        float s[3] = {0, 0, 0}; int n = 0, hit = 0, av = 0;
        for (int j = ay; j < by; j++) for (int i = ax; i < bx; i++) {
            size_t k = (size_t)(y0 + j) * W + x0 + i;
            if (hole[k] > 127) hit = 1;
            if (avoid && avoid[k] > 127) av = 1;
            if (rgba[4 * k + 3] < 250) av = 1;              /* never copy transparent pixels */
            s[0] += rgba[4 * k]; s[1] += rgba[4 * k + 1]; s[2] += rgba[4 * k + 2]; n++;
        }
        int k = y * ww + x;
        for (int c = 0; c < 3; c++) lv[0].rgb[3 * k + c] = n ? s[c] / n : 0;
        lv[0].hole[k] = (uint8_t)hit; blk[0][k] = (uint8_t)av;
    }

    while (levels < MAX_LEVELS) {
        Level *a = &lv[levels - 1];
        int nw = a->w / 2, nh = a->h / 2;
        if ((nw < nh ? nw : nh) < 22) break;
        Level *b = &lv[levels];
        if (!level_alloc(b, nw, nh) || !(blk[levels] = calloc((size_t)nw * nh, 1))) goto done;
        for (int y = 0; y < nh; y++) for (int x = 0; x < nw; x++) {
            float s[3] = {0, 0, 0}; int n = 0, hc = 0, av = 0;
            for (int j = 0; j < 2; j++) for (int i = 0; i < 2; i++) {
                int k = (2 * y + j) * a->w + 2 * x + i;
                if (a->hole[k]) { hc++; continue; }
                if (blk[levels - 1][k]) av = 1;
                for (int c = 0; c < 3; c++) s[c] += a->rgb[3 * k + c];
                n++;
            }
            int k = y * nw + x;
            b->hole[k] = hc > 1; blk[levels][k] = (uint8_t)av;
            if (n) for (int c = 0; c < 3; c++) b->rgb[3 * k + c] = s[c] / n;
        }
        levels++;
    }
    for (int i = 0; i < levels; i++) level_index(&lv[i], blk[i]);

    /* If everything around is "avoided", fall back to using it anyway. */
    if (lv[0].count < 60) {
        for (int i = 0; i < levels; i++) { memset(blk[i], 0, (size_t)lv[i].w * lv[i].h); level_index(&lv[i], blk[i]); }
        if (lv[0].count < 20) { rc = 2; goto done; }
    }
    top = levels - 1;
    while (top > 0 && lv[top].count < 40) top--;

    rnd_state = 2463534242u;
    tmp = malloc(sizeof(float) * 3 * (size_t)lv[0].w * lv[0].h);
    if (!tmp) goto done;

    for (int i = top; i >= 0; i--) {
        Level *l = &lv[i];
        int n = l->w * l->h;
        if (i == top) {
            diffuse(l);
            for (int k = 0; k < n; k++) if (l->tgt[k]) { int s = l->list[rnd() % (uint32_t)l->count]; l->nx[k] = s % l->w; l->ny[k] = s / l->w; }
        } else {
            Level *c = &lv[i + 1];
            for (int y = 0; y < l->h; y++) for (int x = 0; x < l->w; x++) {
                int k = y * l->w + x; if (!l->tgt[k]) continue;
                int cx = clampi(x / 2, 0, c->w - 1), cy = clampi(y / 2, 0, c->h - 1), q = cy * c->w + cx, s = -1;
                if (c->tgt[q]) {
                    int sx = x + 2 * (c->nx[q] - cx), sy = y + 2 * (c->ny[q] - cy);
                    if (sx >= 0 && sy >= 0 && sx < l->w && sy < l->h && l->src[sy * l->w + sx]) s = sy * l->w + sx;
                }
                if (s < 0) s = l->list[rnd() % (uint32_t)l->count];
                l->nx[k] = s % l->w; l->ny[k] = s / l->w; l->nd[k] = 0;
            }
            for (int y = 0; y < l->h; y++) for (int x = 0; x < l->w; x++) {
                int k = y * l->w + x; if (!l->hole[k]) continue;
                int q = clampi(y / 2, 0, c->h - 1) * c->w + clampi(x / 2, 0, c->w - 1);
                memcpy(l->rgb + 3 * k, c->rgb + 3 * q, 3 * sizeof(float));
            }
        }
        int iters = i == top ? 16 : (i == 0 ? 4 : 7);
        for (int it = 0; it < iters; it++) {
            nnf_refresh(l);
            nnf_pass(l, 0); nnf_pass(l, 1);
            vote(l, tmp);
        }
        nnf_refresh(l);
    }

    /* Full-resolution pass: copy real pixels along the found offsets, so texture stays sharp. */
    {
        Level *l = &lv[0];
        membrane(l, tmp);
        for (int y = 0; y < rh; y++) for (int x = 0; x < rw; x++) {
            size_t k = (size_t)(y0 + y) * W + x0 + x;
            if (hole[k] <= 127) continue;
            float u = (x + .5f) / fx - .5f, v = (y + .5f) / fy - .5f;
            int iu = (int)floorf(u), iv = (int)floorf(v);
            float s[3] = {0, 0, 0}, ws = 0, m[3] = {0, 0, 0};
            for (int j = 0; j < 2; j++) for (int i = 0; i < 2; i++) {
                int lx = clampi(iu + i, 0, l->w - 1), ly = clampi(iv + j, 0, l->h - 1), q = ly * l->w + lx;
                float b = (i ? u - iu : 1 - (u - iu)) * (j ? v - iv : 1 - (v - iv)), wt = b + 1e-4f;
                for (int c = 0; c < 3; c++) m[c] += b * tmp[3 * q + c];
                if (!l->tgt[q]) continue;
                int sx = clampi(x + (int)lroundf((l->nx[q] - lx) * fx), 0, rw - 1);
                int sy = clampi(y + (int)lroundf((l->ny[q] - ly) * fy), 0, rh - 1);
                size_t p = (size_t)(y0 + sy) * W + x0 + sx;
                if (hole[p] > 127) continue;
                for (int c = 0; c < 3; c++) s[c] += wt * rgba[4 * p + c];
                ws += wt;
            }
            int q = clampi((int)(y / fy), 0, l->h - 1) * l->w + clampi((int)(x / fx), 0, l->w - 1);
            for (int c = 0; c < 3; c++) {
                float val = ws > 0 ? s[c] / ws : l->rgb[3 * q + c];
                rgba[4 * k + c] = (uint8_t)clampi((int)(val + m[c] + .5f), 0, 255);
            }
            rgba[4 * k + 3] = 255;
        }
    }
    rc = 0;
done:
    free(tmp);
    for (int i = 0; i < MAX_LEVELS; i++) { level_free(&lv[i]); free(blk[i]); }
    return rc;
}
