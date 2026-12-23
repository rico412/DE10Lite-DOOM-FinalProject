// Shows the system status as a word on HEX5..HEX0.
//
//   status  0 ready    "rEAdy "   reset value: waiting for the host to load the game
//           1 loading  "LOAd  "
//           2 running  "run   "
//           3 error    "Err   "
//
// The CPU is only polling while the JTAG loader writes SDRAM, so "loading" is detected here: any load_activity
// while the status is "ready" shows "LOAd" until software writes the status again.
//
// segments: 8 bits per digit, bits [7:0] = HEX0 ... [47:40] = HEX5.  In each digit bit 0..6 = segment a..g,
// bit 7 = decimal point.  DE10-Lite segments are active low (0 = lit).
module hex_status_display (
    input  wire        clk,
    input  wire        rst,
    input  wire [1:0]  status,
    input  wire        status_write,    // one-cycle pulse when software writes the status
    input  wire        load_activity,   // high while the loader is writing memory
    output reg  [47:0] segments
);
    localparam [1:0] READY = 2'd0, LOADING = 2'd1, RUNNING = 2'd2;

    //                               pgfedcba
    localparam [7:0] BLANK   = 8'b11111111;
    localparam [7:0] CHAR_A  = 8'b10001000;
    localparam [7:0] CHAR_D  = 8'b10100001;
    localparam [7:0] CHAR_E  = 8'b10000110;
    localparam [7:0] CHAR_L  = 8'b11000111;
    localparam [7:0] CHAR_N  = 8'b10101011;
    localparam [7:0] CHAR_O  = 8'b11000000;
    localparam [7:0] CHAR_R  = 8'b10101111;
    localparam [7:0] CHAR_U  = 8'b11100011;
    localparam [7:0] CHAR_Y  = 8'b10010001;

    reg load_seen;

    always @(posedge clk) begin
        if (rst || status_write)
            load_seen <= 1'b0;
        else if (load_activity && status == READY)
            load_seen <= 1'b1;
    end

    wire [1:0] shown = (status == READY && load_seen) ? LOADING : status;

    always @(posedge clk) begin
        case (shown)                  //    HEX5    HEX4    HEX3    HEX2    HEX1    HEX0
            READY:   segments <= {CHAR_R, CHAR_E, CHAR_A, CHAR_D, CHAR_Y, BLANK};
            LOADING: segments <= {CHAR_L, CHAR_O, CHAR_A, CHAR_D, BLANK,  BLANK};
            RUNNING: segments <= {CHAR_R, CHAR_U, CHAR_N, BLANK,  BLANK,  BLANK};
            default: segments <= {CHAR_E, CHAR_R, CHAR_R, BLANK,  BLANK,  BLANK};
        endcase
    end
endmodule
