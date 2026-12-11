# Crypto peripheral (I6a): AES-128-GCM

Status: Simulated. Secure boot (signature, SHA-256, rollback) is **not** part of this document: planned as I6b.

Base 0x40006000, registers in `address_map.json` (generated tables in `address-map.md`). Policy and rationale: ADR-0010.

## Transaction flow
1. Write `IV_FIXED`, then `KEY0..3` (after ZEROIZE if a key is loaded). `STATUS.KEY_VALID` sets.
2. Write `AAD_LEN`, `DATA_LEN` (data at most 64 bytes). Decrypt also needs `IV_IN0..2` and `TAG_IN0..3`.
3. Write `CTRL` = 1 (encrypt) or 3 (decrypt).
4. For each block, wait for `STATUS.IN_READY` (`IN_IS_AAD` tells the kind: AAD blocks first, then data), write `DIN0..3` (the `DIN3` write submits).
5. Wait for `DONE`. Encrypt: read `DOUT0..3` per block while `OUT_AVAIL` (the `DOUT3` read pops), `TAG_OUT`, `IV_USED`. Decrypt: if `AUTH_FAIL` is set nothing is released.
Blocks are 128 bit big endian: word 0 holds bytes 0 to 3, byte 0 in the top bits. A short final block is padded with zeros on input; the engine returns zeros beyond `DOUT_BYTES`.

## Requirements trace
| ID | Requirement | Evidence |
|----|-------------|----------|
| SEC-REQ-001 | Independent known answers | `make crypto-sim`: 132 encrypt + 132 decrypt vectors from OpenSSL (empty, AAD only, data only, partial blocks, 0..48 B AAD, 0..64 B data), published cases 1 and 2 asserted in the generator; `make i6-sim` firmware KAT on the SoC |
| SEC-REQ-002 | Failed authentication releases nothing | 641 tampered vectors (tag, zero tag, ciphertext, AAD, IV): no output, buffer wiped, DOUT bus error |
| SEC-REQ-003 | Nonce uniqueness by system policy | hardware counter, IV_USED sequence checked against OpenSSL vectors, exhaustion test; remaining gap in ADR-0010 |
| SEC-REQ-004 | Key access rules | write only, locked while loaded or busy, tested |
| SEC-REQ-005 | Deterministic zeroize | probes of key, engine key copy and hash key after zeroize, also in the middle of an operation |
| SEC-REQ-006 | Tag compare timing | compare is inside the upstream engine, single clock; **not analysed** |
| SEC-REQ-007 | No key leak through error or debug | key reads return 0 plus bus error; computed tag hidden after failure; no debug port exists |
| SEC-REQ-008, 009 | Secure boot signature, rollback state | **not done** (I6b) |
| SEC-REQ-010 | Side channel and fault limits documented | ADR-0010 and `known-limitations.md`; nothing mitigated |

## Errors (STATUS.ERRCODE, sticky until CLEAR)
1 start while busy, 2 no key, 3 length (data above 64 B, AAD above 4095 B), 4 nonce counter exhausted, 5 key or IV_FIXED write rejected, 6 block written when not accepted. A refused START leaves the engine untouched and consumes no nonce. Rejected register writes also return a bus error.

## Test summary
`tb/crypto/tb_crypto.sv` drives the register interface directly (exported VHDL engine inside): vector sweep, key rules, length checks, start while busy, no early read of buffered plaintext, zeroize mid operation, reset mid operation, counter exhaustion (counter preset to 2^64-2) and zeroize not rewinding it.
Mutations caught (12 of 12 after strengthening two tests and two mutants): release without auth, no wipe on failure, key overwrite, counter not incremented, no dummy zero-key transaction, tag shown after decrypt, zeroize keeps key, IV_FIXED unlocked, start without key, no exhaustion check, no length check, output visible before the tag check. Also found by the tests: the counter was wrongly reset by ZEROIZE (fixed).
