#pragma once
#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

int32_t ds_scroll_delta(const uint8_t *previous, const uint8_t *current,
                        size_t len, size_t width, size_t height);
bool ds_cover(uint8_t *rgba, size_t len, size_t stride,
              size_t x, size_t y, size_t width, size_t height);
