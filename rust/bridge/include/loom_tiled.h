#ifndef LOOM_TILED_H
#define LOOM_TILED_H

#include "loom_bridge.h"

LoomBridgeAnswer loom_tiled_read(const uint8_t *_Nonnull map, size_t length, const uint8_t *_Nonnull resources, size_t count);

#endif
