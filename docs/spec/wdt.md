# Watchdog (I7, PER-REQ-007)

Status: Simulated (`make i7-wdt-sim`, `scripts/wdt_mutation.sh`). Register list: `address-map.md`, section WDT.

## Behavior
- Down counter, one count per `clk`. Disarmed after every reset (EN=0, LOAD=0x00100000, counter does not move).
- Arm: write LOAD (>= 16 clocks, full word), then CTRL.EN=1, which loads the counter. Once armed, EN cannot be cleared and LOAD cannot change (bus error, value kept). Only a reset disarms it.
- Feed: write 0x5EEDF00D as a full word to FEED. A wrong value or a partial strobe gives a bus error, increments BADFEED (saturating at 255) and does not reload. FEED reads give a bus error and return 0.
- Expiry: counter at 0 while armed. The watchdog flop `wdt_rst` goes high for RST_STRETCH (8) clocks and asserts the system reset asynchronously (`sys_arst_n = arst_n & ~wdt_rst`). Measured in simulation: reset asserts 2001 clocks after the last good feed for a LOAD of 2000, and the system reset is low for 10 clocks (8 stretch plus the 2 flop synchronizer release).
- What survives a watchdog reset: STATUS.CAUSE and the reset count (power-on domain, `por_n`), SRAM contents (the SRAM has no reset), the anti-rollback counter (ADR-0011). Everything else is reset, including the other peripherals, the CPU, and the NoC router (it gets `sys_arst_n`).
- STATUS.CAUSE is cleared by writing 1 or by power-on reset. The reset count is cleared only by power-on.

## Evidence
`fw/tests/i7_wdt.c` runs twice in one simulation: run 1 checks register behavior, the rejected writes, arming, 12 good feeds, three wrong feeds that must not reload, then stops feeding. The testbench independently measures the feed-to-reset time, counts system resets (exactly one) and the reset width. Run 2 (after the reset) checks the cause, the count, the default values, that a peripheral was reset, that SRAM kept its marker, that no second reset occurs while disarmed, and that CAUSE clears.
Mutation check: see `docs/audit/evidence-ledger.md`.

## Limits
- The watchdog is disarmed by its own reset. The boot ROM arms it at the start of every boot (LOAD 0x01000000, about 16.7M clocks), feeds it before each image attempt and while halted, and feeds it once more just before the hand-over. After that the image owns it: an image that stops feeding is reset and the ROM starts again (scenario `wdt_hang`). A ROM that hangs outside its loops is also reset. The anti-rollback counter survives such a reset.
- Single clock, no independent watchdog oscillator: a stuck `clk` cannot be detected.
- The release of `wdt_rst` is a same-clock flop into the reset synchronizer; no reset-domain-crossing tool was run.
- No interrupt or early-warning output; a partial-strobe feed can only come from a DMA master, and is not exercised (documented survivor in the mutation script).
