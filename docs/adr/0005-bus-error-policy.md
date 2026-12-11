# ADR-0005: Bus error policy
Status: accepted for I2.

The CPU has no bus-error exception input. Policy: an access that fails does not trap.
- Unmapped AXI-window address: fabric returns DECERR (2'b11). Read data is 0, write is dropped.
- Peripheral error (write to read-only register, unknown offset): SLVERR (2'b10). Read data is 0.
- Local unmapped read (neither ROM, SRAM nor AXI window) returns 0; store to ROM or to a local unmapped address is dropped.
- Every one of these sets the sticky SYSINFO.STATUS.BUS_ERR bit and latches the first failing address in SYSINFO.ERR_ADDR (cleared by writing 1 to STATUS).

Rationale: deterministic, testable, no new CPU trap path. Limitation: software must poll the flag. A precise bus-error exception is a candidate for a later milestone.
