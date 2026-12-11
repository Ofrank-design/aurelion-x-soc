# Constrained-random system regression (I7)

Status: Simulated (`make rand-sim`). This is not a UVM environment: no UVM capable simulator is installed (Icarus and Verilator do not run UVM), so none was written or run. It is a seeded, constrained-random regression with independent oracles, run on the full SoC.

## What one seed does
`scripts/gen_rand_vectors.py <seed> <dir>` builds the stimulus and the expected results; `fw/tests/i7_rand.c` drives the SoC with it:
- Equalizer: 16 to 96 random 16 bit samples (a fifth are rail or near-zero values) through DMA, the FIR and biquad, and DMA back. Expected output from the bit accurate Python model (`ip/fir-iir-equalizer/scripts/dsp_model.py`).
- NoC: 3 to 20 random packets (1 to 24 beats, random destination port) through DMA, the NoC adapter and the clock domain crossing router. The testbench reads the same list (`pkts.txt`) and checks every egress beat for order, port, start and end flags and data. The router's egress readiness is random per seed (`+RDY`, `+VLD`).
- AES-128-GCM: random key and 4 to 10 cases (AAD 0 to 48 bytes, data 0 to 64 bytes, edge lengths 0, 1, 15, 16, 17 favored). Ciphertext and tag from OpenSSL. The firmware also decrypts every case and submits one tampered copy (flipped tag, ciphertext or AAD bit) that must be refused with no plaintext released.

## Result
Sixteen seeds (`RAND_SEEDS`, default 1 to 16) all pass. The first run exposed a firmware mistake, not a hardware bug: lists longer than 8 descriptors stop with ERR_CODE 8 (the documented chain bound, DMA-REQ-003), so the firmware now runs them in batches of 8. A packet list with one wrong destination makes the scoreboard fail, so the egress check is live. Each seed is a short simulation: this finds integration and data path problems, it does not replace a soak test or coverage closure, and no functional coverage is measured.

## Not covered
Random register access order, random interrupt timing, random bus errors, and any concurrency between the crypto and DMA paths (the firmware runs the three parts one after another).
