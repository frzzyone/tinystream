#pragma once
#include <stdbool.h>
#include <stdint.h>

/// Start the engine, stopping any running one first. `data_dir` must be writable.
/// `share` uploads to other viewers while watching. Every program on the
/// device can reach the engine, so it serves only addresses that start with `/<key>/`: pass a new
/// random `key` each time. Blocks until the engine serves HTTP on 127.0.0.1, then returns its port;
/// returns 0 on failure.
uint16_t tinystream_start(const char *data_dir, bool share, const char *key);
