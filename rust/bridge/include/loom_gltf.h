#pragma once

#include "loom_bridge.h"

LoomBridgeAnswer loom_gltf_read(const uint8_t *_Nullable model, size_t length, const uint64_t *_Nullable numbers, size_t count,
                                const uint8_t *_Nullable files, size_t files_length);
LoomBridgeAnswer loom_gltf_picture(uint64_t id, size_t index);
bool loom_gltf_floats(uint64_t id, size_t index, float *_Nonnull output, size_t length);
bool loom_gltf_indices(uint64_t id, size_t index, uint32_t *_Nonnull output, size_t length);
bool loom_gltf_joints(uint64_t id, size_t index, uint16_t *_Nonnull output, size_t length);
bool loom_gltf_colors(uint64_t id, size_t index, uint8_t *_Nonnull output, size_t length);
bool loom_gltf_range(uint64_t id, size_t offset, uint8_t *_Nonnull output, size_t length);
