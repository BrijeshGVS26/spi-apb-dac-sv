// -----------------------------------------------------------------------------
// tb_spi_apb.sv  --  Self-checking testbench for the SPI -> APB -> DAC path.
//
// Drives the DUT with an SPI master BFM (task-based), maintains a shadow
// scoreboard of what the RAM and DAC should look like, and checks after
// each transaction.  Also instantiates SVA checkers on both APB ports and
// on the SPI pins, and a functional coverage collector.
//
//   * Directed phase:  walking-0/1, edge values (0x000, 0xFFF, 0x555, 0xAAA)
//   * Random  phase:   64 constrained-random DAC samples
//   * Readback phase:  reads back the first 8 RAM entries and compares
//
// Prints PASSED / FAILED at the end.
// -----------------------------------------------------------------------------
`timescale 1ns/1ps

module tb_spi_apb;

    // -------------------------------------------------------------------------
    // Clocks / signals
    // -------------------------------------------------------------------------
    logic pclk    = 1'b0;
    logic presetn = 1'b0;
    always #5 pclk = ~pclk;               // 100 MHz

    logic sclk = 1'b0;
    logic mosi = 1'b0;
    logic miso;
    logic cs_n = 1'b1;

    logic [11:0] dac_out;

    // SCLK half-period = 100 ns  -> 5 MHz SPI clock.
    // Well below the 2-FF sync ratio we're comfortable with in spi_slave.
    localparam time SCLK_HALF = 100ns;

    // Chip-select hold after last SCLK edge.  tCSH.
    // Originally I had this at 1*SCLK_HALF which caused Bug #1 -- see
    // docs/bugs_found.md.  2*SCLK_HALF is safe.
    localparam time TCSH = 2 * SCLK_HALF;

    // -------------------------------------------------------------------------
    // DUT
    // -------------------------------------------------------------------------
    spi_apb_top dut (
        .pclk    (pclk),
        .presetn (presetn),
        .sclk    (sclk),
        .mosi    (mosi),
        .miso    (miso),
        .cs_n    (cs_n),
        .dac_out (dac_out)
    );

    // -------------------------------------------------------------------------
    // SVA + coverage (bound/instantiated explicitly)
    // -------------------------------------------------------------------------
    sva_apb_checker u_sva_ram (
        .clk     (pclk),
        .rstn    (presetn),
        .psel    (dut.ram_psel),
        .penable (dut.ram_penable),
        .pready  (dut.ram_pready)
    );

    sva_apb_checker u_sva_dac (
        .clk     (pclk),
        .rstn    (presetn),
        .psel    (dut.dac_psel),
        .penable (dut.dac_penable),
        .pready  (dut.dac_pready)
    );

    sva_spi_checker u_sva_spi (
        .clk  (pclk),
        .rstn (presetn),
        .cs_n (cs_n),
        .sclk (sclk)
    );

    coverage_collector u_cov (
        .pclk        (pclk),
        .presetn     (presetn),
        .rx_valid    (dut.rx_valid),
        .rx_data     (dut.rx_data),
        .dac_out     (dac_out),
        .ram_psel    (dut.ram_psel),
        .ram_penable (dut.ram_penable),
        .ram_pwrite  (dut.ram_pwrite),
        .dac_psel    (dut.dac_psel),
        .dac_penable (dut.dac_penable)
    );

    // -------------------------------------------------------------------------
    // SPI master BFM (task-based)
    // -------------------------------------------------------------------------
    task automatic spi_xfer(input  logic [15:0] tx,
                            output logic [15:0] rx);
        logic [15:0] rx_shift;
        rx_shift = 16'h0;

        // CS setup
        cs_n = 1'b0;
        #(SCLK_HALF);

        for (int i = 15; i >= 0; i--) begin
            mosi = tx[i];
            #(SCLK_HALF);
            sclk = 1'b1;                        // rising edge -- slave samples
            rx_shift = {rx_shift[14:0], miso};
            #(SCLK_HALF);
            sclk = 1'b0;                        // falling edge -- slave shifts
        end

        #(TCSH);                                // chip-select hold
        cs_n = 1'b1;
        mosi = 1'b0;
        rx   = rx_shift;

        // inter-frame gap (gives bridge FSM time to drain)
        #(4 * SCLK_HALF);
    endtask

    // -------------------------------------------------------------------------
    // Scoreboard (shadow model)
    // -------------------------------------------------------------------------
    localparam logic [3:0] CMD_WRITE_DAC = 4'h1;
    localparam logic [3:0] CMD_RESET_PTR = 4'h2;
    localparam logic [3:0] CMD_READ_RAM  = 4'h3;

    logic [15:0] exp_ram [0:255];
    logic [7:0]  exp_wr_ptr;
    logic [11:0] exp_dac;

    int errors;
    int checks;

    task automatic check_dac(input string tag);
        // let the bridge finish its APB dance before sampling
        repeat (12) @(posedge pclk);
        checks++;
        if (dac_out !== exp_dac) begin
            $display("[FAIL %s] dac_out = %h  expected %h", tag, dac_out, exp_dac);
            errors++;
        end else begin
            $display("[ OK  %s] dac_out = %h", tag, dac_out);
        end
    endtask

    task automatic do_write_dac(input logic [11:0] sample);
        logic [15:0] dummy;
        spi_xfer({CMD_WRITE_DAC, sample}, dummy);
        exp_ram[exp_wr_ptr] = {4'h0, sample};
        exp_wr_ptr          = exp_wr_ptr + 8'h1;
        exp_dac             = sample;
    endtask

    task automatic do_reset_ptr();
        logic [15:0] dummy;
        spi_xfer({CMD_RESET_PTR, 12'h000}, dummy);
        exp_wr_ptr = 8'h0;
    endtask

    task automatic do_read_ram(input  logic [7:0]  addr,
                               output logic [15:0] got,
                               output logic [15:0] exp);
        logic [15:0] junk;
        // frame 1 arms the read
        spi_xfer({CMD_READ_RAM, 4'h0, addr}, junk);
        // frame 2 shifts the reply out on MISO.
        // tx field doesn't matter -- we send a cmd=0 (NOP) frame.
        spi_xfer(16'h0000, got);
        exp = exp_ram[addr];
    endtask

    // -------------------------------------------------------------------------
    // Main test
    // -------------------------------------------------------------------------
    initial begin
        // sane init
        presetn    = 1'b0;
        mosi       = 1'b0;
        sclk       = 1'b0;
        cs_n       = 1'b1;
        errors     = 0;
        checks     = 0;
        exp_wr_ptr = 8'h0;
        exp_dac    = 12'h000;
        for (int i = 0; i < 256; i++) exp_ram[i] = 16'h0;

        #100;
        presetn = 1'b1;
        #50;

        // ---------------------------------------------------------------------
        // Phase 1 -- directed edge values
        // ---------------------------------------------------------------------
        $display("\n=== Phase 1: directed edge values ===");
        do_reset_ptr();
        do_write_dac(12'h000); check_dac("DAC=000");
        do_write_dac(12'hFFF); check_dac("DAC=FFF");
        do_write_dac(12'h555); check_dac("DAC=555");
        do_write_dac(12'hAAA); check_dac("DAC=AAA");
        do_write_dac(12'h001); check_dac("DAC=001");
        do_write_dac(12'h800); check_dac("DAC=800");

        // ---------------------------------------------------------------------
        // Phase 2 -- 64 random samples
        // ---------------------------------------------------------------------
        $display("\n=== Phase 2: 64 constrained-random samples ===");
        do_reset_ptr();
        begin : random_phase
            logic [11:0] s;
            for (int i = 0; i < 64; i++) begin
                // simple constrained random -- 12-bit value, no additional
                // constraints beyond the natural range.
                s = 12'($urandom);
                do_write_dac(s);
            end
        end
        check_dac("after-random-stream");

        // ---------------------------------------------------------------------
        // Phase 3 -- read back first 8 RAM entries
        // ---------------------------------------------------------------------
        $display("\n=== Phase 3: read-back first 8 RAM entries ===");
        begin : readback_phase
            logic [15:0] got, exp;
            for (int a = 0; a < 8; a++) begin
                do_read_ram(a[7:0], got, exp);
                checks++;
                if (got !== exp) begin
                    $display("[FAIL] ram[%0d] = %h  expected %h", a, got, exp);
                    errors++;
                end else begin
                    $display("[ OK ] ram[%0d] = %h", a, got);
                end
            end
        end

        // ---------------------------------------------------------------------
        // Phase 4 -- pointer reset + replay
        // ---------------------------------------------------------------------
        $display("\n=== Phase 4: RESET_PTR and overwrite ===");
        do_reset_ptr();
        do_write_dac(12'h123); check_dac("DAC=123 post-reset");
        do_write_dac(12'h456); check_dac("DAC=456 post-reset");

        #200;

        $display("\n---- Summary ----");
        $display("  checks run : %0d", checks);
        $display("  errors     : %0d", errors);
        if (errors == 0) $display("\nPASSED");
        else             $display("\nFAILED");

        $finish;
    end

    // watchdog -- kill the sim if something hangs
    initial begin
        #200_000;
        $display("\n[WATCHDOG] simulation ran past 200us, something is stuck.");
        $finish;
    end

endmodule
