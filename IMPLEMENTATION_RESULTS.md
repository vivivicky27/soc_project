# ECE 9433 NTT Butterfly Implementation Results

The [final physical verification package](physical/verification/) records the
latest ECS03 results for Messenger and E0–E2. All four passed module-level
Calibre DRC, BOX LVS and post-route setup and hold at 100 MHz.

## AES-256-GCM message encryption

`message_crypto_top` adds authenticated encryption of 0–256 byte messages
to the NTT accelerator and its single 512 × 45 SRAM. The AES-256 datapath
uses four shared S-boxes and takes 69 cycles per block from start to done.
GHASH processes four bits per cycle. The controller writes ciphertext
and the 128-bit tag in the existing four-slot record format.

| Functional check | Result |
|---|---|
| AES-GCM core VCS | 7 reference cases, invalid lengths and output backpressure |
| Integrated SRAM VCS | 7 reference cases, stale-nonce rejection and SRAM arbitration |
| Synthesized-netlist SRAM VCS | Same 7 integrated cases pass with the course standard-cell and SRAM models |
| Exhaustive message-length check | All 257 lengths from 0 through 256 match the software record |
| Software authenticated decryption | 7 captured RTL records recover the exact plaintext, with modified tags and incorrect slots rejected |
| NTT/INTT through the integrated top | 8 reference transforms, same-buffer round trip and SRAM checks |

The RTL tests use the course SRAM model and Python AESGCM reference.
The host interface is documented in the [README](README.md).

Design Compiler maps the integrated top to 16,589 cells, including one SRAM
macro. The synthesized cell area is 12,967.138 µm², including 4,541.375 µm²
for the SRAM. At the 100 MHz synthesis constraint the reported setup slack
is +5.72 ns. The synthesis flow defers hold repair to physical implementation.
The estimated pre-route hold slack is −0.18 ns. The gate-level run verifies
function with timing checks disabled.

The initial Innovus run reused the 145 × 145 µm SRAM core floorplan and
completed placement, CTS and routing. It legalized all 230 signal pins.
Uncapped Innovus DRC, regular and SRAM signal connectivity, and routed
VDD/VSS/VDDM connectivity reported zero findings. A functional rerun on
the routed netlist passed both the AES-GCM/SRAM and NTT/INTT regressions.

The original CTS view reported setup WNS +5.615 ns and hold WNS −0.098 ns
with 238 failing hold paths. An independent readback of the same DEF with
the course constraints and propagated clocks, with no CTS source-latency
adjustment, reported setup WNS +5.615 ns and hold WNS −0.164 ns with 3,356
failing hold paths. This readback is the baseline for the hold repair.
The initial layout and the readback reports are in
`build/physical_message_crypto` and `build/physical_message_crypto_plain`.

With a separate post-route ECO and the propagated-clock readback constraints,
setup WNS was +5.607 ns and hold WNS was +0.001 ns. Both had zero violating
paths. Innovus DRC and signal, SRAM and power connectivity checks, including
well connectivity, reported zero findings. Placement density was 75.27%.
The repaired netlist passed both functional VCS regressions. Three max-cap
and two SRAM tie-distance markers still appeared in this candidate.
The results are under `build/physical_message_crypto_closed`.

The final intermediate layout splits the two SRAM tie-high loads into
local drivers and corrects the three remaining capacitance violations.
It uses the same routed clock tree and course constraints.

| Final initial-route check | Result |
|---|---:|
| Setup / hold WNS at 100 MHz, propagated clock, TT | +5.607 / +0.001 ns |
| Setup / hold violating paths | 0 / 0 |
| Innovus DRC | 0 |
| Regular / SRAM / routed PG / well PG connectivity findings | 0 / 0 / 0 / 0 |
| Max capacitance / transition violations | 0 / 0 |
| Tie-cell connectivity / distance / fanout findings | 0 / 0 / 0 |
| Routed cell area including the SRAM | 16,347.520 µm² |
| Placement density | 75.278% |
| Final routed functional VCS | 7 AES-GCM/SRAM vectors and 8 NTT/INTT vectors passed |

The final DEF, GDS, netlists and reports are in
`build/physical_message_crypto_ties`. The exact routed logical netlist
passed both functional regressions under `build/sim_final_message_crypto`
with timing checks disabled. These results cover the pre-CPU Innovus
physical check at the course TT view.

## PicoRV32 crypto SoC

The [final deliverables](release/crypto_soc/README.md) include the exact signed-off GDS, DEF, netlists, reports and a single-message post-route verification.

`crypto_soc_top` integrates the lab's PicoRV32 RV32I core and the existing
AES-GCM/NTT accelerator through memory-mapped registers. One TSMC 512 × 45
SRAM serves both accelerators. The CPU boots at `0x0000_0000` through its
external memory port. The simulation supplies 64 KiB of external RAM and
varies its response latency. The [register map and build targets](README.md#picorv32-加密-soc)
document the two interfaces.

The RV32I firmware checks all 72 words in each of seven AES-GCM reference
records, eight NTT/INTT reference vectors, and an in-place forward/inverse
round trip. It also checks malformed MMIO accesses, busy-engine arbitration,
stale nonces, SRAM record validity, and the byte and halfword memory lanes.
The RTL test cancels a stalled boot fetch with reset, then runs the firmware
twice. Each completed boot takes 297,682 cycles with 158,321 external wait
cycles under this testbench's memory model.

The PicoRV32 memory formatter uses explicit combinational defaults so that
Design Compiler can time its load data and store lane logic without inferred
latches. Word, byte and halfword transactions retain the native PicoRV32 bus
protocol. The 100 MHz timing constraint uses the course TT library and
external I/O budgets.

| Logic implementation check | Result |
|---|---:|
| VCS RTL / mapped-netlist firmware boots | 2 / 1 passed |
| Mapped cell count / total area | 24,287 / 16,616.933 µm² |
| SRAM instances / area | 1 / 4,541.375 µm² |
| Pre-route setup / hold slack at 100 MHz | +7.54 / −0.18 ns |
| Unconstrained timing endpoints | 0 |

The [RTL](build/sim_crypto_soc/simulation.log) and [mapped-netlist](build/sim_gate_crypto_soc/simulation.log)
VCS logs use the same firmware image. The mapped-netlist run uses the course
standard-cell and SRAM models with timing checks disabled. Design Compiler
reports are under `build/synth_crypto_soc/reports`.

The SoC requests a 180 × 180 µm core with the same fixed SRAM location as the
145 × 145 µm accelerator baseline. Innovus legalized 106 signal pins and
reported 44.95% movable cell density before CTS.

The first routed candidate had setup WNS +7.510 ns and 45.479% movable
cell density. Its hold report included −0.092 ns of capture-clock source
latency inherited from CTS. A fresh DEF readback under the course constraints
gave hold WNS −0.081 ns with 4,985 violating paths. The signoff flow repairs
hold in that propagated-clock view and records the actual launch and capture
latencies in the full-clock report.

The release layout includes the residual hold and capacitance fixes,
local tie-cell replacement, and replacement fillers. Its AP supply stacks
land in the die margins. At 100 MHz (TT, worst RC), setup WNS is +7.330 ns
and hold WNS is +0.002 ns, with zero violating paths. Movable cell density
is 63.273% after the ECO, with 21,538.570 µm² of cell area including the SRAM
before filler insertion. Innovus reports zero placement, DRC, transition,
capacitance, tie-cell, and regular, SRAM, power and well connectivity findings.

The exact [filled logical netlist](build/signoff_crypto_soc_refill/filled_cells.v)
passes the [post-route firmware regression](build/sim_filled_crypto_soc_refill/simulation.log).
Its matching [DEF](build/signoff_crypto_soc_refill/filled_cells.def) and
[timing, geometry and connectivity reports](build/signoff_crypto_soc_refill/)
are in `build/signoff_crypto_soc_refill`.

| Calibre check on the final filled GDS | Result |
|---|---:|
| [Chip DRC](build/signoff_crypto_soc_refill/chip/DRC.rep) | 0 findings across 2,299 rules |
| [Module DRC](build/signoff_crypto_soc_refill/module/DRC.rep) | 0 findings across 2,120 rules |
| [Dedicated antenna DRC](build/signoff_crypto_soc_refill/antenna/DRC.rep) | 0 findings across 48 rules |
| [Chip BOX LVS](build/signoff_crypto_soc_refill/box_chip/lvs.rep) and [ERC](build/signoff_crypto_soc_refill/box_chip/calibre_erc.sum) | CORRECT, 0 ERC findings |
| [Module BOX LVS](build/signoff_crypto_soc_refill/box_module/lvs.rep) and [ERC](build/signoff_crypto_soc_refill/box_module/calibre_erc.sum) | CORRECT, 0 ERC findings |

The [chip GDS](build/signoff_crypto_soc_refill/chip.gds),
[module GDS](build/signoff_crypto_soc_refill/module.gds) and matching netlists
are identified by the [artifact SHA-256 manifest](build/signoff_crypto_soc_refill/artifacts.sha256).
The [VCS input manifest](build/sim_filled_crypto_soc_refill/inputs.sha256)
records the same filled logical netlist and the firmware used for regression.

## Full 256-point NTT/INTT accelerator

The `ntt_accelerator` top schedules all seven transform stages and inverse
normalization with one bidirectional E2. Its 128 packed coefficient words
share the single SRAM macro with the four ciphertext slots.

| Measurement | Result |
|---|---:|
| Forward NTT start-to-done cycles | 4,480 |
| Inverse NTT start-to-done cycles | 5,504 |
| Synthesized standard-cell area | 1,831.766 µm² |
| SRAM macro area | 4,541.375 µm² |
| Synthesized total cell area | 6,373.141 µm² |

RTL and synthesized-netlist VCS simulations passed eight 256-coefficient
reference transforms, a same-buffer round trip and shared SRAM checks. The
same regression passed on the final routed netlist after the two-buffer hold
repair. The cycle counts exclude host transfers. Gate-level simulations used
the standard-cell and SRAM functional models with timing checks disabled.

| Final physical check | Result |
|---|---:|
| Setup / hold WNS at 100 MHz, propagated clock, TT | +5.800 / 0.000 ns |
| Setup / hold violating paths | 0 / 0 |
| Innovus DRC / signal / power connectivity findings | 0 / 0 / 0 |
| Calibre chip / module DRC findings | 0 of 2,299 / 0 of 2,120 checks |
| Calibre antenna DRC findings | 0 of 48 checks |
| Calibre chip / module BOX LVS | Correct / Correct |
| Calibre chip / module ERC findings | 0 / 0 |

The minimum reported hold margin is 0.000 ns. The DEF, merged GDS,
PG netlist and Calibre reports are in
`build/signoff_ntt_accelerator/hold_final`. The final timing reports are in
`build/ntt_ap_timing/hold_eco_refill` and the final routed VCS regression
is in `build/sim_hold_refill_ntt_accelerator`.

## Final E0, E1 and E2 comparison

The comparison uses the final routed layouts for the forward Butterfly from the
Lab 6 verification release (`8c14159`). E0 is the unpipelined baseline.
E1 pipelines the same arithmetic. E2 retains the pipeline and uses a Barrett
reduction specialized for modulus 3329.

| Final routed design | Cell area (µm²) | Core row utilization | Critical path arrival (ns) | Setup WNS at 100 MHz (ns) | Hold WNS at 100 MHz (ns) | Shortest passing period (ns) | Frequency at passing period (MHz) | Output edges after acceptance | Initiation interval (cycles) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| E0 | 507.51 | 28.72% | 6.7518 | +3.1389 | +0.0176 | 6.87 | 145.6 | 0 | 1 |
| E1 | 757.80 | 33.04% | 3.5507 | +6.3567 | +0.0119 | 3.65 | 274.0 | 3 | 1 |
| E2 (forward-only) | 880.92 | 32.67% | 2.3670 | +7.5416 | +0.0116 | 2.46 | 406.5 | 3 | 1 |

- **Area and utilization.** PrimeTime reports the linked cell area. Core
  row utilization divides that area by the site-row area in each final DEF.
  The row areas are 1767.277, 2293.350 and 2696.717 µm², respectively.
  E1 used floorplan-mode placement and separate legalization after the default
  timing-driven placement hit the ECS host memory limit.
- **Timing.** All three used the TSMC 16 nm TT 0.8 V / 25 °C CCS library,
  worst-RC Quantus SPEF and the same 2 ns maximum input and output delays.
  Critical path arrival is the reported arrival time of the worst setup path
  at 100 MHz and includes the applied input delay for port-started paths.
  The frequency column is `1000 / period_ns`. PrimeTime passed setup and hold
  at the listed periods. Setup failed at the next 0.01 ns step below each one.
  These frequencies are single-corner STA results under the course I/O budget.
- **Cycle convention.** E0 publishes its registered output on the accepting
  edge, after the input combinational path has settled. E1 and E2 publish
  three rising edges later. Each variant can accept one request per cycle.

E1 increases routed cell area by **49.3%** over E0 and raises the tested
frequency by **88.2%**. E2 adds **16.2%** area over E1 and raises the tested
frequency by **48.4%**, with the same latency and initiation interval.

The archived VCS run took **0.895 s for E1** and **0.677 s for E2** for the
forward NTT check plus the ML-KEM/AES-GCM demonstration. These wall-clock
times include the serial simulator bridge and process overhead.

The final layout and 100 MHz reports are under
[physical verification](physical/verification/). The period sweep and its
per-period reports are under `build/c6_timing_check/` in the ECS03 run directory.

## Extension result — E2 with SRAM ciphertext storage

**Functional acceptance and place-and-route complete. Physical signoff open.**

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

## ECS04 routing results for bidirectional E2 and SRAM

The M4 power stripes align with the standard-cell rails, and the widened M5
stripes contain the stacked-via enclosures. The SRAM power ports connect
directly to M5. Standard-cell power routing in the SRAM build uses M1–M5,
and the VDDM stripes retain their M6 cross-connection. The SRAM's 63 tied-low
loads are driven by local tie cells with at most two loads per driver, which
cleared the post-route maximum-capacitance violation.

| Routed design | Innovus DRC | Signal connectivity findings | Routed power connectivity findings | Setup WNS at 100 MHz (ns) | Hold WNS at 100 MHz (ns) |
|---|---:|---:|---:|---:|---:|
| Bidirectional E2 | 0 | 0 | 0 | +7.406 | +0.019 |
| Bidirectional E2 + SRAM | 0 | 0 | 0 | +7.416 | +0.029 |

Both builds had zero setup, hold and maximum-capacitance violations in the
course TT/worst-RC view.
The Innovus DRC check was uncapped. The power connectivity check included the
top-level supply ports and covered the routing layers. The subsequent
[Calibre and well-layer checks](#ecs04-calibre-and-well-layer-verification)
used the filled release layouts.

The routed SRAM netlist also passed the VCS functional demonstration. All four
messages were recovered, and changing one slot's authentication tag caused
only that slot to fail. The log is in `build/physical_sram/gate_check/demo.log`.

The build directories `build/physical_e2/` and `build/physical_sram/` contain
the DEF, GDS, logical and power netlists, and timing and rule reports from the
`route-e2-hy3281` and `route-sram` Make targets. The signal and routed supply
checks are in `signals_routed.rpt` and `pg_routed.rpt`.

## ECS04 Calibre and well-layer verification

These results cover the release before AP routing. The subsequent [chip DRC
results with AP supply routing](#ecs04-chip-drc-with-ap-supply-routing) supersede
the chip DRC counts below.

The signoff layouts include corrected endcaps, standard-cell fillers, and
Calibre FEOL and BEOL dummy fill. The E2 signoff layout uses footprint-matched
SVT cells and passed the post-route timing and VCS gate-level checks. The SRAM
layout retains the routed design's functional cells and connections, including
the three separate VDD, VDDM and VSS supply nets.

| Design | Calibre module DRC (2,120 checks) | Calibre course chip DRC (2,299 checks) | BOX LVS, including physical cells | Calibre ERC (10 checks) | Innovus PG, including well layers |
|---|---:|---:|---|---:|---:|
| Bidirectional E2 | 0 | 1 (`AP.DN.1.T`) | Correct, 68 ports, 2,145 nets, 7,285 instances | 0 | 0 |
| Bidirectional E2 + SRAM | 0 | 1 (`AP.DN.1.T`) | Correct, 146 ports, 2,613 nets, 15,968 instances | 0 | 0 |

At 100 MHz in the TT/worst-RC view, the corrected E2 layout had setup and
hold margins of +7.234 ns and +0.013 ns. The corrected SRAM layout had margins
of +7.393 ns and +0.002 ns. Both runs reported zero violating paths and zero
maximum-capacitance violations. The reports are under
`build/signoff_e2/finished_p_top/` and `build/signoff_sram/edges/timing/`.

The chip results use the course chip boundary. Both layouts have 0% AP top
metal density against a 10% chip-level minimum. The same marker persisted
when the chip rule deck's `WITH_APRDL` option was disabled. The module runs
used the PDK's module scope.

The well review matched the original Innovus endpoint markers to separate
NW/PW access rectangles in the tap-cell LEF. Reading same-pin alternate
PORTs together produced zero continuity findings including the well layers.
Both designs passed the 15 µm tap spacing check. Independent Calibre runs
without BOX declarations confirmed zero ERC findings on both final module
streams. Device-level LVS returned `NOT COMPARED` with `Nothing in layout`.
The installed course SPICE files provide pin definitions for the standard
cells and the SRAM macro. A transistor-level comparison still requires
device-level reference views.

| Design | Final GDS | Calibre reports | Innovus well report |
|---|---|---|---|
| Bidirectional E2 | [Module](build/signoff_e2/fill_p_top/butterfly_e2_hy3281_module_filled.gds.gz), [chip](build/signoff_e2/fill_p_top/butterfly_e2_hy3281_filled.gds.gz) | [Module DRC](build/signoff_e2/drc_module_p_top/DRC.rep), [chip DRC](build/signoff_e2/drc_chip_p_top/DRC.rep), [BOX LVS](build/signoff_e2/box_module_p_top/lvs.rep), [ERC](build/signoff_wells/e2/p_top_module_devices/calibre_erc.sum) | [PG and well layers](build/signoff_e2/finished_p_top/pg_all.rpt) |
| Bidirectional E2 + SRAM | [Module](build/signoff_sram/edges/module.gds), [chip](build/signoff_sram/edges/chip.gds) | [Module DRC](build/signoff_sram/edges/module/DRC.rep), [chip DRC](build/signoff_sram/edges/chip/DRC.rep), [BOX LVS](build/signoff_sram/edges/box_module/lvs.rep), [ERC](build/signoff_wells/sram/final_module_devices/calibre_erc.sum) | [PG and well layers](build/signoff_wells/sram/final_merged_readback/pg_with_well_layers.rpt) |

## ECS04 chip DRC with AP supply routing

The final chip streams include four E2 and six SRAM AP supply stripes, each
with two RV landings on M11. New M10 straps connect the M11 rails to VDD and
VSS on the M5 mesh. The SRAM VDDM port retains its separate supply network.
The final DEFs preserve the signal routes and pin geometry. Calibre dummy
fill was regenerated for the new supply geometry.

| Final chip | Calibre chip DRC (2,299 rules) | Calibre module DRC (2,120 rules) | BOX LVS | ERC | Setup / hold WNS at 100 MHz |
|---|---:|---:|---|---:|---|
| Bidirectional E2 | 0 | 0 | Correct | 0 | +7.234 / +0.013 ns |
| Bidirectional E2 + SRAM | 0 | 0 | Correct | 0 | +7.393 / +0.002 ns |

`AP.DN.1.T` ran with both `FULL_CHIP` and `WITH_APRDL` enabled and reported
zero findings for both designs. Innovus reported zero signal and supply
connectivity findings, including the well layers, and zero timing violations.

| Final chip | Deliverables | Reports |
|---|---|---|
| Bidirectional E2 | [Chip GDS](build/signoff_e2_ap/fill/butterfly_e2_hy3281_filled.gds.gz), [DEF](build/signoff_e2_ap/trimmed/routed.def) | [Chip DRC](build/signoff_e2_ap/drc_chip/DRC.rep), [BOX LVS](build/signoff_e2_ap/box_all/lvs.rep), [ERC](build/signoff_e2_ap/box_all/calibre_erc.sum) |
| Bidirectional E2 + SRAM | [Chip GDS](build/signoff_sram_ap_trim/chip.gds), [DEF](build/signoff_sram_ap_trim/routed_ap.def) | [Chip DRC](build/signoff_sram_ap_trim/chip/DRC.rep), [BOX LVS](build/signoff_sram_ap_trim/box_chip/lvs.rep), [ERC](build/signoff_sram_ap_trim/box_chip/calibre_erc.sum) |

Device-level LVS on the exact final chip streams returned `NOT COMPARED` with
`Nothing in layout`. The installed SPICE views contain port definitions and the
delivered SRAM GDS master hierarchy lacks the device drawing layers used by
the extraction deck. A transistor-level comparison still requires matching
transistor-level source and layout views and a device extraction setup that
recognizes them. [E2 device report](build/signoff_e2_ap/device_lvs/lvs.rep)
and [SRAM device report](build/signoff_sram_ap_trim/device_lvs/lvs.rep).

### Dedicated Calibre antenna DRC

The installed TSMC N16ADFP antenna deck
`N16ADFP_DRC_Calibre_11M_ANT.11_1a.encrypt` ran on the merged GDS with hierarchy
enabled. Each run executed 48 rules and returned zero findings. The two SRAM
inputs each contain an instance and the GDS definition of the SRAM macro.

| GDS | Antenna rule checks | Results |
|---|---:|---:|
| [Bidirectional E2, final AP chip GDS](build/antenna_e2/DRC.rep) | 48 | 0 |
| [E2 + SRAM, before Calibre dummy fill](build/antenna_sram/before_dummy_fill/DRC.rep) | 48 | 0 |
| [E2 + SRAM, final AP chip GDS after dummy fill](build/antenna_sram/after_dummy_fill/DRC.rep) | 48 | 0 |

The SRAM LEF's `CLK` pin has no `ANTENNAGATEAREA` attribute. The reported
antenna result comes from the dedicated Calibre GDS run. The device-level
LVS result is recorded above.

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

## Earlier logical synthesis results

Design Compiler used a 10 ns clock, the TSMC 16 nm TT 0.8 V / 25 C library,
and the same I/O timing assumptions for all three designs.

| Version | Mapped cell area (µm²) | Worst reported setup slack (ns) |
|---|---:|---:|
| E0 | 507.51 | +4.17 |
| E1 | 755.62 | +7.10 |
| E2 | 878.12 | +7.63 |

E2 used 16.2% more mapped area than E1 and improved setup slack by 0.53 ns
under those constraints. The measurements precede placement and routing.

## Earlier routed implementations

These exploratory results preceded the Lab 6 verification release used in the
[final comparison](#final-e0-e1-and-e2-comparison).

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
