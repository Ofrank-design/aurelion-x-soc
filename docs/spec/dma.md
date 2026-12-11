# DMA specification (descriptor layout version 1)

Implementation: `rtl/periph/dma_engine.sv`. Registers: `docs/spec/address-map.md` (DMA @ 0x4000_4000). Firmware tests: `fw/tests/i3_dma.c`, `fw/tests/i3_dma_reset.c`.

## Descriptor (16 bytes, 16-byte aligned, in SRAM, read by the DMA, never written back in v1)
| Word | Field |
|---|---|
| 0 | SRC byte address (M2M, MM2S). Ignored for S2MM. 4-byte aligned. |
| 1 | DST byte address (M2M, S2MM). Ignored for MM2S. 4-byte aligned. |
| 2 | [15:0] LEN bytes (multiple of 4, 0 to 4096) [17:16] MODE 0 M2M, 1 MM2S, 2 S2MM, 3 invalid [24] IRQ flag [31:28] VERSION = 1 |
| 3 | NEXT descriptor address, 0 = end of chain, else 16-byte aligned |

Status is reported through registers (STATUS, ERR_CODE, ERR_ADDR, COMPLETED, BYTES), not in the descriptor.

## Requirement trace
| ID | How it is met | Evidence |
|---|---|---|
| DMA-REQ-001 | layout above, version field checked | fw check 60 (bad version) |
| DMA-REQ-002 | VALID state checks version, mode, length, alignment, window, overlap before any data access | fw checks 40 to 112 |
| DMA-REQ-003 | chain bounded at 8 descriptors per START, then ERR_CODE 8 | fw checks 114 to 117 |
| DMA-REQ-004 | COMPLETED counts each descriptor once; DONE set at chain end and per IRQ_THRESH | fw checks 12, 25, 26, 29, 135, 8 in reset test |
| DMA-REQ-005 | an error stops the engine in IDLE, keeps earlier completions, logs code and address, no other state touched | fw checks 118 to 121, 198 |
| DMA-REQ-006 | one word per access, one outstanding access, MAX_LEN 4096, MAX_CHAIN 8 | by construction |
| DMA-REQ-007 | all addresses (descriptor, source, destination) must lie in the access window, which is clamped to SRAM. ROM, peripherals and unmapped space are refused | fw checks 80 to 91, 122 to 129 |
| DMA-REQ-008 | see Reset semantics | i3_dma_reset |
| DMA-REQ-009 | stream beats move only on valid and ready; MM2S holds a beat until accepted; S2MM raises ready only when it can capture | fw checks 140 to 155, tb stability checker, 0 violations outside abort/timeout |
| DMA-REQ-010 | no caches in this SoC; firmware must publish descriptors before START (compiler barrier in the tests) | known limitation if a cache is added |

## Behavior
- START with a legal DESC_PTR fetches the descriptor, validates it, runs it, then follows NEXT.
- Zero length: validated for version, mode and alignment, completes with no memory access.
- M2M source and destination ranges may not overlap (error 7).
- S2MM ends after LEN bytes. If the stream asserts `last` earlier, the words received so far are written and the engine stops with error 9. A missing `last` on the final word is not an error.
- IRQ: `irq = IRQ_EN & (DONE | ERR)`. Coalescing: a descriptor with the IRQ flag counts toward IRQ_THRESH; DONE is set when the count reaches the threshold or when the chain ends. Pending counts are flushed into DONE when an error stops a chain.
- Configuration registers are locked while BUSY (writes return SLVERR and are ignored). A START while busy is ignored and sets START_IGNORED.
- TIMEOUT: if a stream beat waits longer than TIMEOUT clocks (0 disables), the engine stops with error 11. ABORT stops at the next word boundary or stream wait with error 10.
- On ABORT or TIMEOUT while an MM2S beat is waiting, the engine withdraws `tx_valid`. This is the one deliberate stream-protocol exception: the consumer must tolerate it. Without it a dead consumer could never be escaped.

## Error codes
1 descriptor address, 2 version, 3 mode, 4 alignment, 5 length, 6 range, 7 overlap, 8 chain limit, 9 early last, 10 abort, 11 timeout.

## Reset semantics (DMA-REQ-008)
Reset clears every DMA register and returns the engine to idle. Words already written to memory stay written, in order, so a copy cut by reset leaves a contiguous prefix. No completion, DONE or ERR is reported for the interrupted transfer. Stream beats already accepted by the consumer are not recalled; a beat on offer is lost. Software must treat the destination as undefined and restart the transfer.

## Memory
SRAM is a true dual-port RAM (`rtl/soc/ram_dp.sv`): port A CPU, port B DMA, no arbitration stalls. Same-byte write collision: CPU wins. Read during a write to the same word on the other port returns old data.
