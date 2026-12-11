"""TEST-ONLY LMS signing key for the boot tests. The seed is public on purpose: this key protects nothing.
A product key would be generated offline and kept in an HSM; only its 56 byte public key goes into the boot ROM (BOOT-REQ-009).
LMS is stateful: each leaf index q may sign exactly once. Every test image below uses a distinct q (see gen_boot_scenarios.py)."""
import hashlib
import pyhsslms as p

def _key(tag, q):
    seed = hashlib.sha256(b"aurelion-x TEST ONLY seed " + tag).digest()
    I = hashlib.sha256(b"aurelion-x TEST ONLY I " + tag).digest()[:16]
    return p.LmsPrivateKey(lms_type=p.lms_sha256_m32_h10, lmots_type=p.lmots_sha256_n32_w4, SEED=seed, I=I, q=q)

def key(q=0, tag=b"main"):
    return _key(tag, q)

def pubkey_bytes(tag=b"main"):
    return key(0, tag).publicKey().serialize()

def sign(msg, q, tag=b"main"):
    return key(q, tag).sign(msg)
