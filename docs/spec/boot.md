# Secure boot (I6b)

Status: Simulated. Not formally checked, not synthesized for timing, not on FPGA. Decision record: ADR-0011.

## Boot source (BOOT-REQ-001)
Reset starts the boot ROM at address 0. The only boot source is a **UART image download** at 16 clocks per bit (divisor 16, set by the ROM). There is no strap or fallback source. The ROM prints `BOOT\n` when it is ready; a host must wait for it, because the ROM first clears its scratch memory.

## Image format (BOOT-REQ-004)
`header (64 bytes) | LMS signature (2508 bytes) | payload`, all header words little endian.

| Offset | Field | Rule |
|---|---|---|
| 0 | magic `AUX1` (0x31585541) | must match |
| 4 | format = 1 | must match |
| 8 | version | compared with the rollback counter after authentication |
| 12 | payload length | 1 .. 8192 |
| 16 | load address | 4-aligned, inside 0x10001800 .. 0x10003800 with `load <= end - length` (no overflow arithmetic) |
| 20 | entry point | 4-aligned, inside the payload |
| 24 | signature length | must be 2508 |
| 28 | reserved | must be 0 |
| 32 | SHA-256 of the payload | must match |

## Boot sequence (BOOT-REQ-003, -005)
1. Receive the 64 byte header. Check magic, format, signature length, reserved word, size, load range, entry. **Nothing is read into memory before the bounds pass.**
2. Receive the signature (into ROM scratch) and the payload (into the image window).
3. SHA-256 of the payload must equal the header digest (reason 8).
4. The LMS signature over the 64 byte header must verify with the ROM public key (reason 9, or 11 if the signature is malformed: wrong typecode or leaf index).
5. Header version must be at least the anti-rollback counter (reason 10).
6. Commit, in this order: raise the rollback counter, record version, clear reason, set state, store boot time, print `OK`, set `LOCK`, jump to the entry point.
Execution only happens after steps 1 to 5 passed. The payload runs from SRAM (instruction fetch from 0x1000_0000 was added in I6b; there is no write-xor-execute protection).

## Memory use
RAM 0x10000000 to 0x10004000: mailbox word, ROM `.data` and `.bss` scratch (header, signature, LM-OTS chain results) end below 0x10001800; image window 0x10001800 to 0x10003800; ROM stack 0x10003800 to 0x10004000.

## Recovery and failure behavior (BOOT-REQ-007, -008)
Reason code is written to `BOOTCTL.REASON` and printed as `FAIL xx`:
1 receive error (overrun or framing), 2 timeout (400k clocks without a byte inside an image), 3 magic, 4 format, 5 load range, 6 entry, 7 size, 8 digest, 9 signature, 10 rollback, 11 malformed signature.
After a failure the ROM drains the line until about 30k clocks of silence (except after a timeout), prints the code and waits for a new image: this is the recovery path (a good image after bad ones boots). After **three consecutive failures** the ROM prints `HALT`, sets mailbox to `0xB007_00rr` (rr = last reason) and stops: a fixed, documented terminal state. The attempt counter is in software and restarts at reset.

## Anti-rollback state (BOOT-REQ-006, SEC-REQ-009)
`BOOTCTL.ROLLBACK`: raises only (a lower value is a bus error), is **not cleared by reset** (modelled as OTP/eFuse), and is locked by `BOOTCTL.LOCK`, which the ROM sets before handing over and which only a reset clears. The image therefore cannot lower or reset the counter or edit the boot record (tested by the payload itself). **Limits:** the counter is simulated flops, not real non-volatile storage; the CPU has no privilege levels, so before the lock any code could write it; no physical tamper resistance is claimed; a power loss in hardware would need real OTP and a defined update rule. Equal version is accepted (re-install), lower is refused.

## Requirements trace
| ID | Evidence |
|---|---|
| BOOT-REQ-001 | this document, `fw/boot/bootrom.c` |
| BOOT-REQ-002 | `make boot-repro`: ROM built twice from source gives the same bytes |
| BOOT-REQ-003 | scenarios fail_hdr1..3, overflow (`make boot-sim`), mutants for each check |
| BOOT-REQ-004 | format table above, enforced in the ROM |
| BOOT-REQ-005 | scenarios fail_auth1..3, halt; payload text never appears |
| BOOT-REQ-006 | rollback and rollback_init scenarios; payload lock test; limits above |
| BOOT-REQ-007 | scenarios fail_*, halt, timeout, reset_mid, reset_payload |
| BOOT-REQ-008 | `BOOTCTL.REASON` and the UART line, checked in every failing scenario |
| BOOT-REQ-009 | the ROM contains only `boot_pubkey` (56 bytes); the test private key is generated outside the ROM |
| BOOT-REQ-010 | measured: see below |
| SEC-REQ-008 | LMS verifier, `make boot-lms-sim`, ADR-0011 |
| SEC-REQ-009 | as BOOT-REQ-006 |

## Measurements (simulation clocks, 1 clock = 1 cycle of `clk`; real time needs a clock frequency and a timing run, neither exists)
Single good image, UART download plus verification to hand-over: about 1.08M clocks (UART download of 2.9 KB at 160 clocks per byte is 0.47M; LMS verify 0.70M with the hardware SHA block, 67 chains of up to 14 hashes plus the Merkle path). Each failure that is only detected after the full download adds the same download time. Timeout failure costs 400k clocks of silence plus the received bytes. These numbers come from `make boot-sim` logs.

## Watchdog during boot
The ROM arms the watchdog (0x01000000 clocks, about 16.7M) before it prints `BOOT`, feeds it before every attempt, in the terminal HALT loop, and once just before the jump. The longest stretch without a feed is one attempt, about 1.1M simulation clocks. The image inherits an armed watchdog and must feed it or be reset (scenario `wdt_hang`). Scenario `halt_hold` idles 18M clocks in HALT to show the ROM keeps feeding there. A watchdog reset clears the LOCK and the boot record flags but not the rollback counter.

## Test summary
`make boot-sim` builds the SoC with the real boot ROM under Verilator and plays 19 scenario files (`scripts/gen_boot_scenarios.py`, signed with the test key, every LMS leaf used once) from a UART host model. A pass needs the exact UART text, the final mailbox value and the rollback counter value. `make boot-lms-sim` runs the LMS verifier alone with mutated inputs, `make boot-ctl-sim` the boot control registers, `scripts/boot_mutation.sh` and `scripts/bootctl_mutation.sh` inject faults (26 ROM and verifier mutants, 5 RTL mutants, all caught), and `make boot-repro` checks ROM reproducibility and that the ROM statics stay below the image window.
A reset during the download leaves no state (RAM scratch only); the only persistent change is the single counter write after authentication. A reset between that write and the jump boots the same image again (an equal version is accepted). Scenarios `reset_mid` and `reset_payload` cover resets in the header and in the payload download; a reset exactly between the counter write and the lock was not injected as a separate scenario.
