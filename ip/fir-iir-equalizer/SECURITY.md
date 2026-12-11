# Security Policy

This repository is a hardware DSP core with a Python reference model. It has no
network code and handles no user data, but a flaw in a core that ends up inside
a larger product can still matter, so reports are welcome.

## What counts as a security issue here

- Arithmetic that can wrap, overflow or desynchronise under inputs the
  interface allows (for example a sample that makes the output change sign).
- Reset or valid handling that lets stale data from before a reset appear as
  fresh output, or lets the biquad accept data while it is busy.
- A way to put the filter into a state that only a power cycle clears.
- Build or CI scripts that run untrusted input or download unpinned code.

Plain functional bugs belong in the normal issue tracker.

## Reporting

Email **frankoduro1912@gmail.com** with the subject `SECURITY eq_top`. Include
the commit, tool versions, and a vector file or generics that reproduce the
problem. Please do not open a public issue for something exploitable until a
fix is available. You can expect an acknowledgement within a week.

## Supported versions

Only the latest tagged release and `main` receive fixes.

## Hardening already in the design

- All widths are explicit and `ieee.numeric_std` is the only arithmetic package.
- Output conversion rounds and saturates; nothing narrows by truncating bits.
- Coefficient generics are range checked at elaboration and fail the build
  instead of wrapping silently.
- Reset is synchronous and clears history and every pipeline valid flag.
- The biquad ignores input while busy, and `eq_top` raises a sticky `overrun`
  flag instead of silently dropping a sample.
- Coefficients are fixed at synthesis time, so there is no run time write path
  to protect. If a configuration port is added later it needs range checks and
  a safe update point (see `docs/ARCHITECTURE.md`).
- CI pins nothing outside the distribution packages it installs and runs no
  downloaded scripts.
