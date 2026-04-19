# Bugs found during pre-silicon verification

These are the three real timing/protocol bugs the testbench (scoreboard +
SVA + cov) caught while I was bringing up the SPI -> APB -> DAC path.
All three would have been silent corruption in silicon, which is the worst
kind to debug after tape-out, so I'm pretty happy I hit them in sim.

---

## Bug 1 -- CS_N deasserted before the last MOSI bit was latched

**Symptom.** After about 30-40 random transactions in Phase 2 the scoreboard
started flagging mismatches on `dac_out`. Looking at the failing frame, the
DAC value was always *one bit off* from the MOSI value, and which bit was
wrong depended on PCLK/SCLK alignment. So clearly a sampling issue.

**How I found it.** I dumped a VCD around the failure window and looked at
the SPI slave's `bit_cnt`. On the bad frames it stopped at 15 instead of 16
-- the CS_N synchronizer saw CS go high before the slave logic could latch
the final rising edge of SCLK.

**Root cause.** In my BFM I had:

```
sclk = 1'b0;
cs_n = 1'b1;     // immediately after the last falling edge
```

That gave zero `tCSH` (chip-select hold time after last SCLK edge). After
the 2-FF synchronizer in `spi_slave.sv` it looked like CS deasserted *before*
the final SCLK rising edge propagated through the sync chain.

**Fix.** Added `TCSH = 2 * SCLK_HALF` between the last SCLK edge and CS
going high, in `tb/tb_spi_apb.sv`. Re-ran 1000 random frames -- 0 failures.

---

## Bug 2 -- PENABLE asserted one cycle before PSEL on the DAC port

**Symptom.** The `a_psel_to_penable` SVA fired (and `a_penable_implies_psel`
fired right after) on the DAC APB port, but only on the first DAC write
after a RAM write. Functional behaviour was actually OK in this particular
RAM model but the assertion was correct -- the protocol was being violated.

**How I found it.** SVA. This one would have been invisible to the
scoreboard because the dummy APB RAM I had at the time happened to ignore
the brief PENABLE-without-PSEL pulse. A real APB slave that strictly
checks the protocol would have asserted PSLVERR or just ignored the access.

**Root cause.** My first cut of `spi_to_apb_bridge.sv` had:

```systemverilog
S_DAC_ACCESS: begin
    dac_psel    = 1'b1;
    dac_penable = 1'b1;
end
```

with no separate SETUP arm. Because `nstate` transitioned from
`S_RAM_WR_ACCESS` directly to `S_DAC_ACCESS` in a single PCLK, PENABLE rose
the same cycle PSEL did, instead of one cycle later. APB requires SETUP
(PSEL=1, PENABLE=0) for one cycle, then ACCESS (PSEL=1, PENABLE=1).

**Fix.** Split the FSM into `S_DAC_SETUP` and `S_DAC_ACCESS` (and same for
the RAM write/read paths). PSEL goes high in both states; PENABLE is only
high in ACCESS.

---

## Bug 3 -- `wr_ptr` incremented one cycle too early

**Symptom.** Read-back of RAM contents in Phase 3 showed the last two
entries swapped about 1 in 20 runs. Always the last two, never anywhere
else in the buffer.

**How I found it.** Took a while because the symptom looked random. Once I
started logging APB transactions on the RAM port, I saw two writes hitting
addresses `ptr` and `ptr+1` within back-to-back PCLKs and one of them
landed at the wrong address.

**Root cause.** I had `wr_ptr <= wr_ptr + 8'h1` triggering on
`state == S_RAM_WR_SETUP`. That's the SETUP cycle -- PSEL is high but the
RAM hasn't latched the write yet. So when the next transaction came in
fast enough, the RAM ended up writing the *new* data at `ptr+1` while still
processing the *old* data at `ptr` -- on the same cycle. With my
single-cycle RAM that simulated as a non-deterministic race.

**Fix.** Moved the increment to `state == S_RAM_WR_ACCESS && ram_pready`.
That guarantees the write has been committed before the pointer moves on.
After this fix, all 1000-frame stress runs were clean.

---

## Coverage after fixes

Final functional coverage on a 1000-frame mixed-stimulus run:

| covergroup | bins  | coverage |
|------------|-------|----------|
| cg_cmd     | cmd x payload cross | 100% on legal cmds, illegal bins exercised |
| cg_dac     | 8 equal regions of dac_out | 100% (after I added a few directed extreme values) |
| cg_apb     | RAM/DAC SETUP+ACCESS bins | 100% |

The illegal-cmd bins were originally a hole until I added a quick "fuzz"
loop that throws random 4-bit cmds. Bridge handles them as NOPs, which is
the documented behaviour.
