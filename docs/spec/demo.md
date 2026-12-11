# System demonstration (I7)

`make demo-sim` runs `fw/tests/i7_demo.c` on the full SoC in simulation (Icarus). One image, one run, self-checking. The testbench compares the UART transcript with an independent monitor and scores the NoC egress. Status: Simulated.

## Blueprint section 44 sequence, mapped to evidence
| # | Blueprint step | Where it is covered |
|---|---|---|
| 1 | Reset | testbench power-on reset; `make i7-wdt-sim` for a watchdog reset |
| 2 | Confirm boot status | scenario `demo` of `make boot-sim`: the boot ROM prints `BOOT` and `OK`, the payload checks the boot record is locked and the watchdog is armed |
| 3 | Verify firmware image acceptance | same scenario: the demo is a signed image (LMS signature, digest, rollback checked) downloaded over the UART. `make boot-sim` has the failing cases |
| 4 | Print hardware ID and version | demo: `ID A0E10001 00000700` |
| 5 | CPU self test | demo: shifts, signed/unsigned compare, sign extension, indirect calls, a hash loop checked against a Python value |
| 6 | Memory test | demo: walking bit, address-in-address over 1 KiB, byte lane (full test in `make i1-sim`) |
| 7 | Timer and interrupt controller | demo: timer compare interrupt, GPIO interrupt through the interrupt controller, scratch write/read counters |
| 8-12 | DMA descriptors, input vector, FIR/IIR, start DMA+DSP, compare with reference | demo: 64 samples through DMA, equalizer, DMA back; every word compared with the Python model |
| 13 | Route a packet through the router | demo: 3 packets (14 beats) through the DMA, NoC adapter and the clock-domain-crossing router; counters and the egress scoreboard (order, port, sop/eop, data) checked |
| 14 | Transfer data across the CDC bridge | same run: the router egress runs on an unrelated clock (`noc_clk`) |
| 15 | AES-GCM known answer | demo: all 6 OpenSSL vectors with the hardware nonce, plus a decrypt round trip |
| 16 | Corrupt a tag and verify rejection | demo: one flipped tag bit: fail flag, no plaintext, bus error; then ZEROIZE removes the key |
| 17 | Watchdog recovery (separate run) | `make i7-wdt-sim` |
| 18 | Pass/fail summary and counters | demo: `DEMO PASS` and a PERF line (timer clocks per phase) |

## Counters from the last run (simulation clocks, not time)
`PERF 00000509 00000AFE 000006E7 00001248 000025B4` = cpu 1289, memory 2814, dsp 1767, noc 4680, aes+tamper 9652 timer clocks. These depend on the firmware build and are printed, not checked (the transcript check stops at `PERF `).

## Artifacts
Source commit (git), firmware ELF/binary/hex (`build/fw/i7_demo.*`), simulation log (`build/demo.log`). No FPGA bitstream exists.

## Two builds of the same source
`make demo-sim` runs the demo from ROM (adds the GPIO interrupt step and a PERF line). The boot scenario `demo` runs the same source as a signed payload in the 8192 byte window (6404 bytes of code plus 856 of data; the DSP table is cut to the 64 samples it uses by `scripts/gen_dsp_vectors.py`). That variant skips the GPIO interrupt step because the boot testbench does not loop GPIO outputs back to inputs, uses a memory test area above the window, and prints no counters. Hand-over to `DEMO PASS` takes about 2.18M simulation clocks including the UART download.

## Not shown by this demo
Performance on hardware, any timing result.
