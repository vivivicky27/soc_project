#!/bin/bash
set -euo pipefail
here=$(dirname "$(realpath "$0")")
export PROJECT=$(realpath "$here/..")
export PG_INPUT=$(realpath "$1")
export PYTHONDONTWRITEBYTECODE=1
std=$PG_INPUT/routed_trial/libs/lef/N16ADFP_StdCell.lef
mkdir "$2"
cd "$2"
python3 "$here/port_check.py" "$std" | tee view.log
diff -u "$std" diagnostic_only.lef > port.diff || [[ $? == 1 ]]
for mode in raw same_pin; do
  mkdir "$mode"
  view=$std
  if [[ $mode == same_pin ]]; then view=$PWD/diagnostic_only.lef; fi
  (cd "$mode"
   STD_VIEW="$view" innovus -stylus -no_gui -batch -files "$here/read_pg.tcl" -log innovus > launcher.log 2>&1
   tail -7 pg_with_wells.rpt
   tail -4 pg_routed_layers.rpt)
done
