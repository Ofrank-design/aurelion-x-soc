# ADR-0003: Bus and address map (proposed)
Status: proposed. Control plane AXI4-Lite; rv32i-soc native bus gets a bridge in I2. Address map conflict with rv32i-soc peripherals must be resolved by moving upstream peripherals behind the bridge, not by editing the upstream copy.
