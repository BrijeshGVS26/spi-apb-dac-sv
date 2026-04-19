// -----------------------------------------------------------------------------
// spi_slave.sv  --  SPI slave receiver/transmitter for the DAC bridge.
//
// SPI Mode 0:  CPOL=0, CPHA=0
//   - SCLK idle low
//   - master changes MOSI on falling edge
//   - slave samples MOSI on rising edge
//   - slave changes MISO on falling edge (so it's stable for next rising edge)
//
// 16-bit frame, MSB first:  {cmd[3:0], data[11:0]}
//
// Note on clock domains: SCLK is in its own (async) domain. I'm bringing it
// into PCLK with a 2-FF synchronizer. That's OK because PCLK runs ~20x SCLK
// in this project. If SCLK ever gets near PCLK this needs a real
// async-FIFO or a separate SCLK domain, but for a 5 MHz SPI link this is
// fine and cheap.
// -----------------------------------------------------------------------------
`timescale 1ns/1ps

module spi_slave (
    input  logic        pclk,
    input  logic        presetn,

    // SPI pins (from the master)
    input  logic        sclk,
    input  logic        mosi,
    output logic        miso,
    input  logic        cs_n,

    // Parallel side -- talks to the bridge FSM
    output logic [15:0] rx_data,
    output logic        rx_valid,
    input  logic [15:0] tx_data,
    input  logic        tx_load
);

    // -------------------------------------------------------------------------
    // 2-FF sync of SCLK and CS_N into PCLK domain
    // -------------------------------------------------------------------------
    logic sclk_s0, sclk_s1, sclk_s2;
    logic cs_s0,   cs_s1;

    always_ff @(posedge pclk or negedge presetn) begin
        if (!presetn) begin
            sclk_s0 <= 1'b0; sclk_s1 <= 1'b0; sclk_s2 <= 1'b0;
            cs_s0   <= 1'b1; cs_s1   <= 1'b1;
        end else begin
            sclk_s0 <= sclk;
            sclk_s1 <= sclk_s0;
            sclk_s2 <= sclk_s1;
            cs_s0   <= cs_n;
            cs_s1   <= cs_s0;
        end
    end

    wire sclk_rise = ( sclk_s1 & ~sclk_s2);
    wire sclk_fall = (~sclk_s1 &  sclk_s2);
    wire cs_active = ~cs_s1;

    // -------------------------------------------------------------------------
    // RX: shift MOSI in on each rising SCLK edge.
    // After 16 bits we present rx_data with rx_valid for one PCLK cycle.
    // -------------------------------------------------------------------------
    logic [15:0] rx_shreg;
    logic [4:0]  bit_cnt;     // 0..16

    always_ff @(posedge pclk or negedge presetn) begin
        if (!presetn) begin
            rx_shreg <= 16'h0;
            bit_cnt  <= 5'd0;
            rx_data  <= 16'h0;
            rx_valid <= 1'b0;
        end else begin
            rx_valid <= 1'b0;          // default -- pulse for 1 pclk

            if (!cs_active) begin
                // CS deasserted -- reset bit counter for next frame
                bit_cnt <= 5'd0;
            end
            else if (sclk_rise && bit_cnt < 5'd16) begin
                rx_shreg <= {rx_shreg[14:0], mosi};
                bit_cnt  <= bit_cnt + 5'd1;

                // last bit just shifted in -- present full word
                if (bit_cnt == 5'd15) begin
                    rx_data  <= {rx_shreg[14:0], mosi};
                    rx_valid <= 1'b1;
                end
            end
        end
    end

    // -------------------------------------------------------------------------
    // TX: load tx_data when bridge says so, then shift out MSB-first on
    // each falling SCLK edge while CS is active.
    // -------------------------------------------------------------------------
    logic [15:0] tx_shreg;

    always_ff @(posedge pclk or negedge presetn) begin
        if (!presetn) begin
            tx_shreg <= 16'h0;
        end
        else if (tx_load) begin
            tx_shreg <= tx_data;
        end
        else if (cs_active && sclk_fall) begin
            tx_shreg <= {tx_shreg[14:0], 1'b0};
        end
    end

    // MISO drives bit 15 of the shift register while CS active, else 0.
    // (some SPI designs use Z here; I'm keeping it driven low because the
    // simple TB doesn't model bus contention.)
    assign miso = cs_active ? tx_shreg[15] : 1'b0;

endmodule
