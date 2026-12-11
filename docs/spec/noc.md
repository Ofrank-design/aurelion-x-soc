# NoC (I5): DMA to packet router

Status: Simulated. Evidence in `docs/audit/evidence-ledger.md`.

## Path
DMA MM2S stream -> `noc_regs` (ingress adapter, `clk`) -> `packet_router` (upstream cdc-packet-router VHDL, exported through the Yosys GHDL plugin, ADR-0007) -> four egress ports on `noc_clk`. Base address 0x40007000, registers in `address_map.json`.

## Packet format v1
Router word: 36 bits `{sop, eop, dest[1:0], payload[31:0]}`. DMA stream mapping: beat 0 is the header `{tag[31:8], reserved[7:2] = 0, dest[1:0]}`, the DMA descriptor end (`last`) is the end of packet. A header with reserved bits set drops the whole packet (all beats consumed, none forwarded) and increments `DROP_HDR`. Routing: `DSP_CTRL.route` has priority, then `NOC_CTRL.route`, otherwise the plain stream pins.

## Requirements trace
| ID | Requirement | Evidence |
|----|-------------|----------|
| NOC-REQ-001 | Beats are forwarded in order, header first | tb_noc, i5-sim scoreboard |
| NOC-REQ-002 | Destination port equals header dest | scoreboard |
| NOC-REQ-003 | sop on header, eop on last | scoreboard |
| NOC-REQ-004 | Malformed header drops the whole packet and is counted | i5 firmware (DROP_HDR = 1), tb_noc |
| NOC-REQ-005 | Backpressure reaches the DMA, no loss | i5 held-egress phase, tb_noc |
| NOC-REQ-006 | Egress valid is one-hot and stable until accepted | TB checker |
| NOC-REQ-007 | Counters PKTS_IN, WORDS_IN match accepted traffic | i5 firmware |
| NOC-REQ-008 | Reset mid-traffic leaves a clean router | tb_noc reset phase |
| NOC-REQ-009 | Link-up level crosses to `clk` through 2 flops | RTL, NOC_STATUS bit 0 |
| NOC-REQ-010 | Packets up to 64 beats | i5 (64-beat packet) |

## Ordering, blocking, deadlock
One async FIFO (depth 16) carries all traffic, so order is global and a stalled egress port blocks every port (head-of-line blocking). No deadlock: the DMA only waits on router ready, and the router drains as long as the egress consumer eventually accepts. A consumer that never accepts stalls the DMA until its timeout, which reports an error.

## Reset contract
`arst_n` feeds the adapter and the router's own reset synchronizers. A reset mid-packet discards partial packets; the adapter returns to header state.

## CDC list
Inside the upstream router: Gray pointers in the async FIFO, reset synchronizers per domain, link-up bit synchronizer. In this repo: `noc_regs` two-flop synchronizer for the egress-domain link-up level. No CDC tool was run.
