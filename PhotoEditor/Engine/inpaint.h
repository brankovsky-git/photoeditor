#ifndef PE_INPAINT_H
#define PE_INPAINT_H
#include <stdint.h>

/// Content-aware fill (multi-scale PatchMatch), fully on device.
/// rgba  – tightly packed RGBA8 image, edited in place.
/// hole  – w*h bytes, >127 marks pixels to replace.
/// avoid – optional w*h bytes, >127 marks pixels that must not be used as a source.
/// Returns 0 on success, 1 when there is nothing to remove, 2 when there is no usable source, 3 on out-of-memory.
int pe_inpaint(uint8_t *rgba, int w, int h, const uint8_t *hole, const uint8_t *avoid);

#endif
