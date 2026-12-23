/* de10_input.h - DE10-Lite board input layer: KEY, SW, ADXL345 tilt -> DOOM key events.
 *
 * Interface: docs/reference/de10lite-io.md.  CSR_INPUT_* come from the generated memmap.h.
 * Hardware access goes through DE10_INPUT_RD32/WR32 so a host test can substitute fake registers.
 *
 * Use (wired in sw/port/fw_main.c):
 *   DG_Init():       de10_input_init(DG_GetTicksMs());
 *   DG_GetKey():     de10_input_poll(DG_GetTicksMs());  return de10_input_get_key(pressed, key);
 *   DG_DrawFrame():  de10_input_frame();                (one ADXL345 read per frame)
 */
#ifndef DE10_INPUT_H
#define DE10_INPUT_H

#include <stdint.h>

/* ---- CSR map: generated into memmap.h from the LiteX csr.json (tools/gen_memmap.py, hw/board_input.py) ---- */
#include "memmap.h"
#ifndef CSR_INPUT_KEYS
#error "memmap.h lacks CSR_INPUT_*: build the SoC once (hw/soc.py --sim or --board) to refresh config/memmap.json"
#endif
/* CSR_INPUT_KEYS      RO [1:0] KEY1,KEY0 pin level (0 = pressed)
 * CSR_INPUT_SWITCHES  RO [9:0] SW9..SW0 pin level (1 = up)
 * CSR_INPUT_LEDS      RW [9:0] LEDR
 * CSR_INPUT_GSENSOR_OUT    RW [0] SCLK [1] CS_N [2] SDI; reset 0b011
 * CSR_INPUT_GSENSOR_IN     RO [0] SDO [1] INT1 [2] INT2 */

#define DE10_GSENSOR_SCLK   0x1u
#define DE10_GSENSOR_CS_N   0x2u
#define DE10_GSENSOR_SDI    0x4u

/* ---- tunables ------------------------------------------------------------------------ */
#ifndef DE10_DEBOUNCE_MS
#define DE10_DEBOUNCE_MS   20u   /* a pin must hold a new level this long before it is accepted */
#endif
#ifndef DE10_TILT_ON
#define DE10_TILT_ON       77    /* |LSB| (256 LSB/g) to start a direction: ~17.5 deg */
#endif
#ifndef DE10_TILT_OFF
#define DE10_TILT_OFF      51    /* |LSB| below which a direction is released: ~11.5 deg */
#endif
#ifndef DE10_TILT_X_SIGN
#define DE10_TILT_X_SIGN   (-1)  /* positive X = left (calibrated on the board: +1 was reversed). */
#endif
#ifndef DE10_TILT_Y_SIGN
#define DE10_TILT_Y_SIGN   (-1)  /* negative Y = forward (calibrated on the board: +1 was reversed). */
#endif

/* ---- ADXL345 -------------------------------------------------------------------------- */
#define ADXL345_DEVID        0x00
#define ADXL345_DEVID_VALUE  0xE5
#define ADXL345_BW_RATE      0x2C
#define ADXL345_POWER_CTL    0x2D
#define ADXL345_DATA_FORMAT  0x31
#define ADXL345_DATAX0       0x32

/* ---- hardware access hooks ------------------------------------------------------------ */
#ifndef DE10_INPUT_RD32
#define DE10_INPUT_RD32(a)     (*(volatile uint32_t *)(uintptr_t)(a))
#endif
#ifndef DE10_INPUT_WR32
#define DE10_INPUT_WR32(a, v)  (*(volatile uint32_t *)(uintptr_t)(a) = (uint32_t)(v))
#endif

/* ---- API ------------------------------------------------------------------------------ */

/* Reset state, resolve keymap.h names, initialize the ADXL345 (DEVID check, 4-wire SPI, +-2 g, measure).
 * Returns 1 when the ADXL345 answered with DEVID 0xE5 (tilt enabled), 0 otherwise (KEY/SW still work). */
int  de10_input_init(uint32_t now_ms);

/* Sample KEY/SW (cheap: two register reads), debounce, queue press/release events.  Call often. */
void de10_input_poll(uint32_t now_ms);

/* Read ADXL345 X/Y once, apply dead zone + hysteresis, queue direction key events.  Call once per frame. */
void de10_input_frame(void);

/* Pop one event; same contract as DG_GetKey (returns 1 and fills pressed/key, or 0 when empty). */
int  de10_input_get_key(int *pressed, unsigned char *key);

/* Debounced level of every input bit (KEY/SW, then keypad from bit 12), for the play recorder. */
uint32_t de10_input_bits(void);

/* Last tilt sample (signed LSB) and the direction state (-1, 0, +1) per axis, for tests and LEDs. */
void de10_input_tilt(int *x, int *y, int *x_direction, int *y_direction);

/* Number of events dropped because the queue was full. */
uint32_t de10_input_dropped(void);

#endif /* DE10_INPUT_H */
