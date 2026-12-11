# ADR-0006: AXI4-Lite adapter written new, axi4l-regmap used as reference
Status: accepted.
axi4l-regmap implements a fixed four-register slave. The fabric needs a generic adapter to a register port for six peripherals plus the default error slave, so `rtl/fabric/axil_to_reg.sv` was written new, following the same contract (independent AW/W, SLVERR on bad address, held responses). axi4l-regmap's testbench, formal harnesses and interface file remain available under `ip/axi4l-regmap`, and its formal proofs have NOT been applied to the new adapter.
