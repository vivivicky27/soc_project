# Butterfly post-route verification

Final ECS03 implementation results at 100 MHz with the course TSMC 16 nm kit.

| Design | Setup WNS (ns) | Hold WNS (ns) | Innovus DRC | Calibre IP DRC | Calibre BOX LVS | Innovus PG findings |
|---|---:|---:|---:|---:|---|---:|
| [Messenger](Messenger/) | +3.1161 | +0.0174 | 0 | 0 | CORRECT | 220 |
| [E0](E0/) | +3.1389 | +0.0176 | 0 | 0 | CORRECT | 220 |
| [E1](E1/) | +6.3567 | +0.0119 | 0 | 0 | CORRECT | 254 |
| [E2](E2/) | +7.5416 | +0.0116 | 0 | 0 | CORRECT | 275 |

Quantus extracted SPEF from each final routed DEF. PrimeTime used the course
TT 0.8 V / 25 °C cell library, worst-RC parasitics and the same 10 ns SDC.
All four designs had zero setup and hold violations. This run covers one
timing corner and uses the asynchronous reset exception in the SDC. DEF-based
extraction precedes the GDS-only dummy metal fill.

The physical changes included power-rail repairs, same-footprint SVT
substitutions, corrected row and corner endcaps, die-grid alignment and
standard-cell and dummy fill. All four VCS gate-level functional regressions
passed with timing checks disabled. The SystemVerilog sources are unchanged.

Calibre DRC used the IP scope with front-end, back-end, density and dummy
pre-check enabled. BOX LVS compared exposed cell ports and interconnect.
The BOX source omits unbound `VPP` and `VBB` from cell interface declarations
and preserves all named instance connections.

The Innovus PG counts still need disposition. Full Calibre device-level LVS
returned `NOT COMPARED` with `Nothing in layout`. The installed course SPICE
library provides port-only standard-cell declarations. Device-level comparison
requires a working extraction setup and matched transistor-level views.

## Files and replay

Each design directory contains the routed DEF, the gate and PG netlists, the
SPEF, PrimeTime setup and hold path reports, and a verification summary. The
merged GDS, licensed PDK and decks, and raw Calibre and Innovus work directories
are retained on ECS03.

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

For BOX LVS, use a fresh directory on ECS and run the following with the
ECS path to the merged GDS and the course project's prepared Calibre TVF
deck. The deck must contain the baseline `ntt_butterfly` primary and the
local `routed.gds` and `source.cdl` paths.

```sh
bash "$RELEASE_FLOW/box_verify.sh" "$CALIBRE_BASE_DECK" \
  "$RELEASE_FLOW/make_box_source.py" "$FINAL_GDS" "$inputs/routed_pg.v" "$DESIGN_TOP"
```
