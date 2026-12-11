# ADR-0001: One canonical CPU
Status: accepted. Decision: rv32i-soc core is the only CPU. bootloader-cpu contributes boot-flow concepts only. Reason: two cores double verification cost and split the toolchain. Consequence: ip/bootloader-cpu stays as reference.
