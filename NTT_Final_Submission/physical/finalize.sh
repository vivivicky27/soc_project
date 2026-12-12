#!/bin/bash
set -euo pipefail
here=$(dirname "$(realpath "$0")")
root=$(realpath "$here/..")
cd "$root/build"
test -d physical_ntt_accelerator/routed
mkdir final
cd final
cp -RP ../physical_ntt_accelerator/routed original
cp "$here"/{restore_fill.tcl,endcap_plan.tcl,die_overlay.def,placements.tcl} .
AP_SCRIPT=$here/add_ap_supply_rails.tcl innovus -stylus -no_gui -batch -files "$here/reconstruct.tcl" -log reconstruct
cp -RP combined routed_input
innovus -stylus -no_gui -batch -files "$here/place.tcl" -log final
test -s ntt_accelerator.gds && test -s ntt_accelerator.lvsvg
mkdir sta
export FINAL_DB=$PWD/routed_trial
(cd sta && innovus -stylus -no_gui -batch -files "$here/sta.tcl" -log sta)
bash "$root/verification/pg.sh" "$PWD" "$PWD/pg_crosscheck"
