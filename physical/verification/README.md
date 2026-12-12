# Butterfly post-route verification

Final ECS03 implementation results at 100 MHz with the course TSMC 16 nm kit.
The E2 layout and reports below cover the forward-only RTL from commit
`8c14159`. See the [implementation results](../../IMPLEMENTATION_RESULTS.md#e2-bidirectional-extension)
for the forward/inverse extension.
The [ECS04 verification results](../../IMPLEMENTATION_RESULTS.md#ecs04-chip-drc-with-ap-supply-routing)
cover the final bidirectional E2 and SRAM layouts.

| Design | Setup WNS (ns) | Hold WNS (ns) | Module DRC | Course chip DRC | BOX LVS (both runs) | PG routing and ports | PG with well layers |
|---|---:|---:|---:|---:|---|---:|---:|
| [Messenger](Messenger/) | +3.1161 | +0.0174 | 0 | 1 | CORRECT | 0 | 220 |
| [E0](E0/) | +3.1389 | +0.0176 | 0 | 1 | CORRECT | 0 | 220 |
| [E1](E1/) | +6.3567 | +0.0119 | 0 | 1 | CORRECT | 0 | 254 |
| [E2](E2/) | +7.5416 | +0.0116 | 0 | 1 | CORRECT | 0 | 275 |

Quantus extracted SPEF from each routed DEF before the boundary adjustment. PrimeTime used the course
TT 0.8 V / 25 °C cell library, worst-RC parasitics and the same 10 ns SDC.
All four designs had zero setup and hold violations. This run covers one
timing corner and uses the asynchronous reset exception in the SDC. DEF-based
extraction precedes the GDS-only dummy metal fill.

The physical changes included power-rail repairs, same-footprint SVT
substitutions, corrected row and corner endcaps, die-grid alignment and
standard-cell and dummy fill. For the Lab 6 release the die height was rounded
up to the 0.096 µm course grid. The component placement, wiring and pins were
verified unchanged. All four VCS gate-level functional regressions passed with
timing checks disabled in the earlier routed release.

The module DRC stream uses the filled layout with the course chip-boundary
marker removed. The course chip DRC retains that marker and reports one
`AP.DN.1.T` density result per design. Calibre matched exposed cell ports
and interconnect in both the Lab 6 BOX LVS and the BOX LVS that includes
physical cells. Both comparisons reported zero ERC results.

The Innovus audit checks `VDD` and `VSS` with `-check_pg_ports` in both runs.
The routing-layer check uses `-ignore_soft_pg_connects` to exclude masterslice
layers. The counts with those layers enabled still need disposition. The
earlier device-level Calibre run returned `NOT COMPARED` with `Nothing in layout`.

## Files and replay

Each design directory contains the routed DEF, gate and PG netlists, Lab 6 LVS
netlist, SPEF, timing reports and excerpts from the verification reports.
`ECS03_GDS.txt` contains the paths and SHA-256 hashes of both final GDS streams.
The final GDS, raw verification reports and course Calibre runs are on ECS03.

Run from the repository root on a course ECS host. Set `design` to
`Messenger`, `E0`, `E1`, or `E2`, and choose the matching top module.

```sh
design=Messenger
export DESIGN_TOP=ntt_butterfly
root="$PWD"
inputs="$root/physical/verification/$design"
export RELEASE_FLOW="$root/physical/verification/flow"
export RELEASE_NETLIST="$inputs/routed.v"
export RELEASE_SDC="$RELEASE_FLOW/sta_constraints.sdc"

mkdir -p "$root/build/verification/$design"
cd "$root/build/verification/$design"
gzip -dc "$inputs/routed.def.gz" > routed.def
gzip -dc "$inputs/routed.spef.gz" > routed.spef
export RELEASE_DEF="$PWD/routed.def"
export RELEASE_SPEF="$PWD/routed.spef"
export PIGZ=-p1 MALLOC_ARENA_MAX=2
ulimit -Hs 65536
taskset -c 0 innovus -stylus -no_gui -batch -files "$RELEASE_FLOW/readback.tcl"
pt_shell -f "$RELEASE_FLOW/primetime.tcl"
```

The variant top modules are `butterfly_e0_hy3281`, `butterfly_e1_hy3281`,
and `butterfly_e2_hy3281`. To re-extract SPEF, run Innovus with
`$RELEASE_FLOW/extract_spef.tcl` instead of `readback.tcl`.

To replay Lab 6 stream export and the power audit on the course host, create the
top-named inputs in the same working directory.

```sh
cp "$inputs/routed.v" "${DESIGN_TOP}_final_netlist.v"
gzip -dc "$inputs/routed.def.gz" > "${DESIGN_TOP}_final.def"
innovus -stylus -no_gui -batch -files "$RELEASE_FLOW/generate_signoff_files.tcl"
innovus -stylus -no_gui -batch -files "$RELEASE_FLOW/audit_pg.tcl"
```

For BOX LVS, use a fresh directory on ECS and pass the merged GDS, its PG
netlist, and the TSMC TVF deck. The wrapper accepts either the installed course
deck or a prepared deck with the `ntt_butterfly` primary. Set `DESIGN_TOP` to
`butterfly_sram_top` for the SRAM version so the wrapper loads both PDK
interface libraries.

```sh
CALIBRE_BASE_DECK=/ip/tsmc/tsmc16adfp/tech/LVS/N16ADFP_LVS_Calibre/MAIN_DECK/CCI_FLOW/N16ADFP_LVS_Calibre
bash "$RELEASE_FLOW/box_verify.sh" "$CALIBRE_BASE_DECK" \
  "$RELEASE_FLOW/make_box_source.py" "$FINAL_GDS" "$inputs/routed_pg.v" "$DESIGN_TOP"
```

For the final ECS04 floorplans, run the AP supply script in Innovus after
loading the corrected signoff layout with standard-cell fillers. Export the
updated DEF and GDS and regenerate Calibre dummy fill before checking DRC.

```tcl
source $::env(RELEASE_FLOW)/add_ap_supply_rails.tcl
add_ap_supply_rails
```
