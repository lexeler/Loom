#ifndef LOOM_SVG_H
#define LOOM_SVG_H

#include "loom_bridge.h"

LoomBridgeAnswer loom_svg_compile(const uint8_t *_Nonnull source, size_t length, const uint64_t *_Nonnull limits, size_t count);

#endif
