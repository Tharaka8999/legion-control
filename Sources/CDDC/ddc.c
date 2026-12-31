// DDC/CI over the Apple Silicon display coprocessor.
#include "cddc.h"
#include <IOKit/IOKitLib.h>
#include <string.h>
#include <unistd.h>

// Undocumented IOKit functions; the only route to DDC/CI on Apple Silicon.
extern CFTypeRef IOAVServiceCreateWithService(CFAllocatorRef, io_service_t);
extern IOReturn IOAVServiceCopyEDID(CFTypeRef, CFDataRef *);
extern IOReturn IOAVServiceReadI2C(CFTypeRef, uint32_t, uint32_t, void *, uint32_t);
extern IOReturn IOAVServiceWriteI2C(CFTypeRef, uint32_t, uint32_t, void *, uint32_t);

enum { kChip = 0x37, kHost = 0x51, kGapMicros = 50000,
    // Measured on the 34W-2c: with 55 ms or less after a write, it often ignores the next one.
    kAfterWriteMicros = 100000 };

CFTypeRef ddc_open(uint16_t vendor, uint16_t product) {
    io_iterator_t it = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("DCPAVServiceProxy"), &it)) return NULL;
    CFTypeRef found = NULL;
    io_service_t entry;
    while ((entry = IOIteratorNext(it))) {
        CFTypeRef loc = found ? NULL : IORegistryEntryCreateCFProperty(entry, CFSTR("Location"), NULL, 0);
        if (loc && CFEqual(loc, CFSTR("External"))) {
            CFTypeRef s = IOAVServiceCreateWithService(NULL, entry);
            CFDataRef edid = NULL;
            if (s && !IOAVServiceCopyEDID(s, &edid) && edid && CFDataGetLength(edid) >= 128) {
                const uint8_t *p = CFDataGetBytePtr(edid);
                if (((p[8] << 8) | p[9]) == vendor && ((p[11] << 8) | p[10]) == product) found = CFRetain(s);
            }
            if (edid) CFRelease(edid);
            if (s) CFRelease(s);
        }
        if (loc) CFRelease(loc);
        IOObjectRelease(entry);
    }
    IOObjectRelease(it);
    return found;
}

static bool send(CFTypeRef s, const uint8_t *payload, uint8_t n) {
    uint8_t b[8] = {0x80 | n};
    memcpy(b + 1, payload, n);
    uint8_t sum = (kChip << 1) ^ kHost;
    for (int i = 0; i <= n; i++) sum ^= b[i];
    b[n + 1] = sum;
    return IOAVServiceWriteI2C(s, kChip, kHost, b, n + 2) == kIOReturnSuccess;
}

bool ddc_get(CFTypeRef s, uint8_t code, uint16_t *cur, uint16_t *max) {
    for (int attempt = 0; attempt < 5; attempt++) {
        uint8_t q[2] = {0x01, code}, r[11] = {0};
        bool ok = send(s, q, 2);
        usleep(kGapMicros);
        if (ok && IOAVServiceReadI2C(s, kChip, 0, r, sizeof r) == kIOReturnSuccess) {
            uint8_t sum = 0x50;
            for (int i = 0; i < 10; i++) sum ^= r[i];
            // DDC/CI asks for a pause between a reply and the next command.
            usleep(kGapMicros);
            if (sum == r[10] && r[1] == 0x88 && r[2] == 0x02 && r[4] == code) {
                if (r[3]) return false; // the monitor says "unsupported"
                *max = (r[6] << 8) | r[7];
                *cur = (r[8] << 8) | r[9];
                return true;
            }
        }
        usleep(kGapMicros);
    }
    return false;
}

bool ddc_set(CFTypeRef s, uint8_t code, uint16_t value) {
    uint8_t p[4] = {0x03, code, value >> 8, value & 0xFF};
    bool ok = send(s, p, 4);
    usleep(kAfterWriteMicros);
    return ok;
}
