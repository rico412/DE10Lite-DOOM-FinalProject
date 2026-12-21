#!/usr/bin/env python3
"""L3 launcher: hw/soc.py --sim plus a simulation-only probe (no change to hw/).

  soc_l3.py --sim [litex_sim options]      (same arguments as hw/soc.py --sim)

Adds to the generated litex_sim SoC (Verilog $display / $finish, printed by Verilator on stdout):
  L3 START cyc=<n>                      first instruction fetch from fw_base (BIOS -> firmware jump)
  L3 FRAME <n> cyc=<c> since_start=<c>  firmware write of frame number n to ctrl_scratch (see sw/fw/de10_fw.h)
  L3 EXIT <code> cyc=<c>                firmware write of 0xD0E00000|code
  L3 STOP cyc=<c>                       $finish, <L3_STOP_AFTER> sys_clk cycles after frame L3_STOP_FRAME
Environment (read at generation time): L3_VGA_DMA_OFF=1 keeps the VGA frame DMA in reset (experiment: SDRAM time without
scan-out contention; the screen stays black), L3_STOP_FRAME (default 5; 0 = never stop), L3_STOP_AFTER (default 1000000).
cyc is the sys_clk cycle counter since reset.  The stop delay lets the VGA scan out the finished frame:
a VGA frame is 800x525 = 420000 pixel clocks (sim pixel clock = sys_clk), so 1e6 cycles guarantees at least one
complete scan-out that started after the firmware flushed the framebuffer.
"""
import importlib.util
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))


def load_soc():
    spec = importlib.util.spec_from_file_location("de10_soc", os.path.join(ROOT, "hw", "soc.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def main():
    argv = sys.argv[1:]
    if not argv or argv[0] != "--sim":
        print(__doc__)
        return 2
    soc = load_soc()
    memmap = soc.load_memmap()
    fw_base = int(__import__("json").load(open(soc.MEMMAP, encoding="utf-8"))["fw_base"], 0)
    stop_frame = int(os.environ.get("L3_STOP_FRAME", "5"))
    stop_after = int(os.environ.get("L3_STOP_AFTER", "1000000"))

    import litex.tools.litex_sim as litex_sim
    from litex.gen import Signal, If, Display, Finish

    exit_base = 0xD0E00000
    if os.environ.get("L3_VGA_DMA_OFF") == "1":
        import inspect, textwrap
        from litedram.frontend import dma as ldma
        src = textwrap.dedent(inspect.getsource(ldma.LiteDRAMDMAReader.add_csr))
        assert "fsm.reset.eq(~self._enable.storage)" in src
        src = src.replace("fsm.reset.eq(~self._enable.storage)", "fsm.reset.eq(1)")
        namespace = dict(vars(ldma))
        exec(src, namespace)
        ldma.LiteDRAMDMAReader.add_csr = namespace["add_csr"]
        print("[l3] VGA DMA held in reset (L3_VGA_DMA_OFF=1)")

    orig_init = litex_sim.SimSoC.__init__

    def init(self, *a, **kw):
        orig_init(self, *a, **kw)
        cyc = Signal(64)
        started = Signal()
        start_cyc = Signal(64)
        scratch_written = Signal()
        frame_number = Signal(32)
        stop_counter = Signal(32)
        stopping = Signal()
        code = Signal(8)
        cycles_since_start = Signal(64)
        self.comb += [code.eq(self.ctrl._scratch.storage[0:8]), cycles_since_start.eq(cyc - start_cyc)]
        self.sync += cyc.eq(cyc + 1)
        instruction_bus = self.cpu.ibus
        self.sync += [
            If(~started & instruction_bus.cyc & instruction_bus.stb & (instruction_bus.adr == (fw_base >> 2)),
               started.eq(1),
               start_cyc.eq(cyc),
               Display("L3 START cyc=%0d", cyc)),
            scratch_written.eq(self.ctrl._scratch.re),
            If(scratch_written,
               frame_number.eq(self.ctrl._scratch.storage),
               If(self.ctrl._scratch.storage >= exit_base,
                  Display("L3 EXIT %0d cyc=%0d", code, cyc)
               ).Else(
                  Display("L3 FRAME %0d cyc=%0d since_start=%0d", self.ctrl._scratch.storage, cyc, cycles_since_start)
               ),
               *([If(self.ctrl._scratch.storage == stop_frame, stopping.eq(1))] if stop_frame else [])),
            If(stopping,
               stop_counter.eq(stop_counter + 1),
               If(stop_counter == stop_after,
                  Display("L3 STOP cyc=%0d", cyc),
                  Finish())),
        ]

    litex_sim.SimSoC.__init__ = init
    sys.argv = [sys.argv[0], "--sim"] + argv[1:]
    soc.run_sim(argv[1:])
    return 0


if __name__ == "__main__":
    sys.exit(main())
