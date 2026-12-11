# ADR-0010: Cryptographic key and nonce lifecycle (I6a)

Status: accepted for I6a. Scope: the AES-128-GCM peripheral only. Secure boot is not part of this ADR (I6b, ADR-0011).

## Decisions
1. **Algorithm:** AES-128-GCM, 96 bit IV, 128 bit tag, taken unmodified from `secure-uart-crypto-engine` (ADR-0002, ADR-0007). No custom primitive and no custom key derivation.
2. **Encrypt IV is built by hardware:** `IV = IV_FIXED (32 bit) : counter (64 bit)`. The counter increments at every accepted encrypt START. Software cannot supply an encrypt IV, so it cannot repeat one while the counter is running. When the counter reaches all ones, encrypt is refused (error 4); decrypt still works.
3. **The counter is reset only by the hardware reset, never by ZEROIZE.** Reloading a key through ZEROIZE therefore continues the counter and cannot rewind it.
4. **Key loading:** the key is written as four write-only words. Writes are refused while a key is loaded or an operation is running, so a key can never be mixed from two writes and cannot be replaced silently. The key is never readable. `IV_FIXED` is locked with the key.
5. **ZEROIZE** is allowed at any time. It clears the key, `IV_FIXED`, tags, input and output buffers, then overwrites the engine's own key copy and hash key by running one dummy zero-key transaction (the upstream engine does not clear them on reset). Testable by probing `key_r` and `h_r` in simulation.
6. **Decrypt output** is held in a private four-block buffer (so data is limited to 64 bytes per operation) and is released only after the engine's tag compare succeeded. On failure the buffer is wiped, `DOUT` reads 0 with a bus error, and the computed tag is never shown (no tag oracle).
7. **Reset** clears everything, including the key and the counter.

## Known gap that hardware cannot close
The hardware reset restarts the counter at 0. If software loads **the same key** after a reset, IVs repeat. The system rule is: **every key load after reset must use a key that was never used before** (fresh, derived from a per-boot unique secret, or provisioned per device with a persistent counter). I6a has no non-volatile storage, so this is enforced by policy, not by hardware, and it is the main nonce risk (blueprint R-011). A TRNG is not provided; a counter-based generator is not called a TRNG.

## Not covered
Side channels (table-based S-box, serial data path with data-dependent timing) and fault injection are not analysed or mitigated. The tag compare happens inside the engine in one clock; its timing behavior was not measured.
