# ADR-0011: Secure boot signature scheme (I6b)

Status: accepted for I6b.

## Decision
Firmware images are authenticated with **LMS / LM-OTS (RFC 8554, NIST SP 800-208)**, fixed to one parameter set: `LMS_SHA256_M32_H10` (typecode 6, 1024 one-time leaves) with `LMOTS_SHA256_N32_W4` (typecode 3). The boot ROM refuses any other typecode (no algorithm agility). The ROM holds only the 56 byte public key (BOOT-REQ-009). The signature is made over the 64 byte image header, which contains the SHA-256 digest of the payload, so the signature covers version, size, load address, entry point and payload.

## Why this and not something else
- A symmetric (HMAC) key in readable ROM is not a root of trust (blueprint guidance), so a public-key signature is required.
- Verification needs only SHA-256, which the SoC already has in hardware. Elliptic-curve verification (Ed25519, ECDSA) would need big-number arithmetic that is easy to get wrong and slow on RV32I without a multiplier, and I will not invent crypto.
- LMS is a standardised, reviewed scheme and the verifier is about 100 lines.

## Costs and risks (stated, not hidden)
- **Stateful signing.** A leaf (index q) must sign exactly once. If a signer ever reuses q for two different messages, forgery becomes possible. The signing service must keep an atomic, durable, never-rewound index; a restored backup is a classic way to break this. The test key in `scripts/boot_testkey.py` has a public seed and protects nothing; the test generator asserts it never reuses a leaf.
- **Key capacity.** 1024 signatures per key. Rotation means shipping a ROM with a new public key; there is no in-field key update or revocation in I6b.
- **Signature size** is 2508 bytes, so the image is larger and the UART download is the dominant boot cost.
- **Verification cost** is about 700k clocks on this CPU with the hardware SHA block (measured, `make boot-lms-sim`).
- LMS is hash based and is believed to resist quantum attacks, but nothing here was assessed for side channels or fault injection.

## Independent checking
The signer is the third-party `pyhsslms` library (not written here). Our C verifier is tested on the SoC against its signatures and against 22 mutated signatures, messages and public keys (`fw/tests/i6b_lms.c`). The RFC 8554 Appendix F vectors could not be fetched in this environment (the host was not reachable), so they were **not** used.

## Out of scope
Provisioning, public-key rotation and revocation procedures, hardware root of trust, secure storage for the rollback counter (see boot.md for the model used).
