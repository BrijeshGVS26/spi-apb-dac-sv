// -----------------------------------------------------------------------------
// spi_apb_top.sv  --  Top-level wrapper:
//   SPI slave -> bridge -> { APB RAM, APB DAC }
// -----------------------------------------------------------------------------
`timescale 1ns/1ps

module spi_apb_top (
    input  logic        pclk,
    input  logic        presetn,

    // SPI pins
    input  logic        sclk,
    input  logic        mosi,
    output logic        miso,
    input  logic        cs_n,

    // DAC "analog" code -- visible to TB for checking
    output logic [11:0] dac_out
);

    // SPI <-> bridge
    logic [15:0] rx_data;
    logic        rx_valid;
    logic [15:0] tx_data;
    logic        tx_load;

    // bridge -> RAM APB
    logic        ram_psel, ram_penable, ram_pwrite, ram_pready;
    logic [7:0]  ram_paddr;
    logic [15:0] ram_pwdata, ram_prdata;

    // bridge -> DAC APB
    logic        dac_psel, dac_penable, dac_pwrite, dac_pready;
    logic [7:0]  dac_paddr;
    logic [15:0] dac_pwdata;

    spi_slave u_spi (
        .pclk     (pclk),    .presetn  (presetn),
        .sclk     (sclk),    .mosi     (mosi),
        .miso     (miso),    .cs_n     (cs_n),
        .rx_data  (rx_data), .rx_valid (rx_valid),
        .tx_data  (tx_data), .tx_load  (tx_load)
    );

    spi_to_apb_bridge u_bridge (
        .pclk        (pclk),        .presetn     (presetn),
        .rx_data     (rx_data),     .rx_valid    (rx_valid),
        .tx_data     (tx_data),     .tx_load     (tx_load),

        .ram_psel    (ram_psel),    .ram_penable (ram_penable),
        .ram_pwrite  (ram_pwrite),  .ram_paddr   (ram_paddr),
        .ram_pwdata  (ram_pwdata),  .ram_prdata  (ram_prdata),
        .ram_pready  (ram_pready),

        .dac_psel    (dac_psel),    .dac_penable (dac_penable),
        .dac_pwrite  (dac_pwrite),  .dac_paddr   (dac_paddr),
        .dac_pwdata  (dac_pwdata),  .dac_pready  (dac_pready)
    );

    apb_ram #(.ADDR_W(8), .DATA_W(16)) u_ram (
        .pclk     (pclk),       .presetn (presetn),
        .psel     (ram_psel),   .penable (ram_penable), .pwrite (ram_pwrite),
        .paddr    (ram_paddr),  .pwdata  (ram_pwdata),
        .prdata   (ram_prdata), .pready  (ram_pready),  .pslverr()
    );

    dac12_model u_dac (
        .pclk     (pclk),       .presetn (presetn),
        .psel     (dac_psel),   .penable (dac_penable), .pwrite (dac_pwrite),
        .paddr    (dac_paddr),  .pwdata  (dac_pwdata),  .pready (dac_pready),
        .dac_out  (dac_out)
    );

endmodule
