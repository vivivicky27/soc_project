#!/usr/bin/env bash
set -euo pipefail
base="$(realpath "$1")"
generator="$(realpath "$2")"
gds="$(realpath "$3")"
verilog="$(realpath "$4")"
top="$5"
library=/ip/tsmc/tsmc16adfp/stdcell/SPICE/N16ADFP_StdCell_100b.spi
unset MGC_FDI_OA_VERSION
ln -s "$gds" routed.gds
v2lvs -v "$verilog" -s "$library" -lsr "$library" -s0 VSS -s1 VDD -o full_source.cdl > v2lvs.log 2>&1
head=$(awk '/^tvf::VERBATIM \{/ {print NR; exit}' "$base")
{
  head -n "$head" "$base"
  awk '/^X.* \$PINS/ {print "LVS BOX \"" $2 "\""}' full_source.cdl | sort -u
  tail -n "+$((head+1))" "$base" | sed -e '/^LVS BOX /d' -e "s/\"ntt_butterfly\"/\"$top\"/g"
} > lvs_box.svrf
python3 "$generator" full_source.cdl lvs_box.svrf source.cdl "$top"
for attempt in $(seq 1 10); do
    if calibre -lvs -hier lvs_box.svrf > "run_lvs_$attempt.log" 2>&1; then
        exit 0
    fi
    if ! grep -q 'Unable to acquire the first license' "run_lvs_$attempt.log"; then
        exit 1
    fi
    sleep 6
done
exit 2
