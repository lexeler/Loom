#ifndef LOOM_CLOCK_H
#define LOOM_CLOCK_H

#include "loom_bridge.h"

uint64_t loom_clock_timeline_new(void);
bool loom_clock_timeline_free(uint64_t handle);
uint32_t loom_clock_timeline_step(uint64_t handle, const uint64_t *_Nonnull input, size_t count, uint64_t *_Nonnull output, size_t length);

#endif
