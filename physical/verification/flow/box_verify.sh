#!/usr/bin/env bash
set -euo pipefail
base="$(realpath "$1")"
generator="$(realpath "$2")"
gds="$(realpath "$3")"
verilog="$(realpath "$4")"
top="$5"
pdk=/ip/tsmc/tsmc16adfp
library=$pdk/stdcell/SPICE/N16ADFP_StdCell_100b.spi
library_options=(-s "$library" -lsr "$library")
lvs_rules=$pdk/tech/LVS/N16ADFP_LVS_Calibre/MAIN_DECK/CCI_FLOW
if [[ $top == butterfly_sram_top || $top == ntt_accelerator || $top == crypto_soc_top ]]; then
    library=$pdk/sram/SPICE/N16ADFP_SRAM_100a.spi
    library_options+=(-s "$library" -lsr "$library")
fi
unset MGC_FDI_OA_VERSION
ln -s "$gds" routed.gds
v2lvs -v "$verilog" "${library_options[@]}" -s0 VSS -s1 VDD -o full_source.cdl > v2lvs.log 2>&1
head=$(awk '/^tvf::VERBATIM \{/ {print NR; exit}' "$base")
{
  head -n "$head" "$base"
  awk '
    /^X/ {instance = 1; cell = $2}
    /^[^X+]/ {instance = 0; cell = ""}
    instance && /^\+/ && cell == "" {cell = $2}
    instance && cell != "" && /\$PINS/ {print "LVS BOX \"" cell "\""; instance = 0}
  ' full_source.cdl | sort -u
  tail -n "+$((head+1))" "$base" | sed \
    -e '/^LVS BOX /d' \
    -e "s/\"\(ntt_butterfly\|lvs_top\)\"/\"$top\"/g" \
    -e 's/"lvs_top\.gds"/"routed.gds"/' \
    -e 's/"lvs_top\.cdl"/"source.cdl"/' \
    -e "s|^INCLUDE \./DFM/lod_measure\.encrypt|INCLUDE \"$lvs_rules/DFM/lod_measure.encrypt\"|"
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
