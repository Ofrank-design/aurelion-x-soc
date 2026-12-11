#!/usr/bin/env python3
"""SHA-256 vectors for tb/sha: lengths 0..130 and block-boundary cases, digests from hashlib (OpenSSL)."""
import sys, hashlib, random, pathlib
r = random.Random(7); L = []
for n in list(range(0, 131)) + [183, 191, 192, 200, 255, 256, 257, 300]:
    m = r.randbytes(n)
    L.append("%d %s %s" % (n, m.hex().ljust(600, "0"), hashlib.sha256(m).hexdigest()))
assert hashlib.sha256(b"abc").hexdigest() == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
p = pathlib.Path(sys.argv[1]); p.parent.mkdir(parents=True, exist_ok=True); p.write_text("\n".join(L) + "\n")
