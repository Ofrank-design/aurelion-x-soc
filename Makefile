# AURELION-X top-level Makefile. Targets only claim what they actually run.
BUILD ?= build
.PHONY: dsp-export-check i4-sim help i0-lint i0-sim i0-synth gen check-gen cpu check-cpu soc-lint soc-synth fabric-sim i1-sim i2-sim soc-tests ip-rv32i ip-cdc ip-fir ip-axi ip-crypto ip-boot ip-tests test clean
help:
	@echo "I0: i0-lint i0-sim i0-synth"
	@echo "I1/I2: gen check-gen cpu check-cpu soc-lint soc-synth fabric-sim i1-sim i2-sim i3-sim i3-reset-sim i4-sim soc-tests"
	@echo "Upstream suites: ip-rv32i ip-cdc ip-fir ip-axi ip-crypto ip-boot ip-tests"
	@echo "test = check-gen check-cpu i0 + soc-tests (fast, original RTL only)"
i0-lint:
	verilator --lint-only -Wall --top-module aurelion_top rtl/top/reset_sync.sv rtl/top/aurelion_top.sv
i0-sim:
	@mkdir -p $(BUILD)
	iverilog -g2012 -o $(BUILD)/i0 rtl/top/reset_sync.sv rtl/top/aurelion_top.sv tb/tb_aurelion_top.sv
	vvp $(BUILD)/i0 | tee $(BUILD)/i0.log; grep -q '^PASS' $(BUILD)/i0.log
i0-synth:
	yosys -q -p "read_verilog -sv rtl/top/reset_sync.sv rtl/top/aurelion_top.sv; synth -top aurelion_top -flatten; check -assert; stat" | tail -25
# Upstream suites, run unmodified from ip/<name>
ip-rv32i:  ; $(MAKE) -C ip/rv32i-soc sim lint
ip-cdc:    ; $(MAKE) -C ip/cdc-packet-router test
ip-fir:    ; $(MAKE) -C ip/fir-iir-equalizer test
ip-axi:    ; $(MAKE) -C ip/axi4l-regmap lint sim
ip-crypto: ; cd ip/secure-uart-crypto-engine && bash scripts/run_simulation.sh
ip-boot:   ; $(MAKE) -C ip/bootloader-cpu all
ip-tests: ip-rv32i ip-cdc ip-fir ip-axi ip-crypto ip-boot

# ---------------- I1/I2: SoC ----------------
SOC_SV := rtl/pkg/aurelion_map_pkg.sv rtl/pkg/aurelion_util_pkg.sv rtl/top/reset_sync.sv \
          rtl/cpu/csr_file_ax.sv rtl/cpu/cpu_core_ax.sv \
          ip/rv32i-soc/rtl/instr_decoder.sv ip/rv32i-soc/rtl/alu.sv ip/rv32i-soc/rtl/regfile.sv \
          ip/rv32i-soc/rtl/control.sv ip/rv32i-soc/rtl/memories.sv \
          rtl/fabric/axil_to_reg.sv rtl/fabric/axil_decoder.sv rtl/fabric/axil_master_bridge.sv \
          rtl/periph/uart_regs.sv rtl/periph/gpio_regs.sv rtl/periph/timer_regs.sv rtl/periph/irqc_regs.sv \
          rtl/periph/sysinfo_regs.sv rtl/periph/dma_engine.sv rtl/periph/dsp_regs.sv rtl/periph/noc_regs.sv rtl/periph/crypto_regs.sv rtl/periph/sha256_core.sv rtl/periph/sha256_regs.sv rtl/periph/bootctl_regs.sv rtl/periph/wdt_regs.sv rtl/soc/ram_dp.sv rtl/soc/aurelion_fabric.sv rtl/soc/aurelion_soc.sv
DSP_V := $(BUILD)/dsp/eq_top.v
NOC_V := $(BUILD)/noc/packet_router.v
CRY_V := $(BUILD)/crypto/aes_gcm_engine.v
SOC_ALL := $(SOC_SV) $(DSP_V) $(NOC_V) $(CRY_V)
FAB_SV := rtl/pkg/aurelion_map_pkg.sv rtl/pkg/aurelion_util_pkg.sv rtl/fabric/axil_to_reg.sv \
          rtl/fabric/axil_decoder.sv rtl/soc/aurelion_fabric.sv
gen:       ; python3 scripts/gen_addrmap.py
check-gen: ; python3 scripts/gen_addrmap.py --check && python3 scripts/gen_dsp_vectors.py --check && python3 scripts/gen_crypto_vectors.py --header fw/include/crypto_vectors.h --check && python3 scripts/gen_sha_k.py rtl/periph/sha256_k.svh --check && python3 scripts/gen_boot_header.py --check
$(DSP_V): $(wildcard ip/fir-iir-equalizer/rtl/*.vhd) scripts/ghdl_dsp.sh
	./scripts/ghdl_dsp.sh $(BUILD)/dsp

$(NOC_V): $(wildcard ip/cdc-packet-router/rtl/*/*.vhd) scripts/ghdl_router.sh
	./scripts/ghdl_router.sh $(BUILD)/noc

$(CRY_V): $(wildcard ip/secure-uart-crypto-engine/rtl/*.vhd) scripts/ghdl_crypto.sh
	./scripts/ghdl_crypto.sh $(BUILD)/crypto

cpu:       ; python3 scripts/patch_cpu.py
check-cpu: ; @cp rtl/cpu/cpu_core_ax.sv $(BUILD)/.c1 2>/dev/null || mkdir -p $(BUILD); cp rtl/cpu/cpu_core_ax.sv $(BUILD)/.c1; cp rtl/cpu/csr_file_ax.sv $(BUILD)/.c2; python3 scripts/patch_cpu.py; cmp rtl/cpu/cpu_core_ax.sv $(BUILD)/.c1 && cmp rtl/cpu/csr_file_ax.sv $(BUILD)/.c2 && echo "cpu patch up to date"
soc-lint: $(DSP_V) $(NOC_V) $(CRY_V)
	verilator --lint-only -Wall -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -Iip/rv32i-soc/rtl -Irtl/periph scripts/lint_waivers.vlt --top-module aurelion_soc $(SOC_ALL)
# Yosys 0.33 cannot read SV packages, so sv2v (v0.0.13) flattens the SoC first. Memories are shrunk
# (1024-word ROM holding the I2 firmware, 256-word RAM) so the number reflects logic, not 32 KiB of flops.
SV2V ?= sv2v
soc-synth: $(BUILD)/fw/i2_periph.hex $(DSP_V) $(NOC_V) $(CRY_V)
	@mkdir -p $(BUILD)
	$(SV2V) -DSYNTHESIS -Iip/rv32i-soc/rtl -Irtl/periph --top aurelion_soc $(SOC_ALL) > $(BUILD)/aurelion_soc_flat.v
	yosys -p 'read_verilog $(BUILD)/aurelion_soc_flat.v; chparam -set ROM_WORDS 1024 -set RAM_WORDS 256 -set ROM_INIT "$(BUILD)/fw/i2_periph.hex" aurelion_soc; synth -top aurelion_soc -flatten; check -assert; tee -o $(BUILD)/soc_synth_stat.txt stat' > $(BUILD)/soc_synth.log 2>&1 || (tail -20 $(BUILD)/soc_synth.log; exit 1)
	@grep -E "Number of cells" $(BUILD)/soc_synth_stat.txt
fabric-sim:
	@mkdir -p $(BUILD)
	iverilog -g2012 -o $(BUILD)/fabric $(FAB_SV) tb/fabric/tb_fabric.sv 2>&1 | grep -v 'Static variable' || true
	vvp $(BUILD)/fabric | tee $(BUILD)/fabric.log | grep -E "errors|^PASS|^FAIL"; grep -q '^PASS' $(BUILD)/fabric.log
$(BUILD)/soc_%: $(SOC_ALL) tb/soc/tb_soc.sv
	@mkdir -p $(BUILD)
	rm -f $@; iverilog -g2012 -Iip/rv32i-soc/rtl -Irtl/periph -o $@ $(SOC_ALL) tb/soc/tb_soc.sv
$(BUILD)/fw/%.hex: fw/tests/%.c fw/include/dsp_vectors.h fw/include/crypto_vectors.h fw/lib/crt0.S fw/lib/link.ld fw/include/aurelion.h fw/include/aurelion_map.h
	./scripts/build_fw.sh $* $(BUILD)/fw
i1-sim: $(BUILD)/soc_i1 $(BUILD)/fw/i1_memtest.hex
	vvp $(BUILD)/soc_i1 +HEX=$(BUILD)/fw/i1_memtest.hex +TEST=i1_memtest 2>&1 | tee $(BUILD)/i1.log | grep -E "^ok|FAIL|^PASS"; grep -q '^PASS' $(BUILD)/i1.log
i2-sim: $(BUILD)/soc_i1 $(BUILD)/fw/i2_periph.hex
	vvp $(BUILD)/soc_i1 +HEX=$(BUILD)/fw/i2_periph.hex +TEST=i2_periph 2>&1 | tee $(BUILD)/i2.log | grep -E "^ok|FAIL|^PASS"; grep -q '^PASS' $(BUILD)/i2.log
i3-sim: $(BUILD)/soc_i1 $(BUILD)/fw/i3_dma.hex
	vvp $(BUILD)/soc_i1 +HEX=$(BUILD)/fw/i3_dma.hex +TEST=i3_dma 2>&1 | tee $(BUILD)/i3.log | grep -E "^ok|FAIL|^PASS|^info"; grep -q '^PASS' $(BUILD)/i3.log
i3-reset-sim: $(BUILD)/soc_i1 $(BUILD)/fw/i3_dma_reset.hex
	vvp $(BUILD)/soc_i1 +HEX=$(BUILD)/fw/i3_dma_reset.hex +TEST=i3_dma_reset 2>&1 | tee $(BUILD)/i3r.log | grep -E "^ok|FAIL|^PASS"; grep -q '^PASS' $(BUILD)/i3r.log
noc-sim: $(NOC_V)
	@mkdir -p $(BUILD)/noc
	iverilog -g2012 -o $(BUILD)/noc/tbn rtl/pkg/aurelion_map_pkg.sv rtl/pkg/aurelion_util_pkg.sv rtl/top/reset_sync.sv rtl/periph/noc_regs.sv $(NOC_V) tb/noc/tb_noc.sv
	@for c in "10 10 1" "10 15 2" "15 10 3" "7 23 4" "23 7 5" "10 10 6"; do set -- $$c; vvp $(BUILD)/noc/tbn +WRH=$$1 +RDH=$$2 +SEED=$$3 | tee $(BUILD)/noc/run.log | grep -E "^PASS|^FAIL" ; grep -q '^PASS' $(BUILD)/noc/run.log || exit 1; done
i5-sim: $(BUILD)/soc_i1 $(BUILD)/fw/i5_noc.hex
	vvp $(BUILD)/soc_i1 +HEX=$(BUILD)/fw/i5_noc.hex +TEST=i5_noc 2>&1 | tee $(BUILD)/i5.log | grep -E "^ok|FAIL|^PASS"; grep -q '^PASS' $(BUILD)/i5.log
CRY_VEC := $(BUILD)/crypto/vec.txt
$(CRY_VEC): scripts/gen_crypto_vectors.py
	python3 scripts/gen_crypto_vectors.py $@
crypto-sim: $(CRY_V) $(CRY_VEC) $(wildcard rtl/periph/crypto_regs.sv) tb/crypto/tb_crypto.sv
	iverilog -g2012 -o $(BUILD)/crypto/tbc rtl/pkg/aurelion_map_pkg.sv rtl/pkg/aurelion_util_pkg.sv rtl/periph/crypto_regs.sv $(CRY_V) tb/crypto/tb_crypto.sv
	vvp $(BUILD)/crypto/tbc | tee $(BUILD)/crypto/kat.log | grep -E "^info|^PASS|^FAIL"; grep -q '^PASS' $(BUILD)/crypto/kat.log
	iverilog -g2012 -Ptb_crypto.KAT=0 -Ptb_crypto.CTR_INIT=64\'hFFFFFFFFFFFFFFFE -o $(BUILD)/crypto/tbx rtl/pkg/aurelion_map_pkg.sv rtl/pkg/aurelion_util_pkg.sv rtl/periph/crypto_regs.sv $(CRY_V) tb/crypto/tb_crypto.sv
	vvp $(BUILD)/crypto/tbx | tee $(BUILD)/crypto/exh.log | grep -E "^PASS|^FAIL"; grep -q '^PASS' $(BUILD)/crypto/exh.log
i7-wdt-sim: $(BUILD)/soc_i1 $(BUILD)/fw/i7_wdt.hex
	vvp $(BUILD)/soc_i1 +HEX=$(BUILD)/fw/i7_wdt.hex +TEST=i7_wdt 2>&1 | tee $(BUILD)/i7w.log | grep -E "^ok|FAIL|^PASS|^info"; grep -q '^PASS' $(BUILD)/i7w.log
demo-sim: $(BUILD)/soc_i1 $(BUILD)/fw/i7_demo.hex
	vvp $(BUILD)/soc_i1 +HEX=$(BUILD)/fw/i7_demo.hex +TEST=i7_demo 2>&1 | tee $(BUILD)/demo.log | grep -E "^ok|FAIL|^PASS|^info"; grep -q '^PASS' $(BUILD)/demo.log
stress-sim: $(BUILD)/soc_i1 $(BUILD)/fw/i7_demo.hex $(BUILD)/fw/i3_dma.hex
	@fail=0; n=0; for seed in 1 2 3 4 5 6 7 8; do for rdy in 8 35 70 100; do \
	  n=$$((n+1)); vvp $(BUILD)/soc_i1 +HEX=$(BUILD)/fw/i7_demo.hex +TEST=i7_demo +SEED=$$seed +RDY=$$rdy +VLD=$$((rdy+(seed*7)%60)) 2>&1 | grep -q '^PASS' || { echo "FAIL demo seed=$$seed rdy=$$rdy"; fail=1; }; \
	  [ $$seed -le 2 ] && { vvp $(BUILD)/soc_i1 +HEX=$(BUILD)/fw/i3_dma.hex +TEST=i3_dma +SEED=$$seed +RDY=$$rdy +VLD=$$((rdy+(seed*7)%60)) 2>&1 | grep -q '^PASS' || { echo "FAIL dma seed=$$seed rdy=$$rdy"; fail=1; }; }; \
	done; done; echo "stress runs: demo 32 (8 seeds x 4 stream readiness settings) + dma 8 (2 seeds x 4), failures: $$fail"; test $$fail = 0
RAND_SEEDS ?= 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16
rand-sim: $(BUILD)/soc_i1 scripts/gen_rand_vectors.py fw/tests/i7_rand.c fw/include/aes_drv.h
	@fail=0; for seed in $(RAND_SEEDS); do d=$(BUILD)/rand/s$$seed; \
	  python3 scripts/gen_rand_vectors.py $$seed $$d && EXTRA_INC=$$d ./scripts/build_fw.sh i7_rand $$d >/dev/null || { echo "BUILD FAIL seed $$seed"; fail=1; continue; }; \
	  vvp $(BUILD)/soc_i1 +HEX=$$d/i7_rand.hex +TEST=i7_rand +PKT=$$d/pkts.txt +SEED=$$seed +RDY=$$((10+seed*5)) +VLD=$$((20+seed*4)) 2>&1 | tee $$d/run.log | grep -E "FAIL" ; \
	  grep -q '^PASS' $$d/run.log && echo "seed $$seed: PASS ($$(grep -o 'egress scoreboard: [0-9]* beats in [0-9]* packets' $$d/run.log))" || { echo "seed $$seed: FAIL"; fail=1; }; done; \
	echo "random regression: failures=$$fail"; test $$fail = 0
i6-sim: $(BUILD)/soc_i1 $(BUILD)/fw/i6_crypto.hex
	vvp $(BUILD)/soc_i1 +HEX=$(BUILD)/fw/i6_crypto.hex +TEST=i6_crypto 2>&1 | tee $(BUILD)/i6.log | grep -E "^ok|FAIL|^PASS"; grep -q '^PASS' $(BUILD)/i6.log
BOOT_SCN := demo wdt_hang halt_hold ok fail_overflow fail_rx fail_hdr1 fail_hdr2 fail_hdr3 fail_auth1 fail_auth2 fail_auth3 halt timeout maxsize rollback rollback_init reset_mid reset_payload
boot-build: $(BUILD)/fw/placeholder_boot
$(BUILD)/fw/placeholder_boot: fw/boot/bootrom.c fw/boot/payload.c fw/boot/payload_demo.c fw/boot/payload_hang.c fw/tests/i7_demo.c fw/include/dsp_demo_vectors.h fw/include/boot_crypto.h fw/include/boot_pubkey.h scripts/build_fw.sh scripts/build_payload.sh scripts/gen_boot_scenarios.py scripts/boot_testkey.py
	@mkdir -p $(BUILD)/fw $(BUILD)/boot
	./scripts/build_fw.sh boot/bootrom $(BUILD)/boot
	./scripts/build_payload.sh $(BUILD)/boot payload
	./scripts/build_payload.sh $(BUILD)/boot payload_demo
	./scripts/build_payload.sh $(BUILD)/boot payload_hang
	python3 scripts/gen_boot_scenarios.py $(BUILD)/boot
	@touch $@
VBOOT = verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style -Iip/rv32i-soc/rtl -Irtl/periph --top-module tb_boot -j 4
$(BUILD)/boot/vobj0/tb_boot_v: $(SOC_ALL) tb/boot/tb_boot.sv
	$(VBOOT) -DROLLINIT=0 $(SOC_ALL) tb/boot/tb_boot.sv --Mdir $(BUILD)/boot/vobj0 -o tb_boot_v >/dev/null
$(BUILD)/boot/vobj9/tb_boot_v: $(SOC_ALL) tb/boot/tb_boot.sv
	$(VBOOT) -DROLLINIT=9 $(SOC_ALL) tb/boot/tb_boot.sv --Mdir $(BUILD)/boot/vobj9 -o tb_boot_v >/dev/null
boot-lms-sim: $(BUILD)/fw/placeholder_boot $(BUILD)/boot/vobj0/tb_boot_v fw/tests/i6b_lms.c
	./scripts/build_fw.sh i6b_lms $(BUILD)/boot
	printf 'W 600D600D\n' > $(BUILD)/boot/lms.scn; printf 'LMS PASS\n' > $(BUILD)/boot/lms.exp; printf '0 0\n' > $(BUILD)/boot/lms.meta
	$(BUILD)/boot/vobj0/tb_boot_v +HEX=$(BUILD)/boot/i6b_lms.hex +SCN=$(BUILD)/boot/lms | tee $(BUILD)/boot/lms.log | grep -E "^PASS|^FAIL|^info"; grep -q '^PASS' $(BUILD)/boot/lms.log
sha-sim: rtl/periph/sha256_core.sv rtl/periph/sha256_regs.sv tb/sha/tb_sha.sv scripts/gen_sha_vectors.py
	python3 scripts/gen_sha_vectors.py $(BUILD)/sha/vec.txt
	iverilog -g2012 -Irtl/periph -o $(BUILD)/sha/tbs rtl/pkg/aurelion_map_pkg.sv rtl/periph/sha256_core.sv rtl/periph/sha256_regs.sv tb/sha/tb_sha.sv
	vvp $(BUILD)/sha/tbs | tee $(BUILD)/sha/sim.log | grep -E "^info|^PASS|^FAIL"; grep -q '^PASS' $(BUILD)/sha/sim.log
# BOOT-REQ-002: the boot ROM is rebuilt from source in two separate directories and must be byte identical; also must leave the image window free
boot-repro: fw/boot/bootrom.c fw/include/boot_crypto.h fw/include/boot_pubkey.h scripts/build_fw.sh
	@mkdir -p $(BUILD)/repro1 $(BUILD)/repro2
	./scripts/build_fw.sh boot/bootrom $(BUILD)/repro1 >/dev/null
	./scripts/build_fw.sh boot/bootrom $(BUILD)/repro2 >/dev/null
	cmp $(BUILD)/repro1/bootrom.bin $(BUILD)/repro2/bootrom.bin
	@echo "boot ROM reproducible: $$(sha256sum < $(BUILD)/repro1/bootrom.bin | cut -c1-16) ($$(stat -c %s $(BUILD)/repro1/bootrom.bin) bytes)"
	@end=$$(riscv64-unknown-elf-nm $(BUILD)/repro1/bootrom.elf | awk '$$3=="_ebss"{print $$1}'); \
	  [ $$(printf '%d' 0x$$end) -lt $$(printf '%d' 0x10001800) ] && echo "ROM statics end at 0x$$end, below the image window" || { echo "ROM statics overlap the image window (0x$$end)"; exit 1; }
boot-ctl-sim: $(BUILD)/fw/placeholder_boot $(BUILD)/boot/vobj0/tb_boot_v fw/tests/i6b_bootctl.c
	./scripts/build_fw.sh i6b_bootctl $(BUILD)/boot
	printf 'W 600D600D\n' > $(BUILD)/boot/bctl.scn; printf 'BCTL PASS\n' > $(BUILD)/boot/bctl.exp; printf '0 4294967295\n' > $(BUILD)/boot/bctl.meta
	$(BUILD)/boot/vobj0/tb_boot_v +HEX=$(BUILD)/boot/i6b_bootctl.hex +SCN=$(BUILD)/boot/bctl | tee $(BUILD)/boot/bctl.log | grep -E "^PASS|^FAIL"; grep -q '^PASS' $(BUILD)/boot/bctl.log
boot-sim: $(BUILD)/fw/placeholder_boot $(BUILD)/boot/vobj0/tb_boot_v $(BUILD)/boot/vobj9/tb_boot_v
	@for s in $(BOOT_SCN); do \
	  ri=$$(cut -d' ' -f1 $(BUILD)/boot/$$s.meta); \
	  $(BUILD)/boot/vobj$$( [ $$ri = 9 ] && echo 9 || echo 0 )/tb_boot_v +HEX=$(BUILD)/boot/bootrom.hex +SCN=$(BUILD)/boot/$$s +TEXT | tee $(BUILD)/boot/$$s.log | grep -E "^PASS|^FAIL|^uart|^info" ; \
	  grep -q '^PASS' $(BUILD)/boot/$$s.log || exit 1; done
dsp-export-check: $(DSP_V)
	python3 scripts/gen_upstream_vectors.py $(BUILD)/dsp/vec > /dev/null
	iverilog -g2012 -o $(BUILD)/dsp/eqv $(DSP_V) tb/dsp/tb_eq_vectors.sv
	vvp $(BUILD)/dsp/eqv +VEC=$(BUILD)/dsp/vec/eq_top.txt | tee $(BUILD)/dsp/eqv.log | grep -E "cycles|^PASS|^FAIL"; grep -q '^PASS' $(BUILD)/dsp/eqv.log
i4-sim: dsp-export-check $(BUILD)/soc_i1 $(BUILD)/fw/i4_dsp.hex
	vvp $(BUILD)/soc_i1 +HEX=$(BUILD)/fw/i4_dsp.hex +TEST=i4_dsp 2>&1 | tee $(BUILD)/i4.log | grep -E "^ok|FAIL|^PASS"; grep -q '^PASS' $(BUILD)/i4.log
soc-tests: i7-wdt-sim demo-sim stress-sim rand-sim dsp-export-check fabric-sim i1-sim i2-sim i3-sim i3-reset-sim i4-sim noc-sim i5-sim crypto-sim i6-sim sha-sim boot-repro boot-ctl-sim boot-lms-sim boot-sim
test: check-gen check-cpu i0-lint i0-sim i0-synth soc-lint soc-synth soc-tests
clean: ; rm -rf $(BUILD)

print-soc-all:
	@echo $(SOC_ALL)
