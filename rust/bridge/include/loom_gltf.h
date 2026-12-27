#pragma once

#include "loom_bridge.h"

LoomBridgeAnswer loom_gltf_read(const uint8_t *_Nullable model, size_t length, const uint64_t *_Nullable numbers, size_t count,
                                const uint8_t *_Nullable files, size_t files_length);
LoomBridgeAnswer loom_gltf_picture(uint64_t id, size_t index);
