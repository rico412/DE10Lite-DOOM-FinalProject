# Extra timing reports for the DE10-Lite DOOM SoC (run by hw/build_quartus.ps1 via quartus_sta -t).
# Slow 1200mV 85C model; results written to output_files/extra_*.rpt.
project_open [lindex $quartus(args) 0]
create_timing_netlist -model slow
read_sdc
update_timing_netlist
file mkdir output_files

# ---- Assertions: every pattern used by the SDC clock groups / exceptions must hit exactly the expected clocks.
# sys_pll / vga_pll are fixed instance names set in hw/soc.py (NamedMax10PLL).
set check_fail 0
proc expect_clocks {desc pattern n} {
    global check_fail
    set k [get_collection_size [get_clocks -nowarn $pattern]]
    if {$k != $n} {
        post_message -type error "SDC check FAILED: $desc  pattern {$pattern} matches $k clock(s), expected $n"
        set check_fail 1
    } else {
        post_message -type info "SDC check ok: $desc  pattern {$pattern} -> $k"
    }
}
expect_clocks "sys clock (clk[0])"       {*sys_pll|*clk[0]}   1
expect_clocks "sdram clock (clk[1])"     {*sys_pll|*clk[1]}   1
expect_clocks "vga clock"                {*vga_pll|*clk[0]}   1
expect_clocks "clk50"                    {clk50}              1
expect_clocks "sdram_clk_pin"            {sdram_clk_pin}      1
expect_clocks "all clocks (no strays)"   {*}                  5
if {$check_fail} {
    delete_timing_netlist
    project_close
    qexit -error
}
report_clocks -file output_files/extra_clocks.rpt
report_clock_transfers -file output_files/extra_clock_transfers.rpt
report_clock_fmax_summary -file output_files/extra_fmax.rpt
report_timing -setup -npaths 3 -detail full_path -file output_files/extra_setup_paths.rpt
report_timing -hold -npaths 1 -detail full_path -file output_files/extra_hold_paths.rpt
report_ucp -summary -file output_files/extra_ucp.rpt
report_exceptions -file output_files/extra_exceptions.rpt

# Worst register-to-register paths inside each PLL domain (sys = sys_pll, vga = vga_pll).
set sysclk [get_clocks {*sys_pll|*clk[0]}]
set vgaclk [get_clocks {*vga_pll|*clk[0]}]
report_timing -setup -from_clock $sysclk -to_clock $sysclk -npaths 3 -detail full_path -file output_files/extra_sys_setup.rpt
report_timing -hold  -from_clock $sysclk -to_clock $sysclk -npaths 1 -detail full_path -file output_files/extra_sys_hold.rpt
report_timing -setup -from_clock $vgaclk -to_clock $vgaclk -npaths 1 -detail full_path -file output_files/extra_vga_setup.rpt
report_timing -setup -from_clock $sysclk -to_clock $vgaclk -npaths 1 -file output_files/extra_cdc_sys_to_vga.rpt

# ---- SDRAM I/O timing (constraints live in the project SDC, written by hw/soc.py) ----------------
report_timing -setup -to_clock sdram_clk_pin -npaths 1 -detail full_path -file output_files/extra_sdram_out_setup.rpt
report_timing -hold  -to_clock sdram_clk_pin -npaths 1 -detail full_path -file output_files/extra_sdram_out_hold.rpt
report_timing -setup -from [get_ports {sdram_dq*}] -npaths 1 -detail full_path -file output_files/extra_sdram_in_setup.rpt
report_timing -hold  -from [get_ports {sdram_dq*}] -npaths 1 -detail full_path -file output_files/extra_sdram_in_hold.rpt
delete_timing_netlist
project_close
