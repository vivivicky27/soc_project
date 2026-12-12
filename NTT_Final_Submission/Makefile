PYTHON ?= python3
DC_SHELL ?= dc_shell
CELL_VERILOG ?= /ip/tsmc/tsmc16adfp/stdcell/VERILOG/N16ADFP_StdCell.v
SRAM_VERILOG ?= /ip/tsmc/tsmc16adfp/sram/VERILOG/N16ADFP_SRAM_100a.v

.DEFAULT_GOAL := check
export PYTHONDONTWRITEBYTECODE := 1
.PHONY: check model-test vectors sim sim-e2 finalize signoff check-submitted rebuild

check: model-test vectors
	gzip -t ntt_accelerator.filled.gds.gz
	sha256sum -c verification/deliverables.sha256

model-test:
	$(PYTHON) -m unittest discover -s model -p 'test_*.py' -v

vectors: build/ntt_accelerator_vectors.txt
sim: sim-ntt-accelerator

sim-e2:
	mkdir -p build/sim_e2
	cd build/sim_e2 && vcs -full64 -sverilog -top tb_butterfly_e2_hy3281 ../../rtl/butterfly_e2_hy3281.sv ../../tb/tb_butterfly_e2_hy3281.sv -o simv
	cd build/sim_e2 && ./simv

NTT_ACCELERATOR_RTL := rtl/ntt_accelerator.sv rtl/ntt_engine.sv rtl/butterfly_e2_hy3281.sv rtl/ciphertext_store.sv
NTT_ACCELERATOR_VECTORS := build/ntt_accelerator_vectors.txt
NTT_ACCELERATOR_VCD ?=

.PHONY: sim-ntt-accelerator synth-ntt-accelerator sim-gate-ntt-accelerator route-ntt-accelerator
$(NTT_ACCELERATOR_VECTORS): model/gen_ntt_accelerator_vectors.py model/ntt.py
	mkdir -p build
	$(PYTHON) $< $@

sim-ntt-accelerator: $(NTT_ACCELERATOR_VECTORS)
	mkdir -p build/sim_ntt_accelerator
	cd build/sim_ntt_accelerator && vcs -full64 -sverilog +notimingcheck -top tb_ntt_accelerator \
		$(addprefix ../../,$(NTT_ACCELERATOR_RTL)) ../../tb/tb_ntt_accelerator.sv "$(SRAM_VERILOG)" -o simv -l compile.log
	cd build/sim_ntt_accelerator && ./simv +VECTORS=../ntt_accelerator_vectors.txt $(if $(NTT_ACCELERATOR_VCD),"+VCD=$(abspath $(NTT_ACCELERATOR_VCD))") -l simulation.log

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

# Each physical command creates fresh outputs in build/.
finalize:
	bash physical/finalize.sh

signoff:
	bash verification/signoff.sh rebuild

check-submitted:
	bash verification/signoff.sh submitted

rebuild: route-ntt-accelerator
	$(MAKE) finalize
	$(MAKE) signoff
