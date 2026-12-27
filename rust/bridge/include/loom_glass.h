#ifndef LOOM_GLASS_H
#define LOOM_GLASS_H

#include "loom_bridge.h"

LoomBridgeAnswer loom_glass_program(const uint64_t *_Nonnull words, size_t count,
                                    const uint8_t *_Nonnull pixels, size_t length);

#endif
