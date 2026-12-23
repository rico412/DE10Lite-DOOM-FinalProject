// Self-checking testbench for hex_status_display.  Run: tools\test_verilog.ps1
// Prints "PASS" or one "FAIL" line per wrong value.
`timescale 1ns / 1ps

module hex_status_display_tb;
    reg         clk = 1'b0;
    reg         rst = 1'b1;
    reg  [1:0]  status = 2'd0;
    reg         status_write = 1'b0;
    reg         load_activity = 1'b0;
    wire [47:0] segments;

    // expected words, written out as pad values (HEX5 first, active low)
    localparam [47:0] READY_TEXT = 48'hAF_86_88_A1_91_FF;   // rEAdy
    localparam [47:0] LOAD_TEXT  = 48'hC7_C0_88_A1_FF_FF;   // LOAd
    localparam [47:0] RUN_TEXT   = 48'hAF_E3_AB_FF_FF_FF;   // run
    localparam [47:0] ERR_TEXT   = 48'h86_AF_AF_FF_FF_FF;   // Err

    integer failures = 0;

    hex_status_display dut (
        .clk(clk), .rst(rst), .status(status), .status_write(status_write),
        .load_activity(load_activity), .segments(segments));

    always #5 clk = ~clk;

    // inputs change on the falling edge, so the module sees them stable at the next rising edge
    task write_status(input [1:0] value);
        begin
            @(negedge clk) status = value; status_write = 1'b1;
            @(negedge clk) status_write = 1'b0;
        end
    endtask

    task load_pulse;
        begin
            @(negedge clk) load_activity = 1'b1;
            @(negedge clk) load_activity = 1'b0;
        end
    endtask

    task expect_text(input [47:0] expected, input [255:0] step);
        begin
            repeat (3) @(negedge clk);
            if (segments !== expected) begin
                failures = failures + 1;
                $display("FAIL %0s: segments=%h expected=%h", step, segments, expected);
            end
        end
    endtask

    initial begin
        repeat (3) @(negedge clk);
        rst = 1'b0;
        expect_text(READY_TEXT, "after reset");

        load_pulse;
        expect_text(LOAD_TEXT, "first loader write");
        expect_text(LOAD_TEXT, "loader idle between writes");

        write_status(2'd2);
        expect_text(RUN_TEXT, "firmware started");

        load_pulse;
        expect_text(RUN_TEXT, "loader write while running");

        write_status(2'd3);
        expect_text(ERR_TEXT, "firmware error");

        write_status(2'd0);
        expect_text(READY_TEXT, "back to ready, old load forgotten");

        load_pulse;
        expect_text(LOAD_TEXT, "second load");
        write_status(2'd0);
        expect_text(READY_TEXT, "status write clears loading");

        write_status(2'd1);
        expect_text(LOAD_TEXT, "software selects loading");

        load_pulse;
        @(negedge clk) rst = 1'b1; status = 2'd0;
        @(negedge clk) rst = 1'b0;
        expect_text(READY_TEXT, "reset clears loading");

        if (failures == 0) $display("PASS");
        else $display("%0d checks failed", failures);
        $finish;
    end
endmodule
