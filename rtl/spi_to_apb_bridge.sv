// -----------------------------------------------------------------------------
// spi_to_apb_bridge.sv  --  Decodes 16-bit SPI frames and drives two APB
// ports: one to the sample-buffer RAM and one to the DAC register.
//
// Frame format:  {cmd[3:0], data[11:0]}   MSB first on MOSI
//
//   cmd = 4'h1  WRITE_DAC   -- RAM[ptr] <= data, then DAC <= data, ptr++
//   cmd = 4'h2  RESET_PTR   -- ptr <= 0
//   cmd = 4'h3  READ_RAM    -- read RAM[data[7:0]], reply goes out on the
//                              NEXT frame's MISO
//
// Any other cmd is treated as a NOP.  Reads use the low 8 bits of data as
// an address, so the read pointer is separate from the write pointer.
// -----------------------------------------------------------------------------
`timescale 1ns/1ps

module spi_to_apb_bridge (
    input  logic        pclk,
    input  logic        presetn,

    // SPI parallel interface
    input  logic [15:0] rx_data,
    input  logic        rx_valid,
    output logic [15:0] tx_data,
    output logic        tx_load,

    // APB master -> RAM
    output logic        ram_psel,
    output logic        ram_penable,
    output logic        ram_pwrite,
    output logic [7:0]  ram_paddr,
    output logic [15:0] ram_pwdata,
    input  logic [15:0] ram_prdata,
    input  logic        ram_pready,

    // APB master -> DAC
    output logic        dac_psel,
    output logic        dac_penable,
    output logic        dac_pwrite,
    output logic [7:0]  dac_paddr,
    output logic [15:0] dac_pwdata,
    input  logic        dac_pready
);

    // -------------------------------------------------------------------------
    // FSM state
    // -------------------------------------------------------------------------
    typedef enum logic [2:0] {
        S_IDLE,
        S_RAM_WR_SETUP,
        S_RAM_WR_ACCESS,
        S_DAC_SETUP,
        S_DAC_ACCESS,
        S_RAM_RD_SETUP,
        S_RAM_RD_ACCESS,
        S_DONE
    } state_t;

    state_t state, nstate;

    logic [3:0]  cmd_q;
    logic [11:0] data_q;
    logic [7:0]  wr_ptr;     // auto-incrementing write pointer into RAM
    logic [15:0] rd_buf;     // holds last RAM read, shipped out on next SPI frame

    localparam logic [3:0] CMD_WRITE_DAC = 4'h1;
    localparam logic [3:0] CMD_RESET_PTR = 4'h2;
    localparam logic [3:0] CMD_READ_RAM  = 4'h3;

    // -------------------------------------------------------------------------
    // Sequential
    // -------------------------------------------------------------------------
    always_ff @(posedge pclk or negedge presetn) begin
        if (!presetn) begin
            state  <= S_IDLE;
            cmd_q  <= 4'h0;
            data_q <= 12'h0;
            wr_ptr <= 8'h0;
            rd_buf <= 16'h0;
        end else begin
            state <= nstate;

            // latch the incoming SPI word when we see it
            if (state == S_IDLE && rx_valid) begin
                cmd_q  <= rx_data[15:12];
                data_q <= rx_data[11:0];
            end

            // pointer management
            if (state == S_IDLE && rx_valid && rx_data[15:12] == CMD_RESET_PTR) begin
                wr_ptr <= 8'h0;
            end
            else if (state == S_RAM_WR_ACCESS && ram_pready) begin
                // NOTE: this used to be in S_RAM_WR_SETUP -- that caused Bug 3.
                // See docs/bugs_found.md. Incrementing here matches when the
                // RAM actually latched the write.
                wr_ptr <= wr_ptr + 8'h1;
            end

            // capture RAM read data
            if (state == S_RAM_RD_ACCESS && ram_pready) begin
                rd_buf <= ram_prdata;
            end
        end
    end

    // -------------------------------------------------------------------------
    // Next-state logic
    // -------------------------------------------------------------------------
    always_comb begin
        nstate = state;
        case (state)
            S_IDLE: begin
                if (rx_valid) begin
                    case (rx_data[15:12])
                        CMD_WRITE_DAC: nstate = S_RAM_WR_SETUP;
                        CMD_READ_RAM:  nstate = S_RAM_RD_SETUP;
                        CMD_RESET_PTR: nstate = S_DONE;
                        default:       nstate = S_DONE;          // NOP
                    endcase
                end
            end

            // WRITE_DAC path:  RAM write -> DAC write -> DONE
            S_RAM_WR_SETUP:  nstate = S_RAM_WR_ACCESS;
            S_RAM_WR_ACCESS: if (ram_pready) nstate = S_DAC_SETUP;

            S_DAC_SETUP:     nstate = S_DAC_ACCESS;
            S_DAC_ACCESS:    if (dac_pready) nstate = S_DONE;

            // READ_RAM path
            S_RAM_RD_SETUP:  nstate = S_RAM_RD_ACCESS;
            S_RAM_RD_ACCESS: if (ram_pready) nstate = S_DONE;

            S_DONE:          nstate = S_IDLE;

            default:         nstate = S_IDLE;
        endcase
    end

    // -------------------------------------------------------------------------
    // Output logic -- drives the two APB ports.
    //
    // Style note: I learned the hard way that PSEL has to be high in both
    // SETUP and ACCESS.  Setting PSEL only in ACCESS (along with PENABLE)
    // breaks the protocol -- PENABLE must not rise before PSEL.
    // -------------------------------------------------------------------------
    always_comb begin
        // defaults
        ram_psel    = 1'b0;
        ram_penable = 1'b0;
        ram_pwrite  = 1'b0;
        ram_paddr   = wr_ptr;
        ram_pwdata  = {4'h0, data_q};

        dac_psel    = 1'b0;
        dac_penable = 1'b0;
        dac_pwrite  = 1'b0;
        dac_paddr   = 8'h00;              // DAC has one reg
        dac_pwdata  = {4'h0, data_q};

        tx_load = 1'b0;
        tx_data = rd_buf;

        case (state)
            S_RAM_WR_SETUP: begin
                ram_psel   = 1'b1;
                ram_pwrite = 1'b1;
            end
            S_RAM_WR_ACCESS: begin
                ram_psel    = 1'b1;
                ram_penable = 1'b1;
                ram_pwrite  = 1'b1;
            end

            S_DAC_SETUP: begin
                dac_psel   = 1'b1;
                dac_pwrite = 1'b1;
            end
            S_DAC_ACCESS: begin
                dac_psel    = 1'b1;
                dac_penable = 1'b1;
                dac_pwrite  = 1'b1;
            end

            S_RAM_RD_SETUP: begin
                ram_psel   = 1'b1;
                ram_pwrite = 1'b0;
                ram_paddr  = data_q[7:0];
            end
            S_RAM_RD_ACCESS: begin
                ram_psel    = 1'b1;
                ram_penable = 1'b1;
                ram_pwrite  = 1'b0;
                ram_paddr   = data_q[7:0];
            end

            S_DONE: begin
                // arm the SPI TX shifter so the next frame reads back rd_buf.
                // (if the last cmd wasn't a READ_RAM this just loads stale
                //  data, which is fine -- the master ignores it.)
                tx_load = 1'b1;
            end

            default: ;
        endcase
    end

endmodule
