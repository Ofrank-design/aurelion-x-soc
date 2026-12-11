#!/usr/bin/env python3
"""Run the equalizer repo's own vector generator into <outdir> (default build/dsp/vec)."""
import os, sys, pathlib
root = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(root / "ip/fir-iir-equalizer/scripts"))
import gen_vectors as g
g.VEC = sys.argv[1] if len(sys.argv) > 1 else str(root / "build/dsp/vec")
os.makedirs(g.VEC, exist_ok=True)
g.main()
