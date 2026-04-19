// -----------------------------------------------------------------------------
// apb_ram.sv  --  Tiny APB slave RAM. 256 x 16-bit, single-cycle.
// Used as the DAC sample-history buffer.
//
// PREADY is hard-wired high -- this RAM never needs wait states.  In a real
// SoC you'd back this with BRAM and might still hit a single-cycle access.
// -----------------------------------------------------------------------------
`timescale 1ns/1ps

module apb_ram #(
    parameter int ADDR_W = 8,
    parameter int DATA_W = 16
) (
    input  logic              pclk,
    input  logic              presetn,

    input  logic              psel,
    input  logic              penable,
    input  logic              pwrite,
    input  logic [ADDR_W-1:0] paddr,
    input  logic [DATA_W-1:0] pwdata,
    output logic [DATA_W-1:0] prdata,
    output logic              pready,
    output logic              pslverr
);

    logic [DATA_W-1:0] mem [0:(1<<ADDR_W)-1];

    assign pready  = 1'b1;
    assign pslverr = 1'b0;

    always_ff @(posedge pclk or negedge presetn) begin
        if (!presetn) begin
            prdata <= '0;
        end
        else if (psel && penable) begin
            if (pwrite) begin
                mem[paddr] <= pwdata;
            end else begin
                prdata <= mem[paddr];
            end
        end
    end

endmodule
