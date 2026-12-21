/* de10_time.h - deterministic tick formula shared by L1 (PC) and L2 (rv32 firmware).
 *
 * With DE10_DETERMINISTIC=1, DG_GetTicksMs() returns de10_clock_ms() (based on de10_fixed_time_ms(frames)),
 * where `frames` is the number of DG_DrawFrame() calls completed so far.
 * Every frame advances 1000/35 ms with a fixed rounding rule: ceil(frames*1000/35).
 * Ceil (not floor) guarantees I_GetTime() == (ms*35)/1000 == frames exactly,
 * i.e. exactly one DOOM tic per presented frame, with no drift.
 * Only libc/stdint dependencies; valid for frames < 4,294,967 (uint32 range).
 */
#ifndef DE10_TIME_H
#define DE10_TIME_H

#include <stdint.h>

#define DE10_TICRATE 35u

static inline uint32_t de10_fixed_time_ms(uint32_t frames)
{
    return (frames * 1000u + (DE10_TICRATE - 1u)) / DE10_TICRATE;
}

/* Deterministic clock state.  Virtual time normally moves only with presented frames.
 * DOOM has a few wait loops that call DG_SleepMs() and expect time to pass without a frame
 * (the very first TryRunTics before any frame is drawn).  To keep those from hanging, a
 * second consecutive DG_SleepMs() with no frame in between adds one idle tic (one more
 * 1000/35 ms step).  A single sleep per frame (screen wipe) therefore does not move time.
 * Both the PC build and the firmware must use exactly these three functions. */
typedef struct {
    uint32_t frames;       /* DG_DrawFrame() calls completed */
    uint32_t idle_tics;    /* extra steps added by stalled sleeps */
    uint32_t idle_sleeps;  /* DG_SleepMs() calls since the last frame or idle tic */
} de10_clock_t;

static inline void de10_clock_on_frame(de10_clock_t *clock) { clock->frames++; clock->idle_sleeps = 0; }

static inline void de10_clock_on_sleep(de10_clock_t *clock)
{
    if (++clock->idle_sleeps >= 2u) { clock->idle_tics++; clock->idle_sleeps = 0; }
}

static inline uint32_t de10_clock_ms(const de10_clock_t *clock)
{
    return de10_fixed_time_ms(clock->frames + clock->idle_tics);
}

#endif /* DE10_TIME_H */
