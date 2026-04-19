// -----------------------------------------------------------------------------
// coverage.sv  --  functional coverage for the SPI -> APB -> DAC path.
//
// Three covergroups:
//   cg_cmd : the command field of every SPI frame (incl. illegal cmds)
//   cg_dac : DAC output value, bucketed into 8 equal bins across 0..0xFFF
//   cg_apb : APB sequencing -- did we exercise both ports, both directions
//
// Sample points are wired up by the TB.
// -----------------------------------------------------------------------------
`timescale 1ns/1ps

module coverage_collector (
    input logic        pclk,
    input logic        presetn,

    // SPI sample
    input logic        rx_valid,
    input logic [15:0] rx_data,

    // DAC output
    input logic [11:0] dac_out,

    // APB ports
    input logic        ram_psel, ram_penable, ram_pwrite,
    input logic        dac_psel, dac_penable
);

    // -------------------------------------------------------------------------
    covergroup cg_cmd @(posedge pclk iff (presetn && rx_valid));
        cp_cmd: coverpoint rx_data[15:12] {
            bins write_dac = {4'h1};
            bins reset_ptr = {4'h2};
            bins read_ram  = {4'h3};
            bins illegal[] = {4'h0, 4'h4, 4'h5, 4'h6, 4'h7,
                              4'h8, 4'h9, 4'hA, 4'hB, 4'hC, 4'hD, 4'hE, 4'hF};
        }
        cp_payload: coverpoint rx_data[11:0] {
            bins zero = {12'h000};
            bins low  = {[12'h001:12'h3FF]};
            bins mid  = {[12'h400:12'hBFF]};
            bins high = {[12'hC00:12'hFFE]};
            bins full = {12'hFFF};
        }
        cross_cmd_payload: cross cp_cmd, cp_payload;
    endgroup

    // -------------------------------------------------------------------------
    covergroup cg_dac @(posedge pclk iff presetn);
        cp_dac : coverpoint dac_out {
            bins regions[8] = {[12'h000:12'hFFF]};
        }
    endgroup

    // -------------------------------------------------------------------------
    covergroup cg_apb @(posedge pclk iff presetn);
        cp_ram_dir : coverpoint {ram_psel, ram_penable, ram_pwrite} {
            bins ram_write_setup  = {3'b101};
            bins ram_write_access = {3'b111};
            bins ram_read_setup   = {3'b100};
            bins ram_read_access  = {3'b110};
            bins ram_idle         = {3'b000};
        }
        cp_dac_active : coverpoint {dac_psel, dac_penable} {
            bins dac_setup  = {2'b10};
            bins dac_access = {2'b11};
            bins dac_idle   = {2'b00};
        }
    endgroup

    cg_cmd cov_cmd = new();
    cg_dac cov_dac = new();
    cg_apb cov_apb = new();

    // print summary at end of simulation
    final begin
        $display("---- Functional coverage ----");
        $display("  cg_cmd : %0.1f %%", cov_cmd.get_inst_coverage());
        $display("  cg_dac : %0.1f %%", cov_dac.get_inst_coverage());
        $display("  cg_apb : %0.1f %%", cov_apb.get_inst_coverage());
    end

endmodule
