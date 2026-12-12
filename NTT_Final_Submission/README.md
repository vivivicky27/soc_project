# ECE9433 — 256-point NTT/INTT accelerator

The submission top is `ntt_accelerator`. It combines a transform controller, a bidirectional butterfly and a shared 512 × 45 SRAM. The design uses 256 coefficients modulo 3329. The submitted GDS, physical Verilog netlist and timing reports come from the same final implementation, `ntt_feol_full_01`.

## Files

| Path | Purpose |
|---|---|
| `ntt_accelerator.filled.gds.gz` | Final chip stream with SRAM, AP rails, standard-cell filler and course FEOL/BEOL dummy fill |
| `ntt_accelerator.lvsvg` | Matching Innovus physical Verilog export for LVS |
| `setup.rpt`, `hold.rpt` | Worst paths and timing summaries for the final routed database |
| `rtl/`, `tb/` | Top-level RTL, engine, butterfly, SRAM interface and SystemVerilog tests |
| `model/` | Python reference models, tests and deterministic vector generator |
| `synth/`, `physical/` | DC, SDC, MMMC, Innovus, physical repair inputs and Quantus STA |
| `verification/` | Calibre flow, Lab 6 merge command, BOX interface list, SRAM pin-order checks and PG diagnostics |

The logical export in `verification/ntt_accelerator.v` independently checks the SRAM bindings in the physical export. Compile the RTL listed by the Makefile for simulation. The exported logical netlist also defines the top and must stay out of the RTL compile list.

## Checks and simulation

Run commands from the extracted directory. GNU Make, Bash, gzip, coreutils and Python 3.9 or later are sufficient for `make check`. Keep Python assertions enabled. Generated files go under `build/`.

- `make check` runs the Python tests, generates eight transform cases and checks the root artifacts and companion logical export against the SHA-256 manifest.
- `make sim-ntt-accelerator` runs the full VCS testbench. Use `make sim-ntt-accelerator NTT_ACCELERATOR_VCD=build/ntt.vcd` for optional waveforms.
- `make sim-e2` tests the bidirectional butterfly alone.
- `make sim-gate-ntt-accelerator` synthesizes the full accelerator and runs its gate-level tests.

## Implementation and verification

EDA targets require a licensed course environment with VCS, Design Compiler, Innovus, Quantus, Calibre, calibredrv and v2lvs as applicable. The course TSMC 16 nm installation is expected at `/ip/tsmc/tsmc16adfp`. Technology files, cell libraries, SRAM models and vendor decks remain on the course server.

- `make check-submitted` checks the supplied filled GDS directly. It regenerates the BOX source from the submitted lvsvg and the matching logical export, then runs chip DRC, BOX LVS/ERC and antenna checks. It does not insert dummy fill again.
- `make synth-ntt-accelerator` performs synthesis. `make route-ntt-accelerator` includes synthesis and creates the initial routed database.
- `make finalize` applies the recorded filler, AP rail, endcap, corner and die-grid changes to a copy of the routed database, completes the SRAM perimeter, binds the well pins and exports a fresh final implementation. It runs STA and separate PG diagnostics.
- `make signoff` runs dummy fill and Calibre on the rebuilt implementation. `make rebuild` runs the complete route, finalize and signoff sequence. Start from a fresh extraction for each rebuild. Physical placement tables target this design and library revision. A different placement or tool version can require a new physical plan.

The BOX flow checks the Verilog SRAM bus directions before correcting the v2lvs serialization of A, BWEB, D and Q. It verifies VPP and VBB against VDD and VSS before forming the same BOX interface used in the course comparison. The 136-master BOX configuration is reconstructed from the installed deck and checked against its verified hash.

## Scope of the measurements

The submitted chip passed 2,299 chip DRC checks, 48 antenna checks and 10 BOX-flow ERC checks. BOX LVS matched 146 ports, 4,375 nets and 19,344 instances. It is an interface-level comparison. Timing used the final routed checkpoint before GDS-only dummy fill, the TT view at 0.8 V and 25 °C, worst-RC extraction and a 10 ns clock. Setup and hold WNS were +5.803 ns and +0.039 ns. Both reports show zero violating paths. The existing asynchronous reset exception is in `synth/constraints.sdc`.

The original LEF full PG check retains 437 findings. The routed-layer check was clean. A separate full check with same-pin tap PORT sections grouped in a diagnostic LEF copy was clean. The diagnostic view is used only for readback. The submitted layout and timing use the original libraries.
