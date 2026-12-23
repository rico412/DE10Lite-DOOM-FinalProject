"""DE10-Lite board inputs for the CPU: KEY, SW, LEDR and a bit-banged SPI port to the ADXL345.

CSR interface (docs/reference/de10lite-io.md section 3); the module is registered as "input" so the registers are
input_keys / input_switches / input_leds / input_gsensor_out / input_gsensor_in / input_hex_status.  Same module for the board and the L3 simulation:
only the signals differ (board: platform pads; sim: hw/soc.py connects sim/litex/models/sim_inputs.v and adxl345.v).

  input_keys      RO [1:0]  KEY1,KEY0 pin level (0 = pressed), two-flop synchronised
  input_switches  RO [9:0]  SW9..SW0 pin level (1 = up), two-flop synchronised
  input_leds      RW [9:0]  LEDR, reset 0
  input_gsensor_out    RW [2:0]  [0] SCLK [1] CS_N [2] SDI, reset 0b011 (SPI mode 3 idle)
  input_gsensor_in     RO [2:0]  [0] SDO [1] INT1 [2] INT2, two-flop synchronised

External lab board (4x4 keypad, two 8x8 LED dot matrices sharing the row lines):
  input_keypad_rows   RW [3:0]  keypad row drive, reset 0xF (software scans by pulling one row low)
  input_keypad_cols   RO [3:0]  keypad column pin level (0 = the key in a driven row is pressed), two-flop synchronised
  input_matrix0_rows_0_3 / _4_7, input_matrix1_rows_0_3 / _4_7  RW 32 bit: one byte per row, bit = column, 1 = lit.
                            Gateware scans the rows (~1 kHz per picture); row outputs active low, columns active high.

Seven-segment displays HEX5..HEX0 show the system status as a word (hw/verilog/hex_status_display.v):
  input_hex_status    RW [1:0]  0 ready (reset), 1 loading, 2 running, 3 error.  Gateware also shows "loading" when
                            load_activity is seen while the value is 0.
"""
from migen import Signal, Cat, Mux, Instance, ClockSignal, ResetSignal
from migen.genlib.cdc import MultiReg
from litex.gen import LiteXModule
from litex.soc.interconnect.csr import CSRStatus, CSRStorage


class BoardInput(LiteXModule):
    def __init__(self):
        # pin-side signals (the SoC connects them to pads or to simulation models)
        self.pin_keys = Signal(2, reset=0b11)
        self.pin_switches = Signal(10)
        self.pin_leds = Signal(10)
        self.pin_gsensor_sclk = Signal(reset=1)
        self.pin_gsensor_cs_n = Signal(reset=1)
        self.pin_gsensor_sdi = Signal()
        self.pin_gsensor_sdo = Signal()
        self.pin_gsensor_int = Signal(2)

        self.pin_keypad_rows = Signal(4, reset=0b1111)
        self.pin_keypad_cols = Signal(4, reset=0b1111)
        self.pin_matrix_rows = Signal(8, reset=0xFF)
        self.pin_matrix0_cols = Signal(8)
        self.pin_matrix1_cols = Signal(8)

        self.pin_hex = Signal(48, reset=2**48 - 1)      # HEX5..HEX0, 8 bits each, active low
        self.load_activity = Signal()                   # the SoC drives it from the JTAG loader

        self.keys = CSRStatus(2, description="KEY1,KEY0 pin level, 0 = pressed")
        self.switches = CSRStatus(10, description="SW9..SW0 pin level, 1 = up")
        self.leds = CSRStorage(10, reset=0, description="LEDR9..LEDR0")
        self.gsensor_out = CSRStorage(3, reset=0b011, description="[0] SCLK [1] CS_N [2] SDI (bit-banged ADXL345 SPI)")
        self.gsensor_in = CSRStatus(3, description="[0] SDO [1] INT1 [2] INT2")

        self.keypad_rows = CSRStorage(4, reset=0b1111, description="keypad row drive")
        self.keypad_cols = CSRStatus(4, description="keypad column pin level, 0 = pressed")
        self.matrix0_rows_0_3 = CSRStorage(32, description="dot matrix 0, rows 3..0")
        self.matrix0_rows_4_7 = CSRStorage(32, description="dot matrix 0, rows 7..4")
        self.matrix1_rows_0_3 = CSRStorage(32, description="dot matrix 1, rows 3..0")
        self.matrix1_rows_4_7 = CSRStorage(32, description="dot matrix 1, rows 7..4")
        self.hex_status = CSRStorage(2, reset=0, description="0 ready, 1 loading, 2 running, 3 error")
        self.specials += Instance("hex_status_display",
            i_clk=ClockSignal("sys"), i_rst=ResetSignal("sys"), i_status=self.hex_status.storage,
            i_status_write=self.hex_status.re, i_load_activity=self.load_activity, o_segments=self.pin_hex)

        # Dot-matrix row scan: 2^13 sys cycles per row; columns blank for the first 64 cycles (no ghosting).
        scan_counter = Signal(16)
        scan_row = scan_counter[13:16]
        columns_on = Signal()
        matrix0_pixels = Cat(self.matrix0_rows_0_3.storage, self.matrix0_rows_4_7.storage)
        matrix1_pixels = Cat(self.matrix1_rows_0_3.storage, self.matrix1_rows_4_7.storage)
        self.sync += [
            scan_counter.eq(scan_counter + 1),
            self.pin_matrix_rows.eq(~(1 << scan_row)),
            self.pin_matrix0_cols.eq(Mux(columns_on, matrix0_pixels >> Cat(Signal(3), scan_row), 0)),
            self.pin_matrix1_cols.eq(Mux(columns_on, matrix1_pixels >> Cat(Signal(3), scan_row), 0)),
        ]
        self.comb += columns_on.eq(scan_counter[6:13] != 0)

        keypad_cols_synced = Signal(4, reset=0b1111)
        self.specials += MultiReg(self.pin_keypad_cols, keypad_cols_synced, "sys")
        self.comb += [self.pin_keypad_rows.eq(self.keypad_rows.storage), self.keypad_cols.status.eq(keypad_cols_synced)]

        keys_synced = Signal(2, reset=0b11)
        switches_synced = Signal(10)
        gsensor_synced = Signal(3)
        self.specials += [
            MultiReg(self.pin_keys, keys_synced, "sys"),
            MultiReg(self.pin_switches, switches_synced, "sys"),
            MultiReg(Cat(self.pin_gsensor_sdo, self.pin_gsensor_int), gsensor_synced, "sys"),
        ]
        self.comb += [
            self.keys.status.eq(keys_synced),
            self.switches.status.eq(switches_synced),
            self.gsensor_in.status.eq(gsensor_synced),
            self.pin_leds.eq(self.leds.storage),
            self.pin_gsensor_sclk.eq(self.gsensor_out.storage[0]),
            self.pin_gsensor_cs_n.eq(self.gsensor_out.storage[1]),
            self.pin_gsensor_sdi.eq(self.gsensor_out.storage[2]),
        ]
