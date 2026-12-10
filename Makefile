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
