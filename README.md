# SPI ↔ APB RAM verification for a 12-bit DAC (SystemVerilog)

A self-checking SystemVerilog testbench for a small SPI-to-APB bridge that
writes incoming SPI samples into a 256x16 APB RAM (history buffer) and into
a 12-bit DAC. The focus of the project is the **verification environment**,
not the DUT: SVA assertions on the SPI and APB protocols, functional
coverage, constrained-random stimulus, and a shadow scoreboard that catches
end-to-end data corruption.

## About

I wrote this after my RV32I core project. I wanted to spend a project
focused on verification instead of RTL, so the DUT here is intentionally
small and the testbench is where I put most of the effort. SPI and APB are
both protocols I already understood on paper, which let me focus on the SVA
syntax, covergroups, and how to build a scoreboard that actually catches
mismatches instead of just printing waveforms.

The most useful thing I got out of it was a list of three real bugs that the
tb caught -- documented in `docs/bugs_found.md`. Two of them only showed up
under random stimulus. The third only showed up because I added an SVA on
APB sequencing; the scoreboard happily passed it because my dummy RAM
ignored the protocol violation.

## What's verified

- 5 RTL modules: SPI slave (mode 0), bridge FSM, APB RAM, DAC model, top
- Self-checking testbench with a shadow scoreboard for both the RAM contents
  and the DAC output
- 6 SVA properties: 4 on the APB ports (PSEL→PENABLE, PENABLE drop, PREADY
  liveness, PSEL implication) and 2 on the SPI pins (SCLK idle when CS
  high, SCLK low at CS-fall)
- Functional coverage: command field bins (incl. illegal commands), DAC
  output regions, APB SETUP/ACCESS bins
- Constrained-random stimulus: 64 random DAC samples per run + directed
  edge values
- 3 real pre-silicon bugs found and fixed (`docs/bugs_found.md`)

## Layout

```
rtl/
  spi_slave.sv            -- 16-bit SPI slave, CPOL=0 CPHA=0
  spi_to_apb_bridge.sv    -- decodes SPI frames, drives 2 APB ports
  apb_ram.sv              -- 256x16 APB slave RAM (sample buffer)
  dac12_model.sv          -- 12-bit DAC behavioural model
  spi_apb_top.sv          -- top-level wiring

tb/
  tb_spi_apb.sv           -- top TB, scoreboard, SPI master BFM tasks
  sva_assertions.sv       -- bound checkers for APB + SPI
  coverage.sv             -- covergroups

docs/
  bugs_found.md           -- 3 pre-silicon timing bugs + how they were caught
```

## SPI frame format

16 bits, MSB first. `[15:12]` is the command, `[11:0]` is the payload.

| cmd  | name      | action                                                    |
|------|-----------|-----------------------------------------------------------|
| 4'h1 | WRITE_DAC | RAM[wr_ptr] <= payload, then DAC <= payload, wr_ptr++     |
| 4'h2 | RESET_PTR | wr_ptr <= 0                                               |
| 4'h3 | READ_RAM  | reads RAM[payload[7:0]], reply on the *next* frame's MISO |

Anything else is a NOP. The bridge takes ~6-8 PCLKs to complete a WRITE_DAC
(RAM SETUP + ACCESS, then DAC SETUP + ACCESS, then DONE), so the master
needs an inter-frame gap of a couple SCLK periods. The TB BFM puts in
`4 * SCLK_HALF` of gap which is plenty.

## Simulate

```
iverilog -g2012 -o sim.vvp rtl/*.sv tb/*.sv
vvp sim.vvp
```

Expect a stream of `[ OK  tag] dac_out = ...` lines, then a coverage
summary, then `PASSED` (or `FAILED -- N`).

## Notes to self

- 2-FF synchronizer on SCLK/CS into PCLK is fine because PCLK is 100 MHz
  and SCLK is 5 MHz. If SCLK approaches PCLK this needs a real
  async-FIFO or a separate SCLK domain. Wrote it the lazy way because the
  rates don't justify the complexity here.
- The APB RAM is 1-cycle (PREADY hard-high). The bridge still waits for
  PREADY which is the right thing to do -- a future RAM might not be
  single-cycle.
- `tCSH` (chip-select hold after last SCLK edge) was 1 SCLK half-period
  in my first BFM and that was enough to cause silent bit drops -- see
  Bug 1.
- The "random fuzz" loop in Phase 2 is what hit Bugs 1 and 3. Worth doing
  even on small DUTs.

## What I'd add next

- Bind a UVM-style monitor on the SPI pins so I can record full
  transactions to a log file (right now I only have signal-level VCD).
- A coverage hole on `dac_out`'s top region (`0xE00..0xFFF`) closed only
  after I added directed values for it; would be good to make the
  random distribution biased toward extremes.
- Pull PREADY low for a few cycles in the APB RAM to make sure the
  bridge waits properly. Currently the RAM never deasserts it, so the
  bridge's PREADY-wait logic is technically unverified.
