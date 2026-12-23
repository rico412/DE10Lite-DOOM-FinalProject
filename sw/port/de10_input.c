/* de10_input.c - DE10-Lite board input layer (KEY, SW, ADXL345 tilt) -> DOOM key events.
 * See de10_input.h and docs/reference/de10lite-io.md.  Freestanding apart from stdint.h; keymap.h pulls
 * doomkeys.h only, so the same file builds for the firmware and for the host test.
 */
#include <stdint.h>
#include <stdio.h>
#include "de10_input.h"
#include "keymap.h"

#define INPUT_BIT_COUNT      28            /* bit0 = KEY0, bit1 = KEY1, bit2..11 = SW0..SW9, bit12..27 = keypad; 1 = active */
#define KEYPAD_FIRST_BIT    12            /* bit 12 + 4*row + col (lab board row/column lines) */
#define QUEUE_SIZE      64u           /* event queue, power of two */

typedef struct { uint8_t pressed; uint8_t key; } key_event_t;

static key_event_t      g_queue[QUEUE_SIZE];
static uint8_t   g_queue_head, g_queue_tail;                   /* free-running, masked on use */
static uint32_t  g_events_dropped;

static uint8_t   g_key_hold_counts[256];                        /* sources currently holding each DOOM key */
static uint8_t   g_doom_key_for_bit[INPUT_BIT_COUNT];                    /* DOOM key per input bit */

static uint32_t  g_debounced_bits;                           /* accepted (debounced) level per bit */
static uint32_t  g_pending_bits;                             /* bit set: raw differs from stable and is being timed */
static uint32_t  g_pending_since_ms[INPUT_BIT_COUNT];                    /* time the difference was first seen */

static int       g_sensor_found;
static int       g_tilt_x, g_tilt_y, g_x_direction, g_y_direction;

/* ---- event queue and per-key reference counting ---------------------------------------- */

static void queue_push(int pressed, uint8_t key)
{
    if ((uint8_t)(g_queue_head - g_queue_tail) >= QUEUE_SIZE) { g_events_dropped++; return; }
    g_queue[g_queue_head & (QUEUE_SIZE - 1u)].pressed = (uint8_t)pressed;
    g_queue[g_queue_head & (QUEUE_SIZE - 1u)].key = key;
    g_queue_head++;
}

static void key_down(uint8_t key)
{
    if (!key) return;
    if (g_key_hold_counts[key]++ == 0) queue_push(1, key);
}

static void key_up(uint8_t key)
{
    if (!key || g_key_hold_counts[key] == 0) return;
    if (--g_key_hold_counts[key] == 0) queue_push(0, key);
}

int de10_input_get_key(int *pressed, unsigned char *key)
{
    if (g_queue_tail == g_queue_head) return 0;
    *pressed = g_queue[g_queue_tail & (QUEUE_SIZE - 1u)].pressed;
    *key = g_queue[g_queue_tail & (QUEUE_SIZE - 1u)].key;
    g_queue_tail++;
    return 1;
}

uint32_t de10_input_dropped(void) { return g_events_dropped; }

/* ---- KEY / SW ------------------------------------------------------------------------- */

/* Scan the 4x4 keypad: one row low at a time; a pressed key pulls its column low. */
static uint32_t read_keypad(void)
{
    uint32_t bits = 0;
    int row;
    for (row = 0; row < 4; row++) {
        volatile int delay;
        DE10_INPUT_WR32(CSR_INPUT_KEYPAD_ROWS, 0xFu & ~(1u << row));
        for (delay = 0; delay < 64; delay++) { }                        /* the column lines rise through weak pull-ups */
        bits |= (~DE10_INPUT_RD32(CSR_INPUT_KEYPAD_COLS) & 0xFu) << (4 * row);
    }
    DE10_INPUT_WR32(CSR_INPUT_KEYPAD_ROWS, 0xFu);
    return bits;
}

static uint32_t read_raw_inputs(void)
{
    uint32_t keys = DE10_INPUT_RD32(CSR_INPUT_KEYS);       /* 0 = pressed */
    uint32_t switches   = DE10_INPUT_RD32(CSR_INPUT_SWITCHES);   /* 1 = up */
    return ((~keys) & 0x3u) | ((switches & 0x3FFu) << 2) | (read_keypad() << KEYPAD_FIRST_BIT);
}

static void apply_debounced_level(int bit, int level)
{
    /* console trace to check the keypad orientation on the board */
    if (level && bit >= KEYPAD_FIRST_BIT) printf("keypad: row %d col %d\n", (bit - KEYPAD_FIRST_BIT) / 4, (bit - KEYPAD_FIRST_BIT) % 4);
    if (level) { g_debounced_bits |= 1u << bit; key_down(g_doom_key_for_bit[bit]); }
    else       { g_debounced_bits &= ~(1u << bit); key_up(g_doom_key_for_bit[bit]); }
}

void de10_input_poll(uint32_t now_ms)
{
    uint32_t raw = read_raw_inputs();
    int i;
    for (i = 0; i < INPUT_BIT_COUNT; i++) {
        uint32_t bit_mask = 1u << i;
        if (((raw ^ g_debounced_bits) & bit_mask) == 0) { g_pending_bits &= ~bit_mask; continue; }
        if (!(g_pending_bits & bit_mask)) { g_pending_bits |= bit_mask; g_pending_since_ms[i] = now_ms; continue; }
        if ((uint32_t)(now_ms - g_pending_since_ms[i]) >= DE10_DEBOUNCE_MS) {
            g_pending_bits &= ~bit_mask;
            apply_debounced_level(i, (raw & bit_mask) != 0);
        }
    }
}

/* ---- ADXL345 over bit-banged SPI (mode 3: CPOL=1, CPHA=1; MSB first) -------------------- */

static void gsensor_write(uint32_t levels)
{
    volatile int delay;
    DE10_INPUT_WR32(CSR_INPUT_GSENSOR_OUT, levels);
    for (delay = 0; delay < 8; delay++) { }          /* half period >= 100 ns: back-to-back CSR writes are too fast for the chip */
}

static uint8_t spi_byte(uint8_t to_send)
{
    uint32_t received = 0;
    int i;
    for (i = 7; i >= 0; i--) {
        uint32_t sdi = ((to_send >> i) & 1u) ? DE10_GSENSOR_SDI : 0u;
        gsensor_write(sdi);                                       /* SCLK falling edge: slave shifts SDO out */
        received = (received << 1) | (DE10_INPUT_RD32(CSR_INPUT_GSENSOR_IN) & 1u);
        gsensor_write(sdi | DE10_GSENSOR_SCLK);                        /* SCLK rising edge: slave samples SDI */
    }
    return (uint8_t)received;
}

static void spi_begin(void) { gsensor_write(DE10_GSENSOR_SCLK); }                   /* CS_N low, clock idle high */
static void spi_end(void)   { gsensor_write(DE10_GSENSOR_SCLK | DE10_GSENSOR_CS_N); }

static uint8_t adxl_read(uint8_t reg)
{
    uint8_t value;
    spi_begin();
    spi_byte((uint8_t)(0x80u | (reg & 0x3Fu)));
    value = spi_byte(0);
    spi_end();
    return value;
}

static void adxl_write(uint8_t reg, uint8_t value)
{
    spi_begin();
    spi_byte((uint8_t)(reg & 0x3Fu));
    spi_byte(value);
    spi_end();
}

/* Reads DATAX0..DATAY1 (4 bytes, little endian two's complement). */
static void adxl_read_xy(int *x, int *y)
{
    uint8_t bytes[4];
    int i;
    spi_begin();
    spi_byte((uint8_t)(0xC0u | ADXL345_DATAX0));            /* read + multiple-byte */
    for (i = 0; i < 4; i++) bytes[i] = spi_byte(0);
    spi_end();
    *x = (int16_t)(uint16_t)(bytes[0] | (bytes[1] << 8));
    *y = (int16_t)(uint16_t)(bytes[2] | (bytes[3] << 8));
}

/* Dead zone + hysteresis: ON threshold to start, OFF threshold to stop; a swing past -ON flips directly. */
static int direction_from_tilt(int tilt, int direction)
{
    if (tilt >= DE10_TILT_ON) return 1;
    if (tilt <= -DE10_TILT_ON) return -1;
    if (direction > 0 && tilt > DE10_TILT_OFF) return 1;
    if (direction < 0 && tilt < -DE10_TILT_OFF) return -1;
    return 0;
}

static void update_axis_keys(int new_direction, int *direction, uint8_t negative_key, uint8_t positive_key)
{
    if (new_direction == *direction) return;
    if (*direction < 0) key_up(negative_key);                         /* release first, then press */
    if (*direction > 0) key_up(positive_key);
    if (new_direction < 0) key_down(negative_key);
    if (new_direction > 0) key_down(positive_key);
    *direction = new_direction;
}

void de10_input_frame(void)
{
    int x, y;
    if (!g_sensor_found) return;
    adxl_read_xy(&x, &y);
    x *= DE10_TILT_X_SIGN;
    y *= DE10_TILT_Y_SIGN;
    g_tilt_x = x; g_tilt_y = y;
    update_axis_keys(direction_from_tilt(x, g_x_direction), &g_x_direction, KEY_LEFTARROW, KEY_RIGHTARROW);
    update_axis_keys(direction_from_tilt(y, g_y_direction), &g_y_direction, KEY_DOWNARROW, KEY_UPARROW);
}

void de10_input_tilt(int *x, int *y, int *x_direction, int *y_direction)
{
    if (x) *x = g_tilt_x;
    if (y) *y = g_tilt_y;
    if (x_direction) *x_direction = g_x_direction;
    if (y_direction) *y_direction = g_y_direction;
}

/* ---- init ----------------------------------------------------------------------------- */

uint32_t de10_input_bits(void) { return g_debounced_bits; }

int de10_input_init(uint32_t now_ms)
{
    /* Keypad entries are in line order (row 0 col 0..3, row 1 ...).  As held on the board (checked by the user):
     * row line 0 is the bottom row and column line 0 is the rightmost column.  Layout seen by the player:
     *      strafe L   forward   strafe R   use
     *      left       back      right      fire
     *      fist       pistol    shotgun    run
     *      esc        enter     map        y                                                               */
    static const char *const names[INPUT_BIT_COUNT] = {
        "KEY0", "KEY1", "SW0", "SW1", "SW2", "SW3", "SW4", "SW5", "SW6", "SW7", "SW8", "SW9",
        "y",     "tab",     "enter", "esc",
        "shift", "3",       "2",     "1",
        "fire",  "right",   "down",  "left",
        "use",   "strafer", "up",    "strafel"
    };
    uint32_t raw;
    int i;

    g_queue_head = g_queue_tail = 0; g_events_dropped = 0;
    for (i = 0; i < 256; i++) g_key_hold_counts[i] = 0;
    g_debounced_bits = 0; g_pending_bits = 0;
    g_tilt_x = g_tilt_y = g_x_direction = g_y_direction = 0;
    for (i = 0; i < INPUT_BIT_COUNT; i++) g_doom_key_for_bit[i] = de10_key_from_name(names[i]);
    (void)now_ms;

    DE10_INPUT_WR32(CSR_INPUT_LEDS, 0);
    gsensor_write(DE10_GSENSOR_SCLK | DE10_GSENSOR_CS_N);

    /* Switches already up at boot count as held (level semantics); no debounce wait needed at power-up. */
    raw = read_raw_inputs();
    for (i = 0; i < INPUT_BIT_COUNT; i++)
        if (raw & (1u << i)) apply_debounced_level(i, 1);

    /* The chip keeps its registers while the board is powered, and the factory demo in flash leaves it in
     * 3-wire SPI (SDO silent).  A write works in both modes, so select 4-wire before the first read. */
    adxl_write(ADXL345_DATA_FORMAT, 0x08);                  /* FULL_RES, +-2 g, SPI bit 0 = 4-wire */
    g_sensor_found = (adxl_read(ADXL345_DEVID) == ADXL345_DEVID_VALUE);
    if (g_sensor_found) {
        adxl_write(ADXL345_BW_RATE, 0x0A);                  /* 100 Hz */
        adxl_write(ADXL345_POWER_CTL, 0x08);                /* Measure */
    }
    return g_sensor_found;
}
