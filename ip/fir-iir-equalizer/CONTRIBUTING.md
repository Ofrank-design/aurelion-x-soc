# Contributing and Git Workflow

## Branches

`main` is always green and always releasable. Work happens on short lived
branches cut from `main` and merged back by pull request.

| Prefix | Use |
|---|---|
| `feat/` | new hardware or tooling capability |
| `fix/` | a bug in RTL, model or scripts |
| `test/` | vectors, testbenches, mutation cases |
| `docs/` | documentation only |
| `chore/` | CI, build, housekeeping |

Example: `feat/runtime-coefficients`, `fix/biquad-ready-after-reset`.

## Commits

[Conventional Commits](https://www.conventionalcommits.org/), imperative mood,
subject under 72 characters.

```
feat(fir4): add symmetric coefficient folding
fix(biquad): clear history on reset
test(eq_top): cover overrun clear on reset
docs(arithmetic): justify 43 bit accumulator
```

One logical change per commit. A commit that changes arithmetic, widths,
rounding or latency also changes `docs/ARITHMETIC.md` and
`scripts/dsp_model.py` in the same commit, so the RTL, model and spec never
disagree on any commit in history.

## Pull requests

1. Branch from an up to date `main`.
2. Run `make test` and `scripts/mutation_check.sh`.
3. If coefficients changed: `make coeffs vectors`, commit the generated files.
4. Open the PR using the template. CI must pass: unit tests, all eight vector
   runs, synthesis elaboration, generated files up to date, mutation check.
5. Squash merge with a Conventional Commit title.

## Changing the design safely

The reference model and the RTL are written separately on purpose. Change the
spec first, then the model and vectors, then make the RTL match. If the
testbench passes before you touched the model, the test is not testing your
change; add a vector that fails first.

When you add RTL behaviour, add a mutation to `scripts/mutation_check.sh` that
breaks it and confirm the suite notices.

## Releases

Tag `vMAJOR.MINOR.PATCH` on `main`, update `CHANGELOG.md`, and attach the
regression report from `make test`. Hardware results (utilization, timing,
board runs) go in `docs/reports/` with the part number, tool version and
commit hash they came from.

## Local setup

```
sudo apt install ghdl make python3-numpy python3-scipy   # Debian / Ubuntu
make test
```
