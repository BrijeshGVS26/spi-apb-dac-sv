// -----------------------------------------------------------------------------
// dac12_model.sv  --  Behavioural model of a 12-bit DAC with an APB slave
// front-end.  Writing pwdata[11:0] to register 0x00 updates the "analog" out.
//
// This is a model, not a real DAC.  dac_out is the 12-bit code that a real
// R-2R or sigma-delta DAC would convert -- the testbench just compares it
// to an expected value.
// -----------------------------------------------------------------------------
`timescale 1ns/1ps

module dac12_model (
    input  logic        pclk,
    input  logic        presetn,

    input  logic        psel,
    input  logic        penable,
    input  logic        pwrite,
    input  logic [7:0]  paddr,
    input  logic [15:0] pwdata,
    output logic        pready,

    output logic [11:0] dac_out
);

    assign pready = 1'b1;

    always_ff @(posedge pclk or negedge presetn) begin
        if (!presetn) begin
            dac_out <= 12'h000;
        end
        else if (psel && penable && pwrite && paddr == 8'h00) begin
            dac_out <= pwdata[11:0];
        end
    end

endmodule
