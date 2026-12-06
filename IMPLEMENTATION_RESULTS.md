# ECE 9433 NTT Butterfly Implementation Results

The [final physical verification package](physical/verification/) records the
latest ECS03 results for Messenger and E0–E2. All four passed module-level
Calibre DRC, BOX LVS and post-route setup and hold at 100 MHz. The measurements
below record the earlier implementation runs.

## E2 with SRAM ciphertext storage

ECS03 VCS co-simulation used the course TSMC `512 × 45` SRAM model. Both
the RTL and synthesized-netlist runs stored four ciphertext records before
reading them back and recovered all four original messages. The message sizes
were 0, 22, 18 and 256 bytes. Rewriting slot 1 with a changed GCM tag caused
that slot to fail authentication, and the other three messages still
decrypted. The complete test issued 59,136 forward and 50,176 inverse E2
transactions. Six software regressions and the independent E1 and E2
co-simulation targets passed as well.

The 100 MHz Innovus build contains one fixed SRAM instance at
`(75.060, 28.032) µm` in a requested `145 × 145 µm` core. Its SRAM LEF
footprint is `43.025 × 105.552 µm`. The recorded total post-route cell area
including the macro is `5745.255 µm²`. The SRAM signal connectivity check
found zero issues. The M6 VDDM cross-strap and special-route trimming reduced
the routed power check from 206 findings to 19 open special-wire segments.
Post-route timing on the power-tuned design reported setup WNS `+7.415 ns`
and hold WNS `+0.029 ns`, with zero violating timing paths. The physical
release includes separate VDD, VDDM and VSS ports. The Innovus DRC report
reached its 1,000-marker limit. Power connectivity and Calibre signoff
remain open.

The ECS03 run directory is
`/home/hy3281/soc_project_hy3281_check_01a1f4/build/e2_sram_demo_r1/`.
`cosim.log` and `gate_cosim/demo.log` contain the test results. `pg_tuned/`
contains the routed DEF, GDS, gate netlists and physical reports.
The [system diagram](docs/e2_sram_system_cn.png) shows the two co-simulation
interfaces. The [routed SRAM delivery](physical/verification/E2_SRAM/) contains
the repository copy of the routed DEF, netlists and report summaries.

## E2 bidirectional extension

With `in_inverse=1`, E2 produces `(a+b, zeta*(b-a)) mod 3329`. The Python
inverse NTT visits the stages in reverse order and scales the outputs by
`128⁻¹ mod 3329`. The E2 hardware shares its multiplier and Barrett reduction
between directions. The VCS pipeline scoreboard verified an output three
rising edges after acceptance and an initiation interval of one cycle for
both designs, including consecutive mixed-mode requests in the extension.

On ECS03, the extended E2 matched the unchanged kyber-py reference for all
256 coefficients in each of four inverse NTT vectors. The test also verified
an RTL forward/inverse round trip. The ML-KEM-768 and AES-GCM demonstration
sent 13,440 forward and 8,064 inverse requests to the same simulator,
recovered the original message, and rejected an altered tag. The E1
forward-only demonstration and all six software regressions also passed.

| E2 design | Mapped cell area (µm²) | Synthesized setup WNS at 100 MHz (ns) | Edges after acceptance | Initiation interval (cycles) |
|---|---:|---:|---:|---:|
| Forward-only | 878.12 | +7.63 | 3 | 1 |
| Forward/inverse | 974.90 | +7.39 | 3 | 1 |

Both Design Compiler runs used the same 10 ns SDC, with 2 ns maximum input
and output delays, and the course TT 0.8 V / 25 °C CCS library. The extension
added 11.02% mapped cell area. Both mapped netlists passed the VCS functional
pipeline test with timing checks disabled.

| E2 design | Post-route cell area (µm²) | Setup WNS (ns) | Hold WNS (ns) | Violating timing paths |
|---|---:|---:|---:|---:|
| Forward-only | 880.917 | +7.633 | +0.020 | 0 |
| Forward/inverse | 977.080 | +7.409 | +0.021 | 0 |

The Innovus runs used the same 70 × 70 µm requested core, floorplan-mode
placement followed by separate legalization, and the same course TT cell
view and worst-RC model at 100 MHz. The routed cell area increased by 10.92%.
Both physical comparison builds reached the Innovus DRC report limit of
1,000 markers, including VSS M5 special-wire minimum-step violations. Calibre
signoff for the bidirectional layout remains open.

The ECS03 run directory is
`/home/hy3281/soc_project_hy3281_check_01a1f4/build/e2_bidir_evaluation/`.
`validation.log` contains the co-simulation and software results. Each
variant's `route` directory contains DEF, GDS, netlists, area and timing
reports.

## Scope

E0 computes the transform in one combinational path with registered outputs.
E1 uses four register stages. E2 keeps that pipeline and uses a fixed-modulus
Barrett reduction. The coefficient memory, twiddle selection and seven-layer
NTT schedule run in Python. VCS executes the Butterfly calls in co-simulation.

## Functional results on ecs03.poly.edu

| Check | Result |
|---|---|
| Original RTL simulation | 10,068 transactions passed |
| Original RTL and mapped-netlist comparison | 10,065 Python reference vectors passed in each simulation |
| E0 and E1 standalone VCS | Passed |
| E2 standalone VCS | Passed. It completed all 822 accepted requests across 1,013 checked cycles |
| Full NTT with E1 in VCS | All 256 output coefficients matched after 896 RTL transactions |
| Full NTT with E2 in VCS | All 256 output coefficients matched after 896 RTL transactions |
| ML-KEM-768 and AES-GCM with E1 or E2 | 15 transforms and 13,440 RTL transactions per demonstration. Shared secrets matched, plaintext recovered, and the modified tag was rejected |

One measured run took 0.895 s for E1 and 0.677 s for E2, including the standalone
NTT, application demonstration, and simulator process overhead. The serial
driver waits for each response, so these times do not measure ASIC throughput.
E1 and E2 produce a result three rising edges after acceptance and both have
an initiation interval of one clock cycle.

## Logical synthesis

Design Compiler used a 10 ns clock, the TSMC 16 nm TT 0.8 V / 25 C library,
and the same I/O timing assumptions for all three designs.

| Version | Mapped cell area (µm²) | Worst reported setup slack (ns) |
|---|---:|---:|
| E0 | 507.51 | +4.17 |
| E1 | 755.62 | +7.10 |
| E2 | 878.12 | +7.63 |

E2 used 16.2% more mapped area than E1 and improved setup slack by 0.53 ns
under those constraints. The measurements precede placement and routing.

## Routed implementations

Innovus exported DEF, GDS and physical Verilog for all three variants. The
timing view uses TT cell timing and the course worst-RC Quantus model. E1 used
floorplan-mode placement followed by separate legalization after the default
timing-driven placement repeatedly hit the host memory limit. E1's physical
results therefore use different placement settings from E0 and E2.

| Version | Post-route cell area (µm²) | Setup WNS (ns) | Hold WNS (ns) | Violating paths |
|---|---:|---:|---:|---:|
| E0 | 507.514 | +4.407 | +0.011 | 0 |
| E1 (recovery placement) | 758.212 | +7.339 | +0.021 | 0 |
| E2 | 880.917 | +7.633 | +0.020 | 0 |

| Physical check | Result |
|---|---|
| Innovus full-design DRC | Each version reached the 1,000-marker report limit. The listed E0 markers were M5 minimum-step violations on power routing |
| Innovus connectivity | 356 disconnected terminals, 6 special-route opens, 10 regular-route opens, and 28 dangling wires |
| Calibre DRC | E0 had 57,745 results (208,873 counting occurrences), E1 had 61,026 (249,612), and E2 had 71,988 (275,672) |
| Calibre LVS | All three returned NOT COMPARED. The E0 extraction recognized top-level pins but produced zero devices and reported `Nothing in layout` |

The Calibre DRC totals are from the course PDK deck with its default switches.
The Calibre LVS deck also returned `Nothing in layout` for the standalone
`INVD12BWP16P90` supplied in the PDK standard-cell GDS. Pegasus was
unavailable for a second comparison because its LVS license checkout failed.
This reproduces the extraction failure outside the Butterfly layout. A
working cell-level extraction setup is needed before interpreting Butterfly
LVS differences. Routed designs are in `build/physical_e0/`,
`build/physical_e1_recovery/` and `build/physical_e2/`. E0's first completed
Calibre logs and reports are in `build/calibre_e0_preview/`.

An E0 power-grid experiment snapped stripes to the routing grid, adjusted the
M5 stripe geometry and restricted special routing jogs. Innovus reported 20
DRC markers (16 spacing, two shorts and two minimum-cut). The 356 disconnected
terminals remained, and special-route opens increased from six to seven.
The experiment is isolated under `build/pg_e0_probe/` and is reproducible with
`make probe-pg-e0-hy3281`.

## Reproduction

See the [project README](README.md) for the VCS, Design Compiler, Innovus
and Calibre commands. The ECS run directory is
`/home/hy3281/soc_project_hy3281_check_01a1f4`.
