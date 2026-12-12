PYTHON ?= python3
DC_SHELL ?= dc_shell
CELL_VERILOG ?= /ip/tsmc/tsmc16adfp/stdcell/VERILOG/N16ADFP_StdCell.v
SRAM_VERILOG ?= /ip/tsmc/tsmc16adfp/sram/VERILOG/N16ADFP_SRAM_100a.v

.PHONY: sim clean model-test vectors sim-golden synth sim-gate demo test software-demo software-test software-check
demo software-demo:
	$(MAKE) -C software demo PYTHON="$(PYTHON)"

test software-test:
	$(MAKE) -C software test PYTHON="$(PYTHON)"

software-check: model-test software-test software-demo

sim-gate: vectors
	test -s build/synth/netlist/ntt_butterfly_mapped.v
	cd build && vcs -full64 -sverilog -timescale=1ns/1ps +notimingcheck -top ntt_butterfly_vectors_tb synth/netlist/ntt_butterfly_mapped.v ../tb/ntt_butterfly_vectors_tb.sv $(CELL_VERILOG) -o simv_gate -l compile_gate.log
	cd build && ./simv_gate +VECTORS=butterfly_vectors.txt -l simulation_gate.log

synth:
	mkdir -p build/synth
	cd build/synth && $(DC_SHELL) -f ../../synth/run.tcl -output_log_file synthesis.log
	test -s build/synth/netlist/ntt_butterfly_mapped.v

model-test:
	$(PYTHON) -m unittest discover -s model -p 'test_*.py' -v

vectors:
	$(PYTHON) model/golden_model.py vectors build/butterfly_vectors.txt

sim-golden: vectors
	cd build && vcs -full64 -sverilog -top ntt_butterfly_vectors_tb ../rtl/ntt_butterfly.sv ../tb/ntt_butterfly_vectors_tb.sv -o simv_golden -l compile_golden.log
	cd build && ./simv_golden +VECTORS=butterfly_vectors.txt -l simulation_golden.log

sim:
	mkdir -p build
	cd build && vcs -full64 -sverilog -top ntt_butterfly_tb ../rtl/ntt_butterfly.sv ../tb/ntt_butterfly_tb.sv -o simv -l compile.log
	cd build && ./simv -l simulation.log

clean:
	rm -rf build

.PHONY: sim-hy3281 sim-e0-hy3281 sim-e1-hy3281 sim-e2-hy3281
sim-hy3281: sim-e0-hy3281 sim-e1-hy3281 sim-e2-hy3281

sim-e0-hy3281 sim-e1-hy3281 sim-e2-hy3281: sim-%-hy3281:
	mkdir -p build/$*_hy3281
	cd build/$*_hy3281 && vcs -full64 -sverilog -top tb_butterfly_$*_hy3281 ../../rtl/butterfly_$*_hy3281.sv ../../tb/tb_butterfly_$*_hy3281.sv -o simv -l compile.log
	cd build/$*_hy3281 && ./simv -l simulation.log

.PHONY: cosim-e1-hy3281 cosim-e2-hy3281 synth-hy3281
cosim-e2-hy3281: COSIM_DEFINES = +define+BUTTERFLY_BIDIRECTIONAL
cosim-e2-hy3281: COSIM_ARGS = --bidirectional
cosim-e1-hy3281 cosim-e2-hy3281: cosim-%-hy3281:
	mkdir -p build/cosim_$*
	cd build/cosim_$* && vcs -full64 -sverilog +define+BUTTERFLY_DUT=butterfly_$*_hy3281 $(COSIM_DEFINES) -top butterfly_cosim_tb ../../rtl/butterfly_$*_hy3281.sv ../../tb/butterfly_cosim_tb.sv -o simv -l compile.log
	timeout 120s $(PYTHON) software/rtl_cosim.py build/cosim_$*/simv $(COSIM_ARGS)

.PHONY: cosim-sram synth-sram route-sram
cosim-sram:
	mkdir -p build/cosim_sram
	cd build/cosim_sram && vcs -full64 -sverilog +notimingcheck +define+BUTTERFLY_DUT=butterfly_sram_top +define+BUTTERFLY_BIDIRECTIONAL +define+BUTTERFLY_SRAM -top butterfly_cosim_tb ../../rtl/butterfly_sram_top.sv ../../rtl/butterfly_e2_hy3281.sv ../../rtl/ciphertext_store.sv ../../tb/butterfly_cosim_tb.sv $(SRAM_VERILOG) -o simv -l compile.log
	timeout 120s $(PYTHON) software/sram_demo.py build/cosim_sram/simv

synth-sram:
	mkdir -p build/synth_sram
	cd build/synth_sram && BUTTERFLY_TOP=butterfly_sram_top $(DC_SHELL) -f ../../synth/run.tcl -output_log_file synthesis.log
	test -s build/synth_sram/netlist/butterfly_sram_top_mapped.v

route-sram: synth-sram
	mkdir -p build/physical_sram
	cd build/physical_sram && BUTTERFLY_SRAM=1 BUTTERFLY_FLOORPLAN_PLACE=1 BUTTERFLY_NETLIST=../synth_sram/netlist/butterfly_sram_top_mapped.v innovus -stylus -no_gui -batch -files ../../physical/run.tcl -log innovus
	test -s build/physical_sram/routed.gds

NTT_ACCELERATOR_RTL := rtl/ntt_accelerator.sv rtl/ntt_engine.sv rtl/butterfly_e2_hy3281.sv rtl/ciphertext_store.sv
NTT_ACCELERATOR_VECTORS := build/ntt_accelerator_vectors.txt

.PHONY: sim-ntt-accelerator synth-ntt-accelerator sim-gate-ntt-accelerator route-ntt-accelerator
$(NTT_ACCELERATOR_VECTORS): software/gen_ntt_accelerator_vectors.py software/ntt.py
	mkdir -p build
	$(PYTHON) $< $@

sim-ntt-accelerator: $(NTT_ACCELERATOR_VECTORS)
	mkdir -p build/sim_ntt_accelerator
	cd build/sim_ntt_accelerator && vcs -full64 -sverilog +notimingcheck -top tb_ntt_accelerator \
		$(addprefix ../../,$(NTT_ACCELERATOR_RTL)) ../../tb/tb_ntt_accelerator.sv "$(SRAM_VERILOG)" -o simv -l compile.log
	cd build/sim_ntt_accelerator && ./simv +VECTORS=../ntt_accelerator_vectors.txt -l simulation.log

synth-ntt-accelerator:
	mkdir -p build/synth_ntt_accelerator
	cd build/synth_ntt_accelerator && BUTTERFLY_TOP=ntt_accelerator $(DC_SHELL) -f ../../synth/run.tcl -output_log_file synthesis.log
	test -s build/synth_ntt_accelerator/netlist/ntt_accelerator_mapped.v

sim-gate-ntt-accelerator: synth-ntt-accelerator $(NTT_ACCELERATOR_VECTORS)
	mkdir -p build/sim_gate_ntt_accelerator
	cd build/sim_gate_ntt_accelerator && vcs -full64 -sverilog -timescale=1ns/1ps +notimingcheck -top tb_ntt_accelerator \
		../synth_ntt_accelerator/netlist/ntt_accelerator_mapped.v ../../tb/tb_ntt_accelerator.sv \
		"$(CELL_VERILOG)" "$(SRAM_VERILOG)" -o simv -l compile.log
	cd build/sim_gate_ntt_accelerator && ./simv +VECTORS=../ntt_accelerator_vectors.txt -l simulation.log

route-ntt-accelerator: synth-ntt-accelerator
	mkdir -p build/physical_ntt_accelerator
	cd build/physical_ntt_accelerator && BUTTERFLY_SRAM=1 BUTTERFLY_FLOORPLAN_PLACE=1 \
		BUTTERFLY_NETLIST=../synth_ntt_accelerator/netlist/ntt_accelerator_mapped.v \
		innovus -stylus -no_gui -batch -files ../../physical/run.tcl -log innovus
	test -s build/physical_ntt_accelerator/routed.gds

AES_GCM_RTL := rtl/aes256_block.sv rtl/aes_gcm_encrypt.sv
MESSAGE_CRYPTO_RTL := rtl/message_crypto_top.sv $(AES_GCM_RTL) $(NTT_ACCELERATOR_RTL)

.PHONY: aes-gcm-vectors sim-aes-gcm sim-message-crypto synth-message-crypto sim-gate-message-crypto route-message-crypto
aes-gcm-vectors:
	mkdir -p build
	$(PYTHON) software/gen_aes_gcm_vectors.py build/aes_gcm_core_vectors.txt build/message_crypto_vectors.txt

sim-aes-gcm: aes-gcm-vectors
	mkdir -p build/sim_aes_gcm
	cd build/sim_aes_gcm && vcs -full64 -sverilog -top tb_aes_gcm_encrypt \
		$(addprefix ../../,$(AES_GCM_RTL)) ../../tb/tb_aes_gcm_encrypt.sv -o simv -l compile.log
	cd build/sim_aes_gcm && ./simv +VECTORS=../aes_gcm_core_vectors.txt -l simulation.log
	grep -q '^AES_GCM_CORE_PASS' build/sim_aes_gcm/simulation.log

sim-message-crypto: aes-gcm-vectors
	mkdir -p build/sim_message_crypto
	cd build/sim_message_crypto && vcs -full64 -sverilog +notimingcheck -top tb_message_crypto_top \
		$(addprefix ../../,$(MESSAGE_CRYPTO_RTL)) ../../tb/tb_message_crypto_top.sv \
		"$(SRAM_VERILOG)" -o simv -l compile.log
	cd build/sim_message_crypto && ./simv +VECTORS=../message_crypto_vectors.txt -l simulation.log
	grep -q '^MESSAGE_CRYPTO_TOP_PASS' build/sim_message_crypto/simulation.log

synth-message-crypto:
	mkdir -p build/synth_message_crypto
	cd build/synth_message_crypto && BUTTERFLY_TOP=message_crypto_top BUTTERFLY_DEFER_HOLD_FIX=1 $(DC_SHELL) \
		-f ../../synth/run.tcl -output_log_file synthesis.log
	test -s build/synth_message_crypto/netlist/message_crypto_top_mapped.v

sim-gate-message-crypto: synth-message-crypto aes-gcm-vectors
	mkdir -p build/sim_gate_message_crypto
	cd build/sim_gate_message_crypto && vcs -full64 -sverilog -timescale=1ns/1ps +notimingcheck \
		-top tb_message_crypto_top ../synth_message_crypto/netlist/message_crypto_top_mapped.v \
		../../tb/tb_message_crypto_top.sv "$(CELL_VERILOG)" "$(SRAM_VERILOG)" -o simv -l compile.log
	cd build/sim_gate_message_crypto && ./simv +VECTORS=../message_crypto_vectors.txt -l simulation.log
	grep -q '^MESSAGE_CRYPTO_TOP_PASS' build/sim_gate_message_crypto/simulation.log

route-message-crypto: synth-message-crypto
	mkdir -p build/physical_message_crypto
	cd build/physical_message_crypto && BUTTERFLY_SRAM=1 BUTTERFLY_FLOORPLAN_PLACE=1 \
		BUTTERFLY_NETLIST=../synth_message_crypto/netlist/message_crypto_top_mapped.v \
		innovus -stylus -no_gui -batch -files ../../physical/run.tcl -log innovus
	test -s build/physical_message_crypto/routed.gds

CRYPTO_SOC_RTL := rtl/picorv32.v rtl/crypto_soc_top.sv rtl/crypto_mmio.sv $(MESSAGE_CRYPTO_RTL)
CRYPTO_SOC_FIRMWARE := $(abspath build/soc_firmware/firmware.hex)
CRYPTO_SOC_MAPPED := build/synth_crypto_soc/netlist/crypto_soc_top_mapped.v
CRYPTO_SOC_ROUTE_DIR ?= build/physical_crypto_soc
CRYPTO_SOC_SIGNOFF_DIR ?= build/signoff_crypto_soc
CRYPTO_SOC_ROUTED ?= $(CRYPTO_SOC_ROUTE_DIR)/routed.v
CRYPTO_SOC_SIM_ROUTED_DIR ?= build/sim_routed_crypto_soc

.PHONY: soc-firmware sim-crypto-soc synth-crypto-soc sim-gate-crypto-soc route-crypto-soc sim-routed-crypto-soc signoff-crypto-soc
soc-firmware: aes-gcm-vectors $(NTT_ACCELERATOR_VECTORS)
	$(MAKE) -C software/soc PYTHON="$(PYTHON)"

sim-crypto-soc: soc-firmware
	mkdir -p build/sim_crypto_soc
	cd build/sim_crypto_soc && vcs -full64 -sverilog +notimingcheck -top tb_crypto_soc_top \
		$(addprefix ../../,$(CRYPTO_SOC_RTL)) ../../tb/tb_crypto_soc_top.sv \
		"$(SRAM_VERILOG)" -o simv -l compile.log
	cd build/sim_crypto_soc && ./simv "+FIRMWARE=$(CRYPTO_SOC_FIRMWARE)" +BOOT_TWICE -l simulation.log
	grep -q '^CRYPTO_SOC_PASS' build/sim_crypto_soc/simulation.log

synth-crypto-soc: $(CRYPTO_SOC_MAPPED)

$(CRYPTO_SOC_MAPPED): $(CRYPTO_SOC_RTL) synth/run.tcl synth/constraints.sdc
	mkdir -p build/synth_crypto_soc
	cd build/synth_crypto_soc && BUTTERFLY_TOP=crypto_soc_top BUTTERFLY_DEFER_HOLD_FIX=1 $(DC_SHELL) \
		-f ../../synth/run.tcl -output_log_file synthesis.log
	test -s $@

sim-gate-crypto-soc: soc-firmware $(CRYPTO_SOC_MAPPED)
	mkdir -p build/sim_gate_crypto_soc
	cd build/sim_gate_crypto_soc && vcs -full64 -sverilog -timescale=1ns/1ps +notimingcheck \
		-top tb_crypto_soc_top ../$(patsubst build/%,%,$(CRYPTO_SOC_MAPPED)) \
		../../tb/tb_crypto_soc_top.sv "$(CELL_VERILOG)" "$(SRAM_VERILOG)" -o simv -l compile.log
	cd build/sim_gate_crypto_soc && ./simv "+FIRMWARE=$(CRYPTO_SOC_FIRMWARE)" -l simulation.log
	grep -q '^CRYPTO_SOC_PASS' build/sim_gate_crypto_soc/simulation.log

route-crypto-soc: $(CRYPTO_SOC_MAPPED)
	mkdir -p "$(CRYPTO_SOC_ROUTE_DIR)"
	cd "$(CRYPTO_SOC_ROUTE_DIR)" && BUTTERFLY_SOC=1 BUTTERFLY_SRAM=1 BUTTERFLY_FLOORPLAN_PLACE=1 \
		BUTTERFLY_NETLIST="$(abspath $(CRYPTO_SOC_MAPPED))" \
		innovus -stylus -no_gui -batch -files "$(abspath physical/run.tcl)" -log innovus
	test -s "$(CRYPTO_SOC_ROUTE_DIR)/routed.gds"

sim-routed-crypto-soc: soc-firmware
	test -s "$(CRYPTO_SOC_ROUTED)"
	mkdir -p "$(CRYPTO_SOC_SIM_ROUTED_DIR)"
	cd "$(CRYPTO_SOC_SIM_ROUTED_DIR)" && vcs -full64 -sverilog -timescale=1ns/1ps +notimingcheck \
		-top tb_crypto_soc_top "$(abspath $(CRYPTO_SOC_ROUTED))" \
		"$(abspath tb/tb_crypto_soc_top.sv)" "$(CELL_VERILOG)" "$(SRAM_VERILOG)" -o simv -l compile.log
	cd "$(CRYPTO_SOC_SIM_ROUTED_DIR)" && ./simv "+FIRMWARE=$(CRYPTO_SOC_FIRMWARE)" -l simulation.log
	grep -q '^CRYPTO_SOC_PASS' "$(CRYPTO_SOC_SIM_ROUTED_DIR)/simulation.log"

signoff-crypto-soc:
	$(PYTHON) physical/verification/flow/signoff_crypto_soc.py "$(CRYPTO_SOC_ROUTE_DIR)" "$(CRYPTO_SOC_SIGNOFF_DIR)"

synth-hy3281:
	for variant in e0 e1 e2; do \
	    mkdir -p build/synth_$$variant && \
	    (cd build/synth_$$variant && BUTTERFLY_TOP=butterfly_$${variant}_hy3281 $(DC_SHELL) -f ../../synth/run.tcl -output_log_file synthesis.log) && \
	    test -s build/synth_$$variant/netlist/butterfly_$${variant}_hy3281_mapped.v || exit 1; \
	done

.PHONY: route-e0-hy3281 route-e1-hy3281 route-e2-hy3281
route-e0-hy3281 route-e1-hy3281 route-e2-hy3281: route-%-hy3281:
	test -s build/synth_$*/netlist/butterfly_$*_hy3281_mapped.v
	mkdir -p build/physical_$*
	cd build/physical_$* && BUTTERFLY_NETLIST=../synth_$*/netlist/butterfly_$*_hy3281_mapped.v innovus -stylus -no_gui -files ../../physical/run.tcl -log innovus
	test -s build/physical_$*/routed.gds

.PHONY: route-e1-recovery-hy3281
route-e1-recovery-hy3281:
	test -s build/synth_e1/netlist/butterfly_e1_hy3281_mapped.v
	mkdir -p build/physical_e1_recovery
	cd build/physical_e1_recovery && BUTTERFLY_FLOORPLAN_PLACE=1 BUTTERFLY_NETLIST=../synth_e1/netlist/butterfly_e1_hy3281_mapped.v innovus -stylus -no_gui -files ../../physical/run.tcl -log innovus
	test -s build/physical_e1_recovery/routed.gds

.PHONY: probe-pg-e0-hy3281
probe-pg-e0-hy3281:
	test -d build/physical_e0/routed
	mkdir -p build/pg_e0_probe
	cd build/pg_e0_probe && innovus -stylus -no_gui -files ../../physical/pg_probe.tcl -log innovus
	test -s build/pg_e0_probe/candidate.def
