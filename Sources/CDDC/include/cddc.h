#pragma once
#include <CoreFoundation/CoreFoundation.h>
#include <stdbool.h>
#include <stdint.h>

/// Finds the external display whose EDID matches; returns a retained service, or NULL.
CFTypeRef _Nullable ddc_open(uint16_t vendor, uint16_t product) CF_RETURNS_RETAINED;
/// Reads a VCP feature. Returns false if the monitor gives no valid answer.
bool ddc_get(CFTypeRef _Nonnull service, uint8_t code, uint16_t *_Nonnull current, uint16_t *_Nonnull maximum);
/// Sends a VCP feature write. DDC has no acknowledgement: read back to know if it was applied.
bool ddc_set(CFTypeRef _Nonnull service, uint8_t code, uint16_t value);
