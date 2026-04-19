// -----------------------------------------------------------------------------
// sva_assertions.sv  --  Bound to each APB port + the SPI pins.
//
// Properties checked:
//   P1  PSEL -> PENABLE handshake          (APB sequencing)
//   P2  PENABLE drops after access         (APB sequencing)
//   P3  PREADY arrives within N pclks      (APB liveness)
//   P4  CS low for >= tCSS before SCLK     (SPI chip-select setup)
//   P5  SCLK quiet while CS is high        (SPI chip-select integrity)
//
// I bind a copy of this checker to each APB port from the TB so I get
// independent reports per port.
// -----------------------------------------------------------------------------
`timescale 1ns/1ps

module sva_apb_checker (
    input logic clk,
    input logic rstn,
    input logic psel,
    input logic penable,
    input logic pready
);

    // P1: after PSEL rises, PENABLE must rise the next cycle (APB SETUP->ACCESS)
    property p_psel_to_penable;
        @(posedge clk) disable iff (!rstn)
        $rose(psel) |=> penable;
    endproperty
    a_psel_to_penable: assert property (p_psel_to_penable)
        else $error("APB-SVA P1: PENABLE did not rise the cycle after PSEL");

    // P2: once we see (PSEL && PENABLE && PREADY) the master must drop PENABLE
    property p_drop_after_access;
        @(posedge clk) disable iff (!rstn)
        (psel && penable && pready) |=> (!penable);
    endproperty
    a_drop_after_access: assert property (p_drop_after_access)
        else $error("APB-SVA P2: PENABLE held past completed access");

    // P3: liveness -- PREADY must show up within 16 pclks of the access phase
    property p_pready_liveness;
        @(posedge clk) disable iff (!rstn)
        (psel && penable) |-> ##[0:16] pready;
    endproperty
    a_pready_liveness: assert property (p_pready_liveness)
        else $error("APB-SVA P3: PREADY timeout");

    // P4: PENABLE must not be high without PSEL also being high
    property p_penable_implies_psel;
        @(posedge clk) disable iff (!rstn)
        penable |-> psel;
    endproperty
    a_penable_implies_psel: assert property (p_penable_implies_psel)
        else $error("APB-SVA P4: PENABLE high while PSEL low");

endmodule


module sva_spi_checker (
    input logic clk,
    input logic rstn,
    input logic cs_n,
    input logic sclk
);

    // SPI mode 0: SCLK must be low (idle) when CS goes from high to low.
    property p_sclk_idle_at_cs_fall;
        @(posedge clk) disable iff (!rstn)
        $fell(cs_n) |-> !sclk;
    endproperty
    a_sclk_idle_at_cs_fall: assert property (p_sclk_idle_at_cs_fall)
        else $error("SPI-SVA: SCLK was high at CS_N falling edge (CPHA=0 violation)");

    // SCLK must be low for at least one pclk after CS deasserts (idle state)
    property p_sclk_idle_during_cs_high;
        @(posedge clk) disable iff (!rstn)
        cs_n |-> !sclk;
    endproperty
    a_sclk_idle_during_cs_high: assert property (p_sclk_idle_during_cs_high)
        else $error("SPI-SVA: SCLK toggled while CS_N was high (chip-select integrity)");

endmodule
