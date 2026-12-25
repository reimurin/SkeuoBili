/*
 * ios6_compat.c - C compatibility shim for running modern Rust std + pure-Rust
 * TLS/crypto on iOS 6.0-6.1.6 (ARMv7 Cortex-A9).
 */

#include <errno.h>
#include <mach/mach_time.h>
#include <stdint.h>
#include <stdlib.h>
#include <sys/time.h>
#include <time.h>

#ifndef CLOCK_REALTIME
#define CLOCK_REALTIME 0
#endif
#ifndef CLOCK_MONOTONIC
#define CLOCK_MONOTONIC 6
#endif

int clock_gettime(int clk_id, struct timespec *tp) {
    if (!tp) {
        errno = EINVAL;
        return -1;
    }
    if (clk_id == CLOCK_MONOTONIC) {
        static mach_timebase_info_data_t info = {0, 0};
        if (info.denom == 0) {
            mach_timebase_info(&info);
        }
        uint64_t ticks = mach_absolute_time();
        uint64_t nanos = (ticks * info.numer) / info.denom;
        tp->tv_sec = (time_t)(nanos / 1000000000ULL);
        tp->tv_nsec = (long)(nanos % 1000000000ULL);
        return 0;
    }
    struct timeval tv;
    if (gettimeofday(&tv, NULL) != 0) {
        return -1;
    }
    tp->tv_sec = tv.tv_sec;
    tp->tv_nsec = (long)tv.tv_usec * 1000L;
    return 0;
}

int getentropy(void *buf, size_t buflen) {
    if (!buf || buflen > 256) {
        errno = EIO;
        return -1;
    }
    arc4random_buf(buf, buflen);
    return 0;
}

int CCRandomGenerateBytes(void *bytes, size_t count) {
    if (!bytes) {
        return -4300;
    }
    arc4random_buf(bytes, count);
    return 0;
}
