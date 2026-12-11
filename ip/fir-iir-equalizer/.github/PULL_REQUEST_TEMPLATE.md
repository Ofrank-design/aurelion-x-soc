## What changed and why

## How it was checked

- [ ] `make test` passes locally
- [ ] `scripts/mutation_check.sh` still catches every injected bug
- [ ] If arithmetic, widths, rounding or latency changed: `docs/ARITHMETIC.md` and the reference model in `scripts/dsp_model.py` are updated in this PR
- [ ] If coefficients changed: `make coeffs vectors` was run and the generated files are committed
